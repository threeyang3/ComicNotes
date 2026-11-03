import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late NoteAttachments attachments;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('note-health-');
    attachments = NoteAttachments('${root.path}/attachments');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'inspection distinguishes missing, corrupt and mismatched anchors',
    () async {
      final note = _item('inspect').note;
      expect(
        (await attachments.inspect(note)).state,
        NoteAttachmentState.missing,
      );
      await attachments.save(note, _resolved());
      final healthy = await attachments.inspect(note);
      expect(healthy.state, NoteAttachmentState.healthy);
      expect(healthy.byteLength, greaterThan(0));
      expect(healthy.fingerprint, 'v1');
      final file = File('${attachments.managedPath(note)}/image.png');
      await file.delete();
      final missing = await attachments.inspect(note);
      expect(missing.state, NoteAttachmentState.missing);
      expect(missing.hasMetadata, isTrue);
      expect(await attachments.read(note), isNull);
      await file.writeAsBytes([0, 1, 2]);
      expect(
        (await attachments.inspect(note)).state,
        NoteAttachmentState.corrupt,
      );
      await expectLater(attachments.read(note), throwsFormatException);
      final moved = Annotation.fromJson({...note.toJson(), 'pageId': 'other'});
      expect(
        (await attachments.inspect(moved)).state,
        NoteAttachmentState.anchorMismatch,
      );
      expect(await attachments.read(moved), isNull);
    },
  );

  test('offline source keeps the validated image usable', () async {
    final item = _item('offline', sourceAvailable: false);
    await attachments.save(item.note, _resolved());
    var opens = 0;
    final previews = NoteThumbnails((_) async {
      opens++;
      throw StateError('source removed');
    }, attachments: attachments);
    addTearDown(previews.dispose);
    final health = await previews.inspect(item);
    expect(health.sourceState, NoteSourceState.unavailable);
    expect(health.attachment.state, NoteAttachmentState.healthy);
    expect(
      await previews.loadFull(item),
      (await attachments.read(item.note))!.bytes,
    );
    expect(opens, 0);
  });

  test(
    'missing image is repaired only after exact version and page validation',
    () async {
      final item = _item('repair');
      await attachments.save(item.note, _resolved());
      await File('${attachments.managedPath(item.note)}/image.png').delete();
      final documents = <_Document>[];
      final previews = NoteThumbnails((_) async {
        final document = _Document();
        documents.add(document);
        return document;
      }, attachments: attachments);
      addTearDown(previews.dispose);
      expect(await previews.loadFull(item), isNull);
      expect(
        documents,
        isEmpty,
        reason: 'ordinary preview cannot silently repair',
      );
      expect((await previews.inspect(item)).canRepair, isTrue);
      await previews.repair(item);
      expect(
        (await attachments.inspect(item.note)).state,
        NoteAttachmentState.healthy,
      );
      expect(
        img.decodePng((await attachments.read(item.note))!.bytes)!.width,
        6,
      );
      expect(documents.every((document) => document.closed), isTrue);
    },
  );

  test(
    'wrong version or missing stable page refuses recovery without touching original',
    () async {
      final item = _item('wrong-version');
      await attachments.save(item.note, _resolved());
      final file = File('${attachments.managedPath(item.note)}/image.png');
      await file.writeAsBytes([7, 8, 9]);
      final metadata = await File(
        '${attachments.managedPath(item.note)}/source.json',
      ).readAsString();
      for (final document in [
        _Document(fingerprint: 'v2'),
        _Document(pageId: 'different'),
      ]) {
        final previews = NoteThumbnails(
          (_) async => document,
          attachments: attachments,
        );
        final health = await previews.inspect(item);
        expect(health.canRepair, isFalse);
        await expectLater(previews.repair(item), throwsStateError);
        expect(await file.readAsBytes(), [7, 8, 9]);
        expect(
          await File(
            '${attachments.managedPath(item.note)}/source.json',
          ).readAsString(),
          metadata,
        );
        previews.dispose();
      }
    },
  );

  test(
    'conflicting captured fingerprints refuse repair without replacing either record',
    () async {
      final original = _item('conflicting-source-records');
      final note = Annotation.fromJson({
        ...original.note.toJson(),
        'source': {
          'seriesTitle': '漫画',
          'publicationTitle': '第一卷',
          'fingerprint': 'v2',
        },
      });
      final item = NoteGalleryItem(original.entry, note);
      await attachments.save(
        note,
        _resolved(),
      ); // Attachment captured v1, snapshot says v2.
      final file = File('${attachments.managedPath(note)}/image.png');
      await file.writeAsBytes([7, 8, 9]);
      final metadata = File('${attachments.managedPath(note)}/source.json');
      final originalMetadata = await metadata.readAsBytes();
      final previews = NoteThumbnails(
        (_) async => _Document(fingerprint: 'v1'),
        attachments: attachments,
      );
      addTearDown(previews.dispose);

      final health = await previews.inspect(item);
      expect(health.sourceState, NoteSourceState.versionMismatch);
      expect(health.canRepair, isFalse);
      await expectLater(previews.repair(item), throwsStateError);
      await expectLater(
        attachments.repair(note, _resolved(), expectedFingerprint: 'v1'),
        throwsStateError,
      );
      expect(await file.readAsBytes(), [7, 8, 9]);
      expect(await metadata.readAsBytes(), originalMetadata);
      expect(note.source!.fingerprint, 'v2');
    },
  );

  test('failed regeneration leaves the damaged attachment intact', () async {
    final item = _item('bad-regeneration');
    await attachments.save(item.note, _resolved());
    final file = File('${attachments.managedPath(item.note)}/image.png');
    await file.writeAsBytes([7, 8]);
    final previews = NoteThumbnails(
      (_) async => _Document(bytes: Uint8List.fromList([1])),
      attachments: attachments,
    );
    addTearDown(previews.dispose);
    await expectLater(previews.repair(item), throwsFormatException);
    expect(await file.readAsBytes(), [7, 8]);
    expect(
      (await attachments.inspect(item.note)).state,
      NoteAttachmentState.corrupt,
    );
  });

  test(
    'captured snapshot repairs a completely missing attachment only on request',
    () async {
      final original = _item('missing-all');
      final note = Annotation.fromJson({
        ...original.note.toJson(),
        'source': {
          'seriesTitle': '漫画',
          'publicationTitle': '第一卷',
          'fingerprint': 'v1',
        },
      });
      final item = NoteGalleryItem(original.entry, note);
      var opens = 0;
      final previews = NoteThumbnails((_) async {
        opens++;
        return _Document();
      }, attachments: attachments);
      addTearDown(previews.dispose);
      expect(await previews.loadFull(item), isNull);
      expect(
        opens,
        0,
        reason:
            'ordinary viewing must not silently regenerate a lost attachment',
      );
      final health = await previews.inspect(item);
      expect(health.capturedFingerprint, 'v1');
      expect(health.sourceState, NoteSourceState.verified);
      expect(health.canRepair, isTrue);
      await previews.repair(item);
      expect(
        (await attachments.inspect(note)).state,
        NoteAttachmentState.healthy,
      );
    },
  );

  test(
    'captured snapshot refuses a newer source even if catalog now points to it',
    () async {
      final original = _item('missing-different-version');
      final note = Annotation.fromJson({
        ...original.note.toJson(),
        'source': {
          'seriesTitle': '漫画',
          'publicationTitle': '第一卷',
          'fingerprint': 'v1',
        },
      });
      final item = NoteGalleryItem(original.entry, note);
      final previews = NoteThumbnails(
        (_) async => _Document(fingerprint: 'v2'),
        attachments: attachments,
      );
      addTearDown(previews.dispose);
      expect(
        (await previews.inspect(item)).sourceState,
        NoteSourceState.versionMismatch,
      );
      await expectLater(previews.repair(item), throwsStateError);
      expect(await attachments.read(note), isNull);
    },
  );

  test(
    'unversioned legacy attachments can be read but never blindly repaired',
    () async {
      final item = _item('no-fingerprint');
      await attachments.save(
        item.note,
        ResolvedAnnotationImage(
          bytes: _png(),
          quality: AnnotationImageQuality.original,
        ),
      );
      await File('${attachments.managedPath(item.note)}/image.png').delete();
      final previews = NoteThumbnails(
        (_) async => _Document(),
        attachments: attachments,
      );
      addTearDown(previews.dispose);
      expect(
        (await previews.inspect(item)).sourceState,
        NoteSourceState.unverified,
      );
      await expectLater(previews.repair(item), throwsStateError);
    },
  );

  test(
    'orphan collection protects referenced trash, young files, unknown entries and links',
    () async {
      final active = _item('active').note;
      final trash = _item('trash').note;
      final orphan = _item('orphan').note;
      final unknown = _item('unknown').note;
      for (final note in [active, trash, orphan, unknown]) {
        await attachments.save(note, _resolved());
      }
      await File(
        '${attachments.managedPath(unknown)}/user.txt',
      ).writeAsString('keep');
      final outside = await Directory('${root.path}/outside').create();
      await File('${outside.path}/keep.png').writeAsBytes([1]);
      final symlinkName = sha256.convert(utf8.encode('linked')).toString();
      await Link('${attachments.directory}/$symlinkName').create(outside.path);
      final refs = [active, trash];
      expect(await attachments.collectOrphans(currentNotes: () => refs), 0);
      final stats = await attachments.statistics(refs);
      expect(stats.orphanCount, 2);
      expect(stats.imageCount, 4);
      expect(stats.totalBytes, greaterThan(0));
      expect(
        await attachments.collectOrphans(
          currentNotes: () => refs,
          now: DateTime.now().add(const Duration(days: 2)),
        ),
        1,
      );
      expect(await attachments.read(active), isNotNull);
      expect(await attachments.read(trash), isNotNull);
      expect(
        await Directory(attachments.managedPath(orphan)).exists(),
        isFalse,
      );
      expect(
        await File('${attachments.managedPath(unknown)}/user.txt').exists(),
        isTrue,
      );
      expect(await File('${outside.path}/keep.png').exists(), isTrue);
      expect(
        await Link('${attachments.directory}/$symlinkName').exists(),
        isTrue,
      );
    },
  );

  test('collection rechecks references before deleting an orphan', () async {
    final note = _item('newly-referenced').note;
    await attachments.save(note, _resolved());
    var reads = 0;
    expect(
      await attachments.collectOrphans(
        currentNotes: () => ++reads == 1 ? [] : [note],
        now: DateTime.now().add(const Duration(days: 2)),
      ),
      0,
    );
    expect(await attachments.read(note), isNotNull);
  });

  test(
    'failed database commit removes only its newly created attachment',
    () async {
      final note = _item('failed-commit').note;
      await expectLater(
        attachments.commit(
          note,
          _resolved(),
          saveNote: () async => throw StateError('disk full'),
        ),
        throwsStateError,
      );
      expect(await Directory(attachments.managedPath(note)).exists(), isFalse);
      await attachments.save(note, _resolved());
      final before = (await attachments.read(note))!.bytes;
      await expectLater(
        attachments.commit(
          note,
          _resolved(),
          saveNote: () async => throw StateError('database failure'),
        ),
        throwsStateError,
      );
      expect((await attachments.read(note))!.bytes, before);
    },
  );

  test(
    'same identity commits serialize rollback before a later successful save',
    () async {
      final note = _item('serialized').note;
      final entered = Completer<void>();
      final gate = Completer<void>();
      final failed = attachments.commit(
        note,
        _resolved(),
        saveNote: () async {
          entered.complete();
          await gate.future;
          throw StateError('failed');
        },
      );
      final failedExpectation = expectLater(failed, throwsStateError);
      await entered.future;
      var saved = false;
      final success = attachments.commit(
        note,
        _resolved(),
        saveNote: () async {
          saved = true;
        },
      );
      expect(saved, isFalse);
      gate.complete();
      await failedExpectation;
      await success;
      expect(saved, isTrue);
      expect(await attachments.read(note), isNotNull);
    },
  );

  test(
    'maintenance waits for a note commit before checking its references',
    () async {
      final note = _item('commit-during-maintenance').note;
      await attachments.save(note, _resolved());
      final entered = Completer<void>();
      final gate = Completer<void>();
      final references = <Annotation>[];
      final commit = attachments.commit(
        note,
        _resolved(),
        saveNote: () async {
          entered.complete();
          await gate.future;
          references.add(note);
        },
      );
      await entered.future;
      final cleanup = attachments.collectOrphans(
        currentNotes: () => references,
        now: DateTime.now().add(const Duration(days: 2)),
      );
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await commit;
      expect(await cleanup, 0);
      expect(await attachments.read(note), isNotNull);
    },
  );

  test(
    'exact restore retains PNG bytes and refuses conflicting overwrites',
    () async {
      final note = _item('exact').note;
      final bytes = _png();
      final image = ResolvedAnnotationImage(
        bytes: bytes,
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
        provenance: {'fingerprint': 'v1'},
      );
      expect(await attachments.restoreExact(note, image), isTrue);
      expect((await attachments.read(note))!.bytes, bytes);
      expect(await attachments.restoreExact(note, image), isFalse);
      await expectLater(
        attachments.restoreExact(
          note,
          ResolvedAnnotationImage(
            bytes: _png(width: 12),
            quality: AnnotationImageQuality.original,
            alreadyCropped: true,
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        attachments.discardNew(note, expectedSha256: 'wrong'),
        throwsStateError,
      );
      expect((await attachments.read(note))!.bytes, bytes);
      await attachments.discardNew(
        note,
        expectedSha256: sha256.convert(bytes).toString(),
      );
      expect(await attachments.read(note), isNull);
    },
  );
}

Uint8List _png({int width = 10}) =>
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 8)));
ResolvedAnnotationImage _resolved() => ResolvedAnnotationImage(
  bytes: _png(),
  quality: AnnotationImageQuality.original,
  provenance: {'fingerprint': 'v1', 'pageId': 'page'},
);

NoteGalleryItem _item(String id, {bool sourceAvailable = true}) {
  final entry = LibraryEntry(
    series: Series(id: const SeriesId('series'), title: '漫画'),
    publication: Publication(
      id: const PublicationId('publication'),
      seriesId: const SeriesId('series'),
      title: '第一卷',
    ),
    document: Document(
      id: const DocumentId('document'),
      format: DocumentFormat.cbz,
      pageCount: 1,
      fingerprint: 'v1',
    ),
  );
  return NoteGalleryItem(
    entry,
    Annotation(
      id: id,
      documentId: entry.document.id,
      pageId: 'page',
      pageIndex: 0,
      kind: AnnotationKind.region,
      region: NormalizedRect(.25, 0, .75, 1),
      body: '',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ),
    sourceAvailable: sourceAvailable,
  );
}

class _Document extends ComicDocument {
  _Document({this.fingerprint = 'v1', this.pageId = 'page', Uint8List? bytes})
    : bytes = bytes ?? _png();
  @override
  final String fingerprint;
  final String pageId;
  final Uint8List bytes;
  bool closed = false;
  @override
  DocumentId get id => const DocumentId('document');
  @override
  List<ComicPage> get pages => [
    ComicPage(
      id: PageId(pageId),
      index: 0,
      locator: _locator,
      size: bytes.length,
    ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    DocumentPage(
      id: PageId(pageId),
      pageIndex: 0,
      sourceName: 'page.png',
      locator: _locator,
    ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => bytes;
  @override
  void close() => closed = true;
}

const _locator = SourcePageLocator(
  entryName: 'page.png',
  entryOccurrence: 0,
  archiveOrder: 0,
  uncompressedSize: 4,
  crc32: 0,
);
