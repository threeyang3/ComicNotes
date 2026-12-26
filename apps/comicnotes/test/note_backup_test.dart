import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_backup.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

Annotation _note(
  String id, {
  AnnotationKind kind = AnnotationKind.region,
  DateTime? deletedAt,
}) => Annotation(
  id: id,
  documentId: 'original-document',
  pageId: 'stable-page',
  publicationId: 'original-volume',
  pageIndex: 8,
  kind: kind,
  region: kind == AnnotationKind.region ? NormalizedRect(.1, .2, .6, .9) : null,
  title: '雨夜的告别',
  body: '不依赖原漫画的感想',
  tags: ['构图', '情绪'],
  reviewStatus: AnnotationReviewStatus.organized,
  deletedAt: deletedAt,
  source: const AnnotationSourceSnapshot(
    seriesTitle: '原作作品',
    publicationTitle: '第三卷',
    fingerprint: 'exact-original-version',
    format: 'cbz',
  ),
  createdAt: DateTime.utc(2026, 11, 1),
  updatedAt: DateTime.utc(2026, 11, 2),
);

Uint8List _png({int red = 24}) {
  final image = img.Image(width: 7, height: 5);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      image.setPixelRgba(x, y, red, x * 20, y * 30, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(image, level: 1));
}

ResolvedAnnotationImage _image(Uint8List bytes) => ResolvedAnnotationImage(
  bytes: bytes,
  alreadyCropped: true,
  quality: AnnotationImageQuality.original,
  provenance: const {
    'seriesTitle': '原作作品',
    'publicationTitle': '第三卷',
    'fingerprint': 'exact-original-version',
    'pageId': 'stable-page',
    'pageIndex': 8,
  },
);

Map<String, dynamic> _manifest(String directory) =>
    jsonDecode(File(p.join(directory, 'notes-backup.json')).readAsStringSync())
        as Map<String, dynamic>;

void _writeManifest(String directory, Map<String, dynamic> manifest) => File(
  p.join(directory, 'notes-backup.json'),
).writeAsStringSync(jsonEncode(manifest));

List<Annotation> _all(AnnotationStore store) {
  final count = store.count(AnnotationQuery(deletion: AnnotationDeletion.all));
  return store.query(
    AnnotationQuery(
      deletion: AnnotationDeletion.all,
      limit: count == 0 ? 1 : count,
    ),
  );
}

class _AfterImageInstalled extends NoteAttachments {
  _AfterImageInstalled(super.directory, this.afterInstall);

  final void Function(Annotation note) afterInstall;

  @override
  Future<bool> restoreExact(
    Annotation note,
    ResolvedAnnotationImage restored,
  ) async {
    // Do not send the test callback's SQLite handle to the PNG isolate.
    final installed = await NoteAttachments(
      directory,
    ).restoreExact(note, restored);
    if (installed) afterInstall(note);
    return installed;
  }
}

void main() {
  late Directory root, backupParent;
  late NoteAttachments sourceImages, targetImages;
  late Uint8List png;

  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-note-backup-test-');
    backupParent = Directory(p.join(root.path, 'backups'))..createSync();
    sourceImages = NoteAttachments(p.join(root.path, 'source-images'));
    targetImages = NoteAttachments(p.join(root.path, 'target-images'));
    png = _png();
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<NoteBackupResult> backup(
    List<Annotation> notes, {
    Set<String>? imageIds,
  }) async {
    for (final note in notes) {
      if (note.kind != AnnotationKind.bookmark &&
          (imageIds == null || imageIds.contains(note.id.value))) {
        await sourceImages.restoreExact(note, _image(png));
      }
    }
    return NoteBackup(
      store: MemoryAnnotationStore(notes),
      attachments: sourceImages,
    ).create(backupParent.path);
  }

  test(
    'the first published v1 note backup restores its source snapshot',
    () async {
      // The original v1 writer predates the optional source series identity.
      final archive = Directory(p.join(backupParent.path, 'legacy'))
        ..createSync();
      File(p.join(archive.path, 'notes-backup.json')).writeAsStringSync('''
{
  "format": "manjian-notes-backup",
  "schemaVersion": 1,
  "createdAt": "2026-03-12T00:00:00.000Z",
  "annotations": [
    {
      "id": "legacy-bookmark",
      "documentId": "legacy-document",
      "pageId": "legacy-page",
      "publicationId": "legacy-volume",
      "pageIndex": 2,
      "kind": "bookmark",
      "body": "Original bookmark",
      "title": "Saved page",
      "reviewStatus": "organized",
      "deletedAt": "2026-03-12T00:00:00.000Z",
      "source": {
        "seriesTitle": "Historical series",
        "publicationTitle": "Historical volume",
        "fingerprint": "legacy-fingerprint",
        "format": "cbz"
      },
      "region": null,
      "style": {"color": 4284724893, "strokeWidth": 2.0, "opacity": 1.0},
      "tags": ["legacy"],
      "coordinateSpaceVersion": 1,
      "createdAt": "2026-03-10T00:00:00.000Z",
      "updatedAt": "2026-03-12T00:00:00.000Z"
    }
  ],
  "assets": {},
  "warnings": []
}
''');
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final target = SqliteAnnotationStore(db);
      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.path);
      expect(result.created, 1);
      expect(result.warnings, isEmpty);
      final note = _all(target).single;
      expect(note.id, const AnnotationId('legacy-bookmark'));
      expect(note.kind, AnnotationKind.bookmark);
      expect(note.body, 'Original bookmark');
      expect(note.deletedAt, DateTime.utc(2026, 3, 12));
      expect(note.source?.seriesTitle, 'Historical series');
      expect(note.source?.seriesId, isNull);
    },
  );

  test(
    'restoring an enriched legacy backup to its original library skips the unchanged note',
    () async {
      final note = Annotation.fromJson({
        ..._note('legacy').toJson(),
        'source': null,
      });
      final store = MemoryAnnotationStore([note]);
      await sourceImages.restoreExact(note, _image(png));
      final service = NoteBackup(store: store, attachments: sourceImages);
      final archive = await service.create(backupParent.path);
      expect(
        (_manifest(archive.directory)['annotations'] as List).single['source'],
        isNotNull,
      );
      final result = await service.restore(archive.directory);
      expect(result.created, 0);
      expect(result.skipped, 1);
      expect(result.conflicts, isEmpty);
      expect(_all(store).single.toJson(), note.toJson());
      expect((await sourceImages.read(note))!.bytes, orderedEquals(png));
    },
  );

  test(
    'missing series identity skips unchanged notes; differing IDs conflict',
    () async {
      Annotation withSeries(Annotation note, String id) => Annotation.fromJson({
        ...note.toJson(),
        'source': {...note.source!.toJson(), 'seriesId': id},
      });

      final legacy = _note('legacy-series');
      final existing = withSeries(_note('conflicting-series'), 'series-b');
      final archive = await backup([
        withSeries(legacy, 'series-a'),
        withSeries(existing, 'series-a'),
      ]);
      final target = MemoryAnnotationStore([legacy, existing]);
      await targetImages.restoreExact(legacy, _image(png));
      await targetImages.restoreExact(existing, _image(png));

      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.directory);

      expect(result.created, 0);
      expect(result.skipped, 1);
      expect(result.conflicts, [existing.id.value]);
      expect(
        _all(target).map((note) => note.toJson()),
        unorderedEquals([legacy.toJson(), existing.toJson()]),
      );
    },
  );

  for (final sqlite in [false, true]) {
    test(
      '${sqlite ? 'SQLite' : 'Memory'} restore without the original library preserves IDs, exact PNG, trash and metadata',
      () async {
        final active = _note('active');
        final trash = _note(
          'trash',
          kind: AnnotationKind.pageNote,
          deletedAt: DateTime.utc(2026, 11, 3),
        );
        final bookmark = _note('bookmark', kind: AnnotationKind.bookmark);
        final original = [active, trash, bookmark];
        final archive = await backup(original);
        expect(archive.noteCount, original.length);
        expect(archive.warnings, isEmpty);

        Database? db;
        final AnnotationStore target;
        if (sqlite) {
          db = sqlite3.open(p.join(root.path, 'independent.sqlite'));
          addTearDown(db.dispose);
          target = SqliteAnnotationStore(db);
          expect(SqliteLibraryCatalog(db).entries, isEmpty);
        } else {
          target = MemoryAnnotationStore();
        }
        final service = NoteBackup(store: target, attachments: targetImages);
        final result = await service.restore(archive.directory);
        expect(result.created, original.length);
        expect(result.skipped, 0);
        expect(result.conflicts, isEmpty);
        expect(result.warnings, isEmpty);
        final byId = {for (final note in _all(target)) note.id: note};
        for (final note in original) {
          expect(byId[note.id]!.toJson(), note.toJson());
          if (note.kind != AnnotationKind.bookmark) {
            final restored = (await targetImages.read(byId[note.id]!))!;
            expect(restored.bytes, png);
            expect(sha256.convert(restored.bytes), sha256.convert(png));
            expect(
              restored.provenance!['fingerprint'],
              'exact-original-version',
            );
          }
        }
        expect(target.count(AnnotationQuery()), 2);
        expect(
          target
              .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
              .single
              .id,
          trash.id,
        );
        if (db != null) expect(SqliteLibraryCatalog(db).entries, isEmpty);

        final repeated = await service.restore(archive.directory);
        expect(repeated.created, 0);
        expect(repeated.skipped, original.length);
        expect(repeated.conflicts, isEmpty);
        expect(_all(target), hasLength(original.length));
      },
    );
  }

  LibraryCatalog changedCatalog() => MemoryLibraryCatalog([
    LibraryEntry(
      series: Series(id: const SeriesId('current-series'), title: '当前作品标题'),
      publication: Publication(
        id: const PublicationId('original-volume'),
        seriesId: const SeriesId('current-series'),
        title: '当前卷册标题',
      ),
      document: Document(
        id: const DocumentId('original-document'),
        format: DocumentFormat.cbz,
        pageCount: 10,
        fingerprint: 'replacement-version-B',
      ),
    ),
  ]);

  for (final hasCatalog in [false, true]) {
    test(
      'legacy source snapshot uses saved attachment provenance ${hasCatalog ? 'instead of the current catalog version' : 'without any catalog'}',
      () async {
        final legacy = Annotation.fromJson({
          ..._note('legacy-image').toJson(),
          'source': null,
        });
        await sourceImages.restoreExact(legacy, _image(png));
        final archive = await NoteBackup(
          store: MemoryAnnotationStore([legacy]),
          attachments: sourceImages,
          catalog: hasCatalog ? changedCatalog() : null,
        ).create(backupParent.path);
        final exported = Annotation.fromJson(
          Map<String, Object?>.from(
            (_manifest(archive.directory)['annotations'] as List).single as Map,
          ),
        );
        expect(exported.source!.fingerprint, 'exact-original-version');
        expect(exported.source!.seriesTitle, '原作作品');
        expect(exported.source!.publicationTitle, '第三卷');
        final target = MemoryAnnotationStore();
        final result = await NoteBackup(
          store: target,
          attachments: targetImages,
        ).restore(archive.directory);
        expect(result.created, 1);
        final restored = _all(target).single;
        expect(restored.id, legacy.id);
        expect(restored.source!.fingerprint, 'exact-original-version');
        expect((await targetImages.read(restored))!.bytes, png);
        expect(
          (await targetImages.read(restored))!.provenance!['fingerprint'],
          restored.source!.fingerprint,
        );
      },
    );
  }

  test(
    'legacy note without a saved image never invents a capture fingerprint from the catalog',
    () async {
      final legacy = Annotation.fromJson({
        ..._note('legacy-text').toJson(),
        'source': null,
      });
      final archive = await NoteBackup(
        store: MemoryAnnotationStore([legacy]),
        attachments: sourceImages,
        catalog: changedCatalog(),
      ).create(backupParent.path);
      final target = MemoryAnnotationStore();
      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.directory);
      expect(result.created, 1);
      expect(result.warnings, hasLength(1));
      final restored = _all(target).single;
      expect(restored.source!.seriesTitle, '当前作品标题');
      expect(restored.source!.publicationTitle, '当前卷册标题');
      expect(restored.source!.fingerprint, isNull);
      expect(restored.body, legacy.body);
    },
  );

  test(
    'same identity with edited content is reported and existing data stays intact',
    () async {
      final incoming = _note('same-identity');
      final archive = await backup([incoming]);
      final existing = Annotation.fromJson({
        ...incoming.toJson(),
        'body': '用户在新设备上的更新',
        'deletedAt': DateTime.utc(2026, 11, 3).toIso8601String(),
      });
      final target = MemoryAnnotationStore([existing]);
      final originalImage = _png(red: 160);
      await targetImages.restoreExact(existing, _image(originalImage));

      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.directory);

      expect(result.created, 0);
      expect(result.skipped, 0);
      expect(result.conflicts, ['same-identity']);
      expect(_all(target).single.toJson(), existing.toJson());
      expect((await targetImages.read(existing))!.bytes, originalImage);
    },
  );

  for (final deletion in [
    'before restore',
    'during image installation',
    'catalog only',
  ]) {
    test(
      'a permanent deletion ($deletion) conflicts without blocking other notes',
      () async {
        final removed = _note('deleted');
        final fresh = _note('new');
        final archive = await backup([removed, fresh]);
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final target = SqliteAnnotationStore(db);
        if (deletion == 'catalog only') {
          db.execute(
            'INSERT INTO catalog_local_annotation_ids(annotation_id) VALUES(?)',
            [removed.id.value],
          );
        }
        if (deletion != 'during image installation') {
          target.save(removed);
          target.delete(removed.id);
        }
        final installed = <AnnotationId>[];
        final restore = NoteBackup(
          store: target,
          attachments: _AfterImageInstalled(targetImages.directory, (note) {
            installed.add(note.id);
            if (deletion == 'during image installation' &&
                note.id == removed.id) {
              target.delete(removed.id);
            }
          }),
        );
        final result = await restore.restore(archive.directory);
        expect(result.created, 1);
        expect(result.conflicts, [removed.id.value]);
        expect(result.deletionConflicts, [removed.id.value]);
        expect(result.warnings, isEmpty);
        if (deletion != 'during image installation') {
          expect(installed, [fresh.id]);
        }
        expect(_all(target).single.id, fresh.id);
        expect(await targetImages.read(removed), isNull);
        expect((await targetImages.read(fresh))?.bytes, png);
        expect(() => target.save(removed), throwsStateError);
        final repeated = await restore.restore(archive.directory);
        expect(repeated.created, 0);
        expect(repeated.skipped, 1);
        expect(repeated.conflicts, [removed.id.value]);
        expect(_all(target).single.id, fresh.id);
      },
    );
  }

  test(
    'identical note with a different existing image is a conflict',
    () async {
      final incoming = _note('same-note');
      final archive = await backup([incoming]);
      final target = MemoryAnnotationStore([incoming]);
      final originalImage = _png(red: 200);
      await targetImages.restoreExact(incoming, _image(originalImage));
      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.directory);
      expect(result.conflicts, ['same-note']);
      expect(result.skipped, 0);
      expect((await targetImages.read(incoming))!.bytes, originalImage);
    },
  );

  test(
    'notes with missing attachments keep their text and source with a warning',
    () async {
      final missing = _note('text-survives');
      final archive = await backup([missing], imageIds: {});
      expect(archive.warnings.single, contains('text-survives'));
      final target = MemoryAnnotationStore();
      final result = await NoteBackup(
        store: target,
        attachments: targetImages,
      ).restore(archive.directory);
      expect(result.created, 1);
      expect(result.warnings.single, contains('text-survives'));
      expect(
        target.forDocument('original-document').single.toJson(),
        missing.toJson(),
      );
      expect(await targetImages.read(missing), isNull);
    },
  );

  final attacks = <String, Future<void> Function(String, Map<String, dynamic>)>{
    'image hash mismatch': (directory, manifest) async {
      final asset = (manifest['assets'] as Map).values.first as Map;
      await File(
        p.join(directory, asset['path'] as String),
      ).writeAsBytes(_png(red: 210));
    },
    'image path traversal': (directory, manifest) async {
      final asset = (manifest['assets'] as Map).values.first as Map;
      asset['path'] = '../../outside.png';
      _writeManifest(directory, manifest);
    },
    'symbolic image': (directory, manifest) async {
      final asset = (manifest['assets'] as Map).values.first as Map;
      final path = p.join(directory, asset['path'] as String);
      final outside = File(p.join(root.path, 'outside.png'));
      await outside.writeAsBytes(await File(path).readAsBytes());
      await File(path).delete();
      await Link(path).create(outside.path);
    },
    'symbolic image directory': (directory, manifest) async {
      final images = Directory(p.join(directory, 'images'));
      final outside = await images.rename(p.join(root.path, 'outside-images'));
      await Link(images.path).create(outside.path);
    },
    'symbolic manifest': (directory, manifest) async {
      final file = File(p.join(directory, 'notes-backup.json'));
      final outside = await file.rename(
        p.join(root.path, 'outside-manifest.json'),
      );
      await Link(file.path).create(outside.path);
    },
    'unsupported schema': (directory, manifest) async {
      manifest['schemaVersion'] = 99;
      _writeManifest(directory, manifest);
    },
    'fractional type for schema version': (directory, manifest) async {
      manifest['schemaVersion'] = 1.0;
      _writeManifest(directory, manifest);
    },
    'invalid note shape': (directory, manifest) async {
      (manifest['annotations'] as List).add('corrupt');
      _writeManifest(directory, manifest);
    },
    'invalid declared attachment': (directory, manifest) async {
      (manifest['assets'] as Map)['incoming'] = null;
      _writeManifest(directory, manifest);
    },
    'duplicate annotation identity': (directory, manifest) async {
      (manifest['annotations'] as List).add(
        (manifest['annotations'] as List).first,
      );
      _writeManifest(directory, manifest);
    },
    'unknown attachment identity': (directory, manifest) async {
      final assets = manifest['assets'] as Map;
      assets['unknown-note'] = assets.values.first;
      _writeManifest(directory, manifest);
    },
  };

  for (final attack in attacks.entries) {
    test(
      '${attack.key} is rejected before any existing record or image changes',
      () async {
        final archive = await backup([_note('incoming')]);
        await attack.value(archive.directory, _manifest(archive.directory));
        final existing = _note('live');
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final target = SqliteAnnotationStore(db)..save(existing);
        await targetImages.restoreExact(existing, _image(png));
        final before = _all(target).map((note) => note.toJson()).toList();
        await expectLater(
          NoteBackup(
            store: target,
            attachments: targetImages,
          ).restore(archive.directory),
          throwsA(isA<FormatException>()),
        );
        expect(_all(target).map((note) => note.toJson()).toList(), before);
        expect((await targetImages.read(existing))!.bytes, png);
        expect(await targetImages.read(_note('incoming')), isNull);
      },
    );
  }

  test(
    'SQLite batch failure rolls back every note and only newly installed images',
    () async {
      final reused = _note('reused-orphan');
      final fresh = _note('new-image');
      final archive = await backup([reused, fresh]);
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final target = SqliteAnnotationStore(db);
      final live = _note('live');
      target.save(live);
      await targetImages.restoreExact(live, _image(png));
      await targetImages.restoreExact(reused, _image(png));
      db.execute(
        '''CREATE TRIGGER reject_restore BEFORE INSERT ON annotations
      WHEN NEW.id = 'new-image' BEGIN SELECT RAISE(ABORT, 'test failure'); END''',
      );

      await expectLater(
        NoteBackup(
          store: target,
          attachments: targetImages,
        ).restore(archive.directory),
        throwsA(isA<SqliteException>()),
      );

      expect(_all(target).single.toJson(), live.toJson());
      expect((await targetImages.read(live))!.bytes, png);
      expect((await targetImages.read(reused))!.bytes, png);
      expect(await targetImages.read(fresh), isNull);
      expect(
        await Directory(targetImages.managedPath(fresh)).exists(),
        isFalse,
      );
      expect(target.query(AnnotationQuery(tags: ['构图'])).single.id, live.id);
    },
  );

  test(
    'valid checksum around malformed PNG still aborts and rolls back earlier images',
    () async {
      final valid = _note('a-valid');
      final malformed = _note('z-malformed');
      final archive = await backup([valid, malformed]);
      final manifest = _manifest(archive.directory);
      final bytes = Uint8List.fromList([1, 2, 3]);
      final digest = sha256.convert(bytes).toString();
      final assets = manifest['assets'] as Map;
      final asset = assets[malformed.id.value] as Map;
      asset['path'] = 'images/$digest.png';
      asset['sha256'] = digest;
      File(
        p.join(archive.directory, asset['path'] as String),
      ).writeAsBytesSync(bytes);
      _writeManifest(archive.directory, manifest);
      final target = MemoryAnnotationStore();

      await expectLater(
        NoteBackup(
          store: target,
          attachments: targetImages,
        ).restore(archive.directory),
        throwsA(isA<FormatException>()),
      );

      expect(_all(target), isEmpty);
      expect(await targetImages.read(valid), isNull);
      expect(await targetImages.read(malformed), isNull);
    },
  );

  for (final link in [false, true]) {
    test(
      'an image ${link ? 'replaced by a link' : 'changed'} after preflight rolls back earlier installations',
      () async {
        final notes = [_note('first-image'), _note('second-image')];
        final archive = await backup(notes);
        final assets = _manifest(archive.directory)['assets'] as Map;
        // Two different notes refer to one deduplicated PNG. Even the second
        // use of that file must be checked again before installing it.
        final paths = assets.values.map((asset) => asset['path'] as String);
        final image = File(p.join(archive.directory, paths.toSet().single));
        final installed = <AnnotationId>[];
        final target = MemoryAnnotationStore();
        final attachments = _AfterImageInstalled(targetImages.directory, (
          note,
        ) {
          installed.add(note.id);
          if (installed.length != 1) return;
          if (link) {
            final outside = image.renameSync(p.join(root.path, 'outside.png'));
            Link(image.path).createSync(outside.path);
          } else {
            image.writeAsBytesSync(_png(red: 210));
          }
        });

        await expectLater(
          NoteBackup(
            store: target,
            attachments: attachments,
          ).restore(archive.directory),
          throwsA(isA<FormatException>()),
        );

        expect(installed, hasLength(1));
        expect(_all(target), isEmpty);
        for (final note in notes) {
          expect(
            Directory(attachments.managedPath(note)).existsSync(),
            isFalse,
          );
        }
      },
    );
  }
}
