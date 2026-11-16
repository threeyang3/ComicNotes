import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_backup.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-spread-note-');
    addTearDown(() => root.delete(recursive: true));
  });

  NotesSyncData device(String name) {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    return NotesSyncData(
      store: SqliteAnnotationStore(database),
      attachments: NoteAttachments(p.join(root.path, name)),
    );
  }

  test(
    'two-page region persists as one offline note and exports both sides',
    () async {
      final origin = device('origin');
      final note = _note();
      final document = _SpreadDocument();
      addTearDown(document.close);
      final image = await readNoteSourceImage(document, note, fromPdf: false);
      expect(document.reads, [1, 0], reason: 'visual RTL order');
      expect(image.alreadyCropped, isTrue);
      await origin.attachments.commit(
        note,
        image,
        saveNote: () async => origin.store.save(note),
      );

      final edited = NoteService(
        origin.store,
      ).update(note, body: '复查两页的分镜', tags: ['构图']);
      expect(origin.store.forDocument(note.documentId), hasLength(1));
      for (final page in [
        note.spread!.left.pageId,
        note.spread!.right.pageId,
      ]) {
        expect(
          origin.store.forPage(note.documentId, page).single.spread,
          note.spread,
        );
        expect(origin.store.count(AnnotationQuery(pageId: page)), 1);
      }

      final offline = NoteThumbnails(
        (_) async => throw StateError('Original removed'),
        attachments: origin.attachments,
      );
      addTearDown(offline.dispose);
      final item = NoteGalleryItem(_entry, edited, sourceAvailable: false);
      final pixels = img.decodePng((await offline.loadFull(item))!)!;
      expect((pixels.width, pixels.height), (12, 8));
      expect(pixels.getPixel(1, 4).b, 255);
      expect(pixels.getPixel(11, 4).r, 255);

      final exported = await AnnotationExportService(
        resolveImage: (value) => resolveNoteExportImage(
          value,
          attachments: origin.attachments,
          lookup: (_) => null,
          openDocument: (_) async => throw StateError('Original removed'),
        ),
      ).export(destination: root.path, title: '双页批注', annotations: [edited]);
      expect(exported.annotationCount, 1);
      final markdown = await File(exported.markdownPath).readAsString();
      expect(markdown, contains('第 1–2 页'));
      expect(markdown, contains('![跨页截图]'));
      final manifest =
          jsonDecode(
                await File(
                  p.join(exported.directory, 'manifest.json'),
                ).readAsString(),
              )
              as Map<String, dynamic>;
      final saved =
          (manifest['annotations'] as List).single as Map<String, Object?>;
      expect(Annotation.fromJson(saved).spread, edited.spread);
    },
  );

  test(
    'whole-page spread keeps its image through backup and versioned sync',
    () async {
      final origin = device('origin');
      final note = _note(kind: AnnotationKind.pageNote);
      final document = _SpreadDocument();
      addTearDown(document.close);
      final image = await readNoteSourceImage(document, note, fromPdf: false);
      origin.store.save(note);
      final durable = await origin.attachments.save(note, image);

      final backup = await NoteBackup(
        store: origin.store,
        attachments: origin.attachments,
      ).create(root.path);
      final restored = device('restored');
      final result = await NoteBackup(
        store: restored.store,
        attachments: restored.attachments,
      ).restore(backup.directory);
      expect(result.created, 1);
      expect(restored.store.noteForSync(note.id)?.spread, note.spread);
      expect((await restored.attachments.read(note))?.bytes, durable.bytes);

      final assets = <String, Uint8List>{};
      final outgoing = await origin.snapshot(
        uploadAsset: (digest, bytes) async => assets[digest] = bytes,
      );
      expect(outgoing.version, 3);
      final wire = NotesSyncManifest.decode(outgoing.encode());
      expect(wire.records.single.note.spread, note.spread);
      final peer = device('peer');
      final merged = await peer.merge([
        wire,
      ], fetchAsset: (digest) async => assets[digest]);
      expect(merged.changed, 1);
      expect(peer.store.noteForSync(note.id)?.toJson(), note.toJson());
      expect((await peer.attachments.read(note))?.bytes, durable.bytes);

      final legacy = device('legacy');
      legacy.store.save(Annotation.fromJson(note.toJson()..remove('spread')));
      final v2 = await legacy.snapshot(uploadAsset: (_, _) async {});
      expect(v2.version, 2);
      expect(
        NotesSyncManifest.decode(v2.encode()).records.single.note.spread,
        isNull,
      );
      expect(
        () => NotesSyncManifest.fromJson({...wire.toJson(), 'version': 2}),
        throwsFormatException,
      );
    },
  );

  test(
    'point anchor and whole-page image survive edits, export, backup and sync',
    () async {
      final origin = device('origin');
      const point = NormalizedPoint(.3, .8);
      final note = Annotation.fromJson({
        ...(_note(kind: AnnotationKind.pageNote).toJson()..remove('spread')),
        'id': 'point-note',
        'point': point.toJson(),
      });
      final document = _SpreadDocument();
      addTearDown(document.close);
      final image = await readNoteSourceImage(document, note, fromPdf: false);
      expect(document.reads, [0]);
      await origin.attachments.commit(
        note,
        image,
        saveNote: () async => origin.store.save(note),
      );
      final edited = NoteService(
        origin.store,
      ).update(note, body: '对白位置', tags: const []);
      expect(edited.point, point);
      expect(
        origin.store.forPage(note.documentId, note.pageId).single.point,
        point,
      );
      final durable = (await origin.attachments.read(edited))!;

      final exported = await AnnotationExportService(
        resolveImage: (value) async => (await origin.attachments.read(value))!,
      ).export(destination: root.path, title: '点批注', annotations: [edited]);
      final exportedPixels = img.decodePng(
        await File(
          p.join(exported.directory, 'assets', 'point-note.png'),
        ).readAsBytes(),
      )!;
      expect((exportedPixels.width, exportedPixels.height), (12, 8));
      expect(exportedPixels.getPixel(0, 0).r, 255);
      expect(exportedPixels.getPixel(11, 7).r, 255);
      final markdown = await File(exported.markdownPath).readAsString();
      expect(markdown, contains('点批注（页面归一化坐标）：x = 0.3000，y = 0.8000'));
      final manifest =
          jsonDecode(
                await File(
                  p.join(exported.directory, 'manifest.json'),
                ).readAsString(),
              )
              as Map<String, dynamic>;
      expect(manifest['annotations'][0]['point'], point.toJson());

      final backup = await NoteBackup(
        store: origin.store,
        attachments: origin.attachments,
      ).create(root.path);
      final restored = device('restored');
      final result = await NoteBackup(
        store: restored.store,
        attachments: restored.attachments,
      ).restore(backup.directory);
      expect(result.created, 1);
      expect(restored.store.noteForSync(note.id)?.point, point);
      expect((await restored.attachments.read(edited))?.bytes, durable.bytes);

      final assets = <String, Uint8List>{};
      final outgoing = await origin.snapshot(
        uploadAsset: (digest, bytes) async => assets[digest] = bytes,
      );
      expect(outgoing.version, 4);
      final wire = NotesSyncManifest.decode(outgoing.encode());
      expect(wire.records.single.note.point, point);
      expect(
        () => NotesSyncManifest.fromJson({...wire.toJson(), 'version': 3}),
        throwsFormatException,
      );
      final peer = device('peer');
      final merged = await peer.merge([
        wire,
      ], fetchAsset: (digest) async => assets[digest]);
      expect(merged.changed, 1);
      expect(peer.store.noteForSync(note.id)?.point, point);
      expect((await peer.attachments.read(edited))?.bytes, durable.bytes);
    },
  );
}

Annotation _note({AnnotationKind kind = AnnotationKind.region}) {
  final left = NormalizedRect(0, 0, kind == AnnotationKind.region ? .5 : 1, 1);
  final right = NormalizedRect(kind == AnnotationKind.region ? .5 : 0, 0, 1, 1);
  return Annotation(
    id: 'spread-note',
    documentId: _entry.document.id,
    publicationId: _entry.publication.id,
    pageId: const PageId('page-0'),
    pageIndex: 0,
    kind: kind,
    body: '',
    region: kind == AnnotationKind.region ? right : null,
    spread: AnnotationSpreadCapture(
      left: AnnotationSpreadPage(
        pageId: const PageId('page-1'),
        pageIndex: 1,
        region: left,
      ),
      right: AnnotationSpreadPage(
        pageId: const PageId('page-0'),
        pageIndex: 0,
        region: right,
      ),
    ),
    source: const AnnotationSourceSnapshot(
      seriesId: SeriesId('series'),
      seriesTitle: '测试漫画',
      publicationTitle: '第 1 卷',
      fingerprint: 'same-file',
      format: 'cbz',
    ),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

const _locator = SourcePageLocator(
  entryName: 'page.png',
  entryOccurrence: 0,
  archiveOrder: 0,
  uncompressedSize: 4,
  crc32: 0,
);

final _entry = LibraryEntry(
  series: Series(id: const SeriesId('series'), title: '测试漫画'),
  publication: const Publication(
    id: PublicationId('volume'),
    seriesId: SeriesId('series'),
    title: '第 1 卷',
  ),
  document: Document(
    id: const DocumentId('comic'),
    format: DocumentFormat.cbz,
    pageCount: 2,
    fingerprint: 'same-file',
  ),
);

class _SpreadDocument extends ComicDocument {
  final reads = <int>[];

  @override
  DocumentId get id => _entry.document.id;
  @override
  String get fingerprint => _entry.document.fingerprint!;
  @override
  List<ComicPage> get pages => [
    for (var index = 0; index < 2; index++)
      ComicPage(
        id: PageId('page-$index'),
        index: index,
        locator: _locator,
        size: 0,
      ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.sourceName,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    final pixels = img.Image(width: 12, height: 8);
    img.fill(
      pixels,
      color: index == 0 ? img.ColorRgb8(255, 0, 0) : img.ColorRgb8(0, 0, 255),
    );
    return img.encodePng(pixels);
  }

  @override
  void close() {}
}
