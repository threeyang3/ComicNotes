import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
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

  test('a corrupt remote screenshot does not block unrelated notes', () async {
    final a = device('a'), b = device('b');
    final damaged = _note(id: 'first');
    final unaffected = _note(id: 'second', bookmark: true);
    a.store.saveAll([damaged, unaffected]);
    await saveImage(a, damaged);
    final manifest = await a.snapshot(uploadAsset: (_, _) async {});

    final outcome = await b.merge(
      [manifest],
      fetchAsset: (_) async => throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Wrong PNG digest',
        retryable: false,
      ),
    );
    expect(outcome.pendingAttachments, 1);
    expect(b.store.noteForSync(damaged.id), isNull);
    expect(b.store.noteForSync(unaffected.id)?.toJson(), unaffected.toJson());

    final recovered = await b.merge([manifest], fetchAsset: (_) async => png);
    expect(recovered.pendingAttachments, 0);
    expect(b.store.noteForSync(damaged.id)?.toJson(), damaged.toJson());
    expect((await b.attachments.read(damaged))?.bytes, png);
  });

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
    'same-time V1 trash fork is retained and resolved without changing content',
    () async {
      final b = device('b');
      final path = '${temp.path}/durable.sqlite';
      var database = sqlite3.open(path);
      addTearDown(() => database.dispose());
      final a = NotesSyncData(
        store: SqliteAnnotationStore(database),
        attachments: NoteAttachments('${temp.path}/a'),
      );
      final active = _note();
      final trashed = Annotation.fromJson({
        ...active.toJson(),
        'deletedAt': '2026-11-03T00:00:00.000Z',
      });
      NotesSyncManifest legacy(Annotation note) => NotesSyncManifest.fromJson({
        'format': 'manjian-notes-sync',
        'version': 1,
        'records': [
          {'note': note.toJson()},
        ],
        'deleted': <String>[],
      }, expectedVersion: 1);
      final old = [legacy(active), legacy(trashed)];
      a.store.save(active);
      await saveImage(a, active);
      final result = await a.merge(old, fetchAsset: (_) async => null);
      expect(result.conflicts, 1);
      expect(result.changed, 0);

      database.dispose();
      database = sqlite3.open(path);
      final reopened = NotesSyncData(
        store: SqliteAnnotationStore(database),
        attachments: a.attachments,
      );
      final fork = reopened.conflicts.single;
      expect(fork.trashConflict, isTrue);
      expect(fork.contentConflict, isFalse);
      expect(
        fork.trashVersions.map((variant) => variant.note.deletedAt),
        unorderedEquals([null, trashed.deletedAt]),
      );
      // A fresh body edit carries no authority over the unresolved trash fork.
      final edited =
          NoteService(
            reopened.store,
            now: () => DateTime.utc(2026, 11, 8),
          ).update(
            active,
            body: 'Body edited while awaiting a choice',
            tags: active.tags,
          );
      final afterEdit = reopened.conflicts.single;
      expect(afterEdit.trashConflict, isTrue);
      expect(afterEdit.contentConflict, isFalse);
      await reopened.resolveConflict(
        active.id,
        trashSelection: afterEdit.trashVersions
            .singleWhere((v) => v.note.deletedAt != null)
            .key,
        fetchAsset: (_) async =>
            fail('State choice must not read remote image'),
      );
      expect(reopened.conflicts, isEmpty);
      final resolved = {
        ...edited.toJson(),
        'deletedAt': trashed.deletedAt!.toIso8601String(),
      };
      expect(reopened.store.noteForSync(active.id)?.toJson(), resolved);
      expect((await reopened.attachments.read(active))?.bytes, png);

      final repaired = NotesSyncManifest.decode(
        (await reopened.snapshot(uploadAsset: (_, _) async {})).encode(),
      );
      final incoming = await b.merge([
        ...old,
        repaired,
      ], fetchAsset: (_) async => png);
      expect(incoming.conflicts, 0);
      expect(b.store.noteForSync(active.id)?.toJson(), resolved);
      expect((await b.attachments.read(active))?.bytes, png);
    },
  );

  test(
    'offline body and tag edits survive as separate persistent versions',
    () async {
      final a = device('a'), b = device('b'), c = device('c');
      final note = _note(bookmark: true);
      a.store.save(note);
      Future<NotesSyncManifest> publish(NotesSyncData data) async =>
          NotesSyncManifest.decode(
            (await data.snapshot(uploadAsset: (_, _) async {})).encode(),
          );
      Future<Uint8List?> fetch(String _) async => null;
      final common = await publish(a);
      await b.merge([common], fetchAsset: fetch);

      final aService = NoteService(
        a.store,
        now: () => DateTime.utc(2026, 11, 2),
      );
      final bService = NoteService(
        b.store,
        now: () => DateTime.utc(2026, 11, 10),
      );
      final body = aService.update(note, body: 'Edited body', tags: note.tags);
      final tags = bService
          .changeTags([note], ['edited tag'], operation: NoteTagOperation.add)
          .single;
      final left = await publish(a), right = await publish(b);
      final merged = await a.merge([common, left, right], fetchAsset: fetch);
      expect(merged.conflicts, 1);
      expect(a.store.noteForSync(note.id)?.body, body.body);
      final retained = await publish(a);
      expect(
        retained.conflicts.map((record) => record.note.toJson()),
        unorderedEquals([tags.toJson(), body.toJson()]),
      );

      // The peer can review both branches even when only one manifest survives.
      await c.merge([retained], fetchAsset: fetch);
      final fork = c.conflicts.single;
      expect(fork.contentConflict, isTrue);
      expect(fork.trashConflict, isFalse);
      await c.resolveConflict(
        note.id,
        contentSelection: fork.contentVersions
            .singleWhere((v) => v.note.body == body.body)
            .key,
        fetchAsset: fetch,
      );
      final resolved = await publish(c);
      final peer = await b.merge([
        left,
        right,
        retained,
        resolved,
      ], fetchAsset: fetch);
      expect(peer.conflicts, 0);
      expect(b.conflicts, isEmpty);
      expect(b.store.noteForSync(note.id)?.toJson(), body.toJson());
      expect((await b.merge([right], fetchAsset: fetch)).changed, 0);
    },
  );

  test(
    'a trash operation and an offline content edit merge independently',
    () async {
      final a = device('a'), b = device('b');
      final note = _note(bookmark: true);
      a.store.save(note);
      Future<void> discardUpload(String _, Uint8List _) async {}
      Future<Uint8List?> fetch(String _) async => null;
      final common = await a.snapshot(uploadAsset: discardUpload);
      await b.merge([common], fetchAsset: fetch);
      final trashed = NoteService(
        a.store,
        now: () => DateTime.utc(2026, 11, 2),
      ).deleteAll([note]).single;
      final edited = NoteService(
        b.store,
        now: () => DateTime.utc(2026, 11, 3),
      ).update(note, body: 'Body edited before seeing trash', tags: note.tags);
      final aVersion = await a.snapshot(uploadAsset: discardUpload);
      final bVersion = await b.snapshot(uploadAsset: discardUpload);
      for (final device in [a, b]) {
        final outcome = await device.merge([
          aVersion,
          bVersion,
        ], fetchAsset: fetch);
        expect(outcome.conflicts, 0);
        expect(device.store.noteForSync(note.id)?.toJson(), {
          ...edited.toJson(),
          'deletedAt': trashed.deletedAt!.toIso8601String(),
        });
      }
    },
  );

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
