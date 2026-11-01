import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';

void main() {
  test(
    'durable crop survives reopen and body edits, exports offline without double cropping',
    () async {
      final root = await Directory.systemTemp.createTemp('note-attachment-');
      addTearDown(() => root.delete(recursive: true));
      final store = NoteAttachments('${root.path}/attachments');
      final note = Annotation(
        id: 'note/unsafe',
        documentId: 'doc',
        pageId: 'page',
        publicationId: 'volume',
        pageIndex: 9,
        kind: AnnotationKind.region,
        region: NormalizedRect(.25, 0, .75, 1),
        body: 'note',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final pixels = img.Image(width: 100, height: 80);
      await store.save(
        note,
        ResolvedAnnotationImage(
          bytes: Uint8List.fromList(img.encodePng(pixels)),
          quality: AnnotationImageQuality.original,
          provenance: {
            'seriesTitle': 'Series',
            'publicationTitle': 'Volume',
            'fingerprint': 'original-version',
            'pageIndex': 9,
          },
        ),
      );
      final reopened = NoteAttachments(store.directory);
      final edited = Annotation.fromJson({...note.toJson(), 'body': 'edited'});
      final saved = (await reopened.read(edited))!;
      expect(img.decodePng(saved.bytes)!.width, 50);
      expect(saved.provenance!['pageId'], 'page');
      expect(saved.provenance!['documentId'], 'doc');
      expect(saved.provenance!['pageIndex'], 9);
      expect(saved.provenance!['fingerprint'], 'original-version');
      final changed = Annotation.fromJson({
        ...note.toJson(),
        'pageId': 'other',
      });
      expect(await reopened.read(changed), isNull);
      final entry = LibraryEntry(
        series: Series(id: const SeriesId('series'), title: 'Series'),
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: const SeriesId('series'),
          title: 'Volume',
        ),
        document: Document(
          id: const DocumentId('doc'),
          format: DocumentFormat.cbz,
          pageCount: 10,
        ),
      );
      final thumbnails = NoteThumbnails(
        (_) async => throw StateError('offline'),
        attachments: reopened,
      );
      expect(
        await thumbnails.load(NoteGalleryItem(entry, edited)),
        saved.bytes,
      );
      thumbnails.dispose();
      // Exporter requires safe IDs; storage itself never interpolates IDs into paths.
      final exportNote = Annotation.fromJson({
        ...edited.toJson(),
        'id': 'safe-note',
      });
      await reopened.save(exportNote, saved);
      final export =
          await AnnotationExportService(
            resolveImage: (note) async => (await reopened.read(note))!,
          ).export(
            destination: root.path,
            title: 'Notes',
            annotations: [exportNote],
          );
      final image = img.decodePng(
        await File('${export.directory}/assets/safe-note.png').readAsBytes(),
      )!;
      expect([image.width, image.height], [50, 80]);
      final manifest = jsonDecode(
        await File('${export.directory}/manifest.json').readAsString(),
      );
      expect(manifest['assets']['safe-note']['source']['pageId'], 'page');
      expect(manifest['assets']['safe-note']['source']['pageIndex'], 9);
    },
  );
  test('invalid images leave no published attachment', () async {
    final root = await Directory.systemTemp.createTemp('note-attachment-fail-');
    addTearDown(() => root.delete(recursive: true));
    final store = NoteAttachments(root.path);
    final note = Annotation(
      id: 'note',
      documentId: 'doc',
      pageId: 'page',
      kind: AnnotationKind.region,
      region: NormalizedRect(0, 0, 1, 1),
      body: 'body',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await expectLater(
      store.save(
        note,
        ResolvedAnnotationImage(
          bytes: Uint8List.fromList([1, 2]),
          quality: AnnotationImageQuality.original,
        ),
      ),
      throwsA(anything),
    );
    expect(await store.read(note), isNull);
    expect(await root.list().toList(), isEmpty);
  });
}
