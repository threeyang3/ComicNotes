import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory temp;
  late Uint8List png;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('notes-sync-test-');
    png = image.encodePng(image.Image(width: 8, height: 8));
  });

  tearDown(() => temp.delete(recursive: true));

  NotesSyncData device(String name) {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    return NotesSyncData(
      store: SqliteAnnotationStore(database),
      attachments: NoteAttachments('${temp.path}/$name'),
    );
  }

  Future<void> saveImage(NotesSyncData data, Annotation note) =>
      data.attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: png,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
          provenance: {'fingerprint': 'fixture-fingerprint'},
        ),
      );

  test(
    'deduplicates identical verified images and restores exact note anchors',
    () async {
      final a = device('a'), b = device('b');
      final note = _note();
      final other = _note(id: 'other');
      a.store.saveAll([note, other]);
      await saveImage(a, note);
      await saveImage(a, other);
      final assets = <String, Uint8List>{};
      var writes = 0;
      final manifest = await a.snapshot(
        uploadAsset: (digest, bytes) async {
          writes++;
          assets[digest] = bytes;
        },
      );
      expect(writes, 1);
      final published = NotesSyncManifest.decode(manifest.encode());
      expect(published.assetDigests, hasLength(1));

      final merged = await b.merge([
        published,
      ], fetchAsset: (key) async => assets[key]);
      expect(merged.changed, 2);
      expect(merged.pendingAttachments, 0);
      expect(b.store.noteForSync(note.id)?.toJson(), note.toJson());
      expect((await b.attachments.read(note))?.bytes, png);
      expect(
        (await b.attachments.read(note))?.provenance?['fingerprint'],
        'fixture-fingerprint',
      );

      final reexport = await b.snapshot(
        previous: [published],
        uploadAsset: (_, _) async => fail('Published digest must be reused'),
      );
      expect(reexport.encode(), manifest.encode());
    },
  );

  test(
    'unavailable declared PNG defers merge and is fetched on the next sync',
    () async {
      final a = device('a'), b = device('b');
      final note = _note();
      a.store.save(note);
      await saveImage(a, note);
      final manifest = await a.snapshot(uploadAsset: (_, _) async {});

      final missing = await b.merge([manifest], fetchAsset: (_) async => null);
      expect(missing.pendingAttachments, 1);
      expect(b.store.noteForSync(note.id), isNull);

      final bad = await b.merge(
        [manifest],
        fetchAsset: (_) async {
          return image.encodePng(image.Image(width: 9, height: 8));
        },
      );
      expect(bad.pendingAttachments, 1);
      expect(b.store.noteForSync(note.id), isNull);

      final recovered = await b.merge([manifest], fetchAsset: (_) async => png);
      expect(recovered.pendingAttachments, 0);
      expect(b.store.noteForSync(note.id)?.body, note.body);
      expect((await b.attachments.read(note))?.bytes, png);
    },
  );

  test(
    'trash and restore sync by edit time; permanent deletion beats stale peers',
    () async {
      final a = device('a'), b = device('b');
      final initial = _note(bookmark: true);
      a.store.save(initial);
      final before = await a.snapshot(uploadAsset: (_, _) async {});
      await b.merge([before], fetchAsset: (_) async => null);
      expect(b.store.noteForSync(initial.id)?.deletedAt, isNull);

      final trashed = _note(bookmark: true, revision: 2, deleted: true);
      a.store.save(trashed);
      final trash = await a.snapshot(uploadAsset: (_, _) async {});
      await b.merge([before, trash], fetchAsset: (_) async => null);
      expect(b.store.noteForSync(initial.id)?.deletedAt, trashed.deletedAt);

      b.store.save(_note(bookmark: true, revision: 3));
      final restore = await b.snapshot(uploadAsset: (_, _) async {});
      await a.merge([restore], fetchAsset: (_) async => null);
      expect(a.store.noteForSync(initial.id)?.deletedAt, isNull);

      a.store.delete(initial.id);
      final deletion = await a.snapshot(uploadAsset: (_, _) async {});
      await b.merge([before, restore, deletion], fetchAsset: (_) async => null);
      expect(b.store.noteForSync(initial.id), isNull);
      await b.merge([restore], fetchAsset: (_) async => null);
      expect(b.store.noteForSync(initial.id), isNull);
      expect(b.store.permanentDeletions(), contains(initial.id));
      expect(() => b.store.save(initial), throwsStateError);
    },
  );

  test('a concurrent local edit during PNG fetch survives the merge', () async {
    final a = device('a'), b = device('b');
    final remote = _note(revision: 2);
    a.store.save(remote);
    await saveImage(a, remote);
    final manifest = await a.snapshot(uploadAsset: (_, _) async {});
    b.store.save(_note());

    final local = _note(revision: 3, title: 'Local newer title');
    final outcome = await b.merge(
      [manifest],
      fetchAsset: (_) async {
        b.store.save(local);
        return png;
      },
    );

    expect(outcome.conflicts, 1);
    expect(b.store.noteForSync(remote.id)?.title, local.title);
    expect((await b.attachments.read(local))?.bytes, png);
  });

  test(
    'SQLite failure after attachment installation rolls the new PNG back',
    () async {
      final a = device('a');
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final b = NotesSyncData(
        store: SqliteAnnotationStore(database),
        attachments: NoteAttachments('${temp.path}/b'),
      );
      final note = _note();
      a.store.save(note);
      await saveImage(a, note);
      final manifest = await a.snapshot(uploadAsset: (_, _) async {});
      database.execute('''
      CREATE TRIGGER reject_incoming_note BEFORE INSERT ON annotations
      BEGIN SELECT RAISE(ABORT, 'synthetic database error'); END
    ''');

      await expectLater(
        b.merge([manifest], fetchAsset: (_) async => png),
        throwsA(isA<SqliteException>()),
      );
      expect(b.store.noteForSync(note.id), isNull);
      expect(await b.attachments.read(note), isNull);
    },
  );
}

Annotation _note({
  String id = 'shared-note',
  int revision = 1,
  bool bookmark = false,
  bool deleted = false,
  String title = 'Shared title',
}) => Annotation(
  id: id,
  documentId: 'volume-a',
  publicationId: 'publication-a',
  pageId: 'page-unique-key',
  pageIndex: 7,
  kind: bookmark ? AnnotationKind.bookmark : AnnotationKind.region,
  region: bookmark ? null : NormalizedRect(.1, .2, .6, .7),
  coordinateSpaceVersion: 2,
  title: title,
  body: 'Shared note body',
  tags: ['A', 'B'],
  reviewStatus: AnnotationReviewStatus.organized,
  source: const AnnotationSourceSnapshot(
    seriesTitle: 'Series A',
    publicationTitle: 'Volume A',
    fingerprint: 'fixture-fingerprint',
    format: 'cbz',
  ),
  createdAt: DateTime.utc(2026, 11, 1),
  updatedAt: DateTime.utc(2026, 11, revision),
  deletedAt: deleted ? DateTime.utc(2026, 11, revision) : null,
);
