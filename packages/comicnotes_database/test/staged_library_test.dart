import 'dart:io';
import 'dart:isolate';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final _date = DateTime.utc(2026, 1, 2);
const _writer = '00000000-0000-4000-8000-000000000001';
const _cover = 'file:///managed/cover.png';
String _hash(int i) => i.toRadixString(16).padLeft(64, '0');

void _populate(
  Database db,
  SqliteLibraryCatalog catalog, {
  int count = 2,
  bool progress = true,
}) {
  final entries = List.generate(count, (i) {
    final series = SeriesId('s$i');
    return LibraryEntry(
      series: Series(
        id: series,
        title: '系列 $i',
        createdAt: _date,
        updatedAt: _date,
      ),
      publication: Publication(
        id: PublicationId('p$i'),
        seriesId: series,
        title: 'Vol $i',
      ),
      document: Document(
        id: DocumentId('d$i'),
        format: DocumentFormat.cbz,
        pageCount: 20,
        fingerprint: _hash(i),
        createdAt: _date,
        updatedAt: _date,
      ),
      edition: 'Paperback',
      editionIsManual: true,
    );
  });
  catalog.mergeLibraryEntries(entries);
  db.execute('''
    UPDATE series SET cover_uri='$_cover' WHERE id='s0';
    UPDATE publications SET cover_uri='$_cover' WHERE id='p1';
    INSERT INTO library_synced_aliases VALUES ('peer','d1');
    INSERT INTO shelves VALUES ('shelf','Books',2,'2026-01-02T00:00:00Z');
    INSERT INTO shelf_series VALUES ('shelf','s1',3);
    INSERT INTO shelf_documents VALUES ('shelf','d0');
    INSERT INTO shelf_exclusions VALUES ('shelf','d1');
    INSERT INTO series_aliases VALUES ('s0','Alias');
    INSERT INTO want_to_read_series VALUES ('s1');
    INSERT INTO series_related_links VALUES ('s1','link','https://example.test/','Source',3);
    INSERT INTO series_remarks VALUES ('s0','Series remark');
    INSERT INTO publication_remarks VALUES ('p1','Volume remark');
  ''');
  catalog.mergeRemoteRelocations([
    for (var i = 0; i < count; i++)
      LibraryRemoteRelocation(
        id: 'move$i',
        documentId: DocumentId('d$i'),
        accountId: 'cloud',
        previousFileId: '${i * 2 + 1}',
        fileId: '${i * 2 + 2}',
        format: DocumentFormat.cbz,
        fingerprint: _hash(i),
        pageCount: 20,
        updatedAt: _date,
        size: 100,
        revision: 'v1',
      ),
  ]);
  if (progress) {
    for (final entry in entries) {
      catalog.updateProgress(
        DocumentProgress(
          documentId: entry.document.id,
          pageIndex: 2,
          updatedAt: _date,
        ),
      );
    }
  }
  String? encode(String path) =>
      path == _cover ? 'manjian-cover:${_hash(5)}' : null;
  catalog.organization.capture(_writer, encodeCover: encode);
  catalog.remarkOrganization.capture(_writer, encodeCover: encode);
}

StagedLibrary _stage({int count = 2, bool progress = true}) {
  final db = sqlite3.openInMemory();
  final catalog = SqliteLibraryCatalog(db);
  try {
    _populate(db, catalog, count: count, progress: progress);
    db.execute('''
      UPDATE documents SET original_filename='private.cbz', preparation_error='local error';
      UPDATE publications SET full_title='private title',custom_display_title=1;
      INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
        VALUES ('r0','d0','source','file:///private.cbz','local','available','2026');
      INSERT INTO personal_data_state VALUES (1,'worker');
      INSERT INTO metadata_cache VALUES ('worker','{}','2026');
      INSERT INTO source_accounts
        (id,provider,account_id,auth_profile_id,display_name,credential_ref,lifecycle,enabled,generation,created_at,updated_at)
        VALUES ('a','baidu','cloud','p','A','local','active',1,0,'2026','2026');
    ''');
    return StagedLibrary.capture(catalog);
  } finally {
    catalog.close();
  }
}

void main() {
  group('background file commit', () {
    late Directory root;
    late Database db;
    late SqliteLibraryCatalog target;
    late List<String> notifications;
    late StagedLibrary plan;
    setUp(() {
      root = Directory.systemTemp.createTempSync('manjian-stage-');
      db = sqlite3.open('${root.path}/db.sqlite');
      target = SqliteLibraryCatalog(db);
      db.execute("INSERT INTO personal_data_state VALUES (1,'$_writer')");
      notifications = [];
      target.onLocalLibraryChanged = () => notifications.add('library');
      target.onLocalProgressChanged = () => notifications.add('progress');
      plan = _stage(count: 193);
    });
    tearDown(() {
      target.close();
      root.deleteSync(recursive: true);
    });

    for (final mode in ['DELETE', 'WAL']) {
      test(
        '$mode rechecks temporary schema and read-only mode while writing',
        () async {
          db.execute('PRAGMA journal_mode=$mode');
          final original = target.librarySyncRevision!;
          for (final sql in [
            'CREATE TEMP TABLE local_state(id INTEGER)',
            'PRAGMA query_only=ON',
          ]) {
            var checks = 0;
            final applied = await plan.applyToFile(
              target,
              writer: _writer,
              guard: () {
                if (++checks == 2) db.execute(sql);
              },
            );
            expect(applied, isFalse);
            expect(target.librarySyncRevision, original);
            expect(db.select('SELECT * FROM documents'), isEmpty);
            expect(notifications, isEmpty);
          }
          db.execute('PRAGMA query_only=OFF; DROP TABLE temp.local_state');
          expect(
            await plan.applyToFile(target, writer: _writer, guard: () {}),
            isTrue,
          );
          expect(notifications, ['library', 'progress']);
        },
      );

      test(
        '$mode keeps UI reads live, then exposes every batch and refreshes observers',
        () async {
          db.execute('PRAGMA journal_mode=$mode');
          final observer = target.observeBrowseChanges(
            () => notifications.add('browse'),
          );
          try {
            final version = target.librarySyncRevision!;
            var checks = 0;
            final pending = plan.applyToFile(
              target,
              writer: _writer,
              guard: () {
                checks++;
                expect(notifications, isEmpty);
                expect(db.autocommit, isTrue);
                expect(db.select('SELECT * FROM series'), isEmpty);
                expect(db.select('SELECT * FROM reading_progress'), isEmpty);
              },
            );
            expect(await pending, isTrue);
            expect(checks, greaterThanOrEqualTo(2));
            expect(target.librarySyncRevision!.external, version.external + 1);
            expect(observer.entriesRevision, greaterThan(0));
            await Future<void>.delayed(Duration.zero);
            expect(notifications, ['library', 'progress', 'browse']);
            expect(db.select('SELECT * FROM documents'), hasLength(193));
            expect(db.select('SELECT * FROM reading_progress'), hasLength(193));
            expect(
              db.select('SELECT * FROM library_remote_relocations'),
              hasLength(193),
            );
            expect(db.select('PRAGMA foreign_key_check'), isEmpty);
            expect(
              db.select('PRAGMA journal_mode').single[0],
              mode.toLowerCase(),
            );
            expect(
              await plan.applyToFile(target, writer: _writer, guard: () {}),
              isFalse,
            );
          } finally {
            observer.dispose();
          }
        },
      );
    }

    test(
      'the final check validates actual trigger definitions even with matching versions',
      () async {
        final version = target.librarySyncRevision!;
        final schema = db.select('PRAGMA temp.schema_version').single[0] as int;
        var checks = 0;
        final applied = await plan.applyToFile(
          target,
          writer: _writer,
          guard: () {
            if (++checks != 2) return;
            db.execute('''
            DROP TRIGGER temp.manjian_sync_reading_progress_INSERT;
            CREATE TEMP TRIGGER manjian_sync_reading_progress_INSERT AFTER INSERT ON main.reading_progress
            BEGIN UPDATE series SET title='unexpected'; END;
            PRAGMA temp.schema_version=$schema;
          ''');
          },
        );
        expect(target.librarySyncRevision, version);
        expect(applied, isFalse);
        expect(notifications, isEmpty);
        expect(db.select('SELECT id FROM series'), isEmpty);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      },
    );

    test(
      'guard rejection while the worker has uncommitted rows rolls back and permits retry',
      () async {
        var checks = 0;
        await expectLater(
          plan.applyToFile(
            target,
            writer: _writer,
            guard: () {
              if (++checks == 2) throw StateError('session closed');
            },
          ),
          throwsStateError,
        );
        expect(checks, 2);
        expect(StagedLibrary.canApply(target), isTrue);
        expect(notifications, isEmpty);
        expect(
          await plan.applyToFile(target, writer: _writer, guard: () {}),
          isTrue,
        );
        expect(notifications, ['library', 'progress']);
      },
    );

    test(
      'contending writes and wrong writer cannot install a staged library',
      () async {
        expect(
          await plan.applyToFile(target, writer: 'other', guard: () {}),
          isFalse,
        );
        final other = sqlite3.open(target.librarySyncFile!);
        try {
          other.execute('BEGIN IMMEDIATE');
          expect(
            await plan.applyToFile(target, writer: _writer, guard: () {}),
            isFalse,
          );
          other.execute(
            "INSERT INTO shelves VALUES ('mine','mine',0,'2026'); COMMIT",
          );
        } finally {
          other.dispose();
        }
        expect(
          await plan.applyToFile(target, writer: _writer, guard: () {}),
          isFalse,
        );
        expect(db.select('SELECT id FROM shelves').single[0], 'mine');
        expect(db.select('SELECT * FROM series'), isEmpty);
        expect(notifications, isEmpty);
      },
    );

    test(
      'a stalled owner releases the writer lock and can confirm one fresh attempt',
      () async {
        var checks = 0;
        final other = sqlite3.open(target.librarySyncFile!);
        try {
          other.execute('PRAGMA busy_timeout=1500');
          expect(
            await plan.applyToFile(
              target,
              writer: _writer,
              guard: () {
                if (++checks != 2) return;
                // Wait for the worker deadline without changing any rows.
                other.execute('BEGIN IMMEDIATE; ROLLBACK');
              },
            ),
            isTrue,
          );
        } finally {
          other.dispose();
        }
        expect(checks, greaterThanOrEqualTo(4));
        expect(notifications, ['library', 'progress']);
        expect(db.select('SELECT count(*) FROM documents').single[0], 193);
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      },
    );

    test('an interactive write wins if it is waiting on a batch', () async {
      db.execute('PRAGMA busy_timeout=1500');
      var checks = 0;
      final ready = await plan.applyToFile(
        target,
        writer: _writer,
        guard: () {
          if (++checks == 2)
            db.execute("INSERT INTO shelves VALUES ('mine','mine',0,'2026')");
        },
      );
      expect(ready, isFalse);
      expect(db.select('SELECT id FROM shelves').single[0], 'mine');
      expect(db.select('SELECT * FROM documents'), isEmpty);
      expect(notifications, isEmpty);
    });

    test(
      'late SQLite failure rolls back the worker before returning',
      () async {
        db.execute(
          "CREATE UNIQUE INDEX one_page ON reading_progress(page_index)",
        );
        await expectLater(
          plan.applyToFile(target, writer: _writer, guard: () {}),
          throwsA(isA<SqliteException>()),
        );
        expect(StagedLibrary.canApply(target), isTrue);
        expect(notifications, isEmpty);
        db.execute('DROP INDEX one_page');
        expect(
          await plan.applyToFile(target, writer: _writer, guard: () {}),
          isTrue,
        );
      },
    );
  });

  group('in-memory commit', () {
    late Database db;
    late SqliteLibraryCatalog catalog;
    late List<String> events;
    setUp(() {
      db = sqlite3.openInMemory();
      catalog = SqliteLibraryCatalog(db);
      events = [];
      catalog.onLocalLibraryChanged = () =>
          events.add('library:${db.autocommit}');
      catalog.onLocalProgressChanged = () =>
          events.add('progress:${db.autocommit}');
    });
    tearDown(() => catalog.close());

    test(
      'worker rows preserve account data and local observers across batches',
      () async {
        final reference = sqlite3.openInMemory();
        final expected = SqliteLibraryCatalog(reference);
        addTearDown(expected.close);
        _populate(reference, expected, count: 193);
        final plan = await Isolate.run(() => _stage(count: 193));
        db.execute('''
      INSERT INTO personal_data_state VALUES (1,'local');
      INSERT INTO metadata_cache VALUES ('local','{}','2026');
    ''');
        final before = catalog.librarySyncRevision!;
        final observer = catalog.observeBrowseChanges(
          () => events.add('browse'),
        );
        addTearDown(observer.dispose);
        expect(StagedLibrary.canApply(catalog), isTrue);
        int? inserted;
        expect(
          plan.apply(
            catalog,
            onInserted: (count) {
              expect(db.autocommit, isFalse);
              expect(events, isEmpty);
              inserted = count;
            },
          ),
          isTrue,
        );
        final after = catalog.librarySyncRevision!;
        expect(inserted, after.local);
        expect(after.changesSince(before), isNull);
        expect(after.history - before.history, 193);
        expect(observer.entriesRevision, greaterThan(0));
        await Future<void>.delayed(Duration.zero);
        expect(events, ['library:true', 'progress:true', 'browse']);
        for (final table in [
          'series',
          'publications',
          'documents',
          'publication_documents',
          'library_synced_documents',
          'library_synced_aliases',
          'library_remote_replicas',
          'library_remote_relocations',
          'document_editions',
          'shelves',
          'shelf_series',
          'shelf_documents',
          'shelf_exclusions',
          'series_aliases',
          'series_related_links',
          'want_to_read_series',
          'series_remarks',
          'publication_remarks',
          'library_organization_sync',
          'library_remarks_sync',
          'reading_progress',
        ]) {
          final sql = 'SELECT * FROM $table ORDER BY rowid';
          expect(
            db.select(sql).rows,
            reference.select(sql).rows,
            reason: table,
          );
        }
        expect(db.select('SELECT * FROM source_accounts'), isEmpty);
        expect(db.select('SELECT * FROM document_replicas'), isEmpty);
        expect(
          db.select('SELECT writer_id FROM personal_data_state').single[0],
          'local',
        );
        expect(
          db.select('SELECT cache_key FROM metadata_cache').single[0],
          'local',
        );
        expect(db.select('PRAGMA foreign_key_check'), isEmpty);
        expect(catalog.exportRemoteRelocations(), hasLength(193));
        expect(catalog.exportRemoteReferences(), hasLength(193));
        expect(plan.apply(catalog), isFalse);
        expect(events, hasLength(3));
      },
    );

    test('late abort rolls back every group and retry succeeds once', () {
      final plan = _stage(progress: false);
      expect(
        () => plan.apply(catalog, onInserted: (_) => throw StateError('stop')),
        throwsStateError,
      );
      expect(events, isEmpty);
      expect(db.autocommit, isTrue);
      expect(StagedLibrary.canApply(catalog), isTrue);
      expect(db.select('SELECT * FROM series_browse_revisions'), isEmpty);
      expect(plan.apply(catalog), isTrue);
      expect(events, ['library:true']);
    });

    test(
      'a write from a post-commit listener is distinguishable from insertion',
      () {
        final plan = _stage();
        catalog.onLocalLibraryChanged = () =>
            db.execute("UPDATE series SET title='edited' WHERE id='s0'");
        int? inserted;
        expect(plan.apply(catalog, onInserted: (n) => inserted = n), isTrue);
        expect(
          db.select('SELECT total_changes()').single[0],
          greaterThan(inserted!),
        );
        expect(
          db.select("SELECT title FROM series WHERE id='s0'").single[0],
          'edited',
        );
      },
    );

    test('a database constraint failure rolls back previous batches', () {
      final plan = _stage();
      db.execute(
        "CREATE UNIQUE INDEX only_one_progress ON reading_progress(page_index)",
      );
      expect(() => plan.apply(catalog), throwsA(isA<SqliteException>()));
      expect(StagedLibrary.canApply(catalog), isTrue);
      expect(events, isEmpty);
      expect(db.autocommit, isTrue);
    });

    test(
      'the target cannot contain old replica bindings or replaced counters',
      () {
        final plan = _stage();
        db.execute('''
      PRAGMA foreign_keys=OFF;
      INSERT INTO document_replicas(id,document_id,source_id,location,kind,availability,updated_at)
        VALUES ('r0','d0','source','file:///private.cbz','local','available','2026');
      PRAGMA foreign_keys=ON;
    ''');
        expect(StagedLibrary.canApply(catalog), isFalse);
        expect(plan.apply(catalog), isFalse);
        db.execute('DELETE FROM document_replicas');
        expect(catalog.librarySyncRevision, isNotNull);
        db.execute('''
      DROP TRIGGER temp.manjian_sync_reading_progress_INSERT;
      CREATE TEMP TRIGGER manjian_sync_reading_progress_INSERT AFTER INSERT ON main.reading_progress
      BEGIN UPDATE series SET title='bad'; END;
    ''');
        expect(plan.apply(catalog), isFalse);
        expect(events, isEmpty);
      },
    );

    test('a formerly empty target is rechecked inside the import', () {
      final plan = _stage();
      expect(StagedLibrary.canApply(catalog), isTrue);
      db.execute("INSERT INTO shelves VALUES ('mine','Local',0,'2026')");
      expect(plan.apply(catalog), isFalse);
      expect(db.select('SELECT id FROM shelves').single[0], 'mine');
      expect(db.select('SELECT * FROM series'), isEmpty);
      expect(events, isEmpty);
    });

    test(
      'active transactions, residual records and unfamiliar triggers opt out',
      () {
        final plan = _stage();
        db.execute('BEGIN');
        expect(StagedLibrary.canApply(catalog), isFalse);
        expect(plan.apply(catalog), isFalse);
        db.execute('ROLLBACK');
        for (final sql in [
          "INSERT INTO catalog_local_objects VALUES ('series','private')",
          "INSERT INTO library_deleted_documents VALUES ('deleted')",
          "INSERT INTO library_organization_sync VALUES (1,'[]','[]')",
          "INSERT INTO library_remarks_sync VALUES (1,'[]','[]')",
          "CREATE TEMP TRIGGER rewrite AFTER INSERT ON series BEGIN UPDATE series SET title='wrong'; END",
          "CREATE TRIGGER rewrite AFTER INSERT ON series BEGIN UPDATE series SET title='wrong'; END",
        ]) {
          final local = sqlite3.openInMemory();
          final other = SqliteLibraryCatalog(local);
          try {
            local.execute(sql);
            expect(StagedLibrary.canApply(other), isFalse, reason: sql);
            expect(plan.apply(other), isFalse, reason: sql);
            expect(local.select('SELECT * FROM series'), isEmpty);
          } finally {
            other.close();
          }
        }
      },
    );
  });
}
