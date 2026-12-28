import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _first = '00000000-0000-4000-8000-000000000001';
const _local = '00000000-0000-4000-8000-000000000002';
const _peer = '00000000-0000-4000-8000-000000000003';
const _date = '2026-01-01T00:00:00Z';

String _cover(String value) => value;

Database _seed() {
  final db = sqlite3.openInMemory();
  addTearDown(db.dispose);
  migrateComicNotesDatabase(db);
  db.execute('''
    INSERT INTO series(id,title,created_at,updated_at) VALUES
      ('s','Series','$_date','$_date'),
      ('private','Private','$_date','$_date');
    INSERT INTO catalog_local_objects VALUES ('series','private');
    INSERT INTO publications(id,series_id,type,title,sort_order)
      VALUES ('p','s','volume','Volume',0),('p2','s','volume','Second',1);
    INSERT INTO documents(id,format,page_count,created_at,updated_at)
      VALUES ('d','cbz',3,'$_date','$_date'),('d2','cbz',4,'$_date','$_date');
    INSERT INTO publication_documents VALUES ('p','d',0),('p2','d2',0);
    INSERT INTO shelves(id,title,created_at) VALUES ('h','Shelf','$_date');
    INSERT INTO shelf_series VALUES ('h','s',0);
    INSERT INTO series_remarks VALUES ('s','Review');
    INSERT INTO publication_remarks VALUES ('p','Memo');
  ''');
  return db;
}

List<Object?> _journal(Database db, String table) => db
    .select('SELECT materialized,revisions FROM $table')
    .single
    .values
    .toList();

void main() {
  test('review reads the live value without recording a new edit', () {
    final db = _seed(), store = SqliteLibraryOrganization(db);
    store.capture(_first, encodeCover: _cover);
    store.merge(
      [
        OrganizationSnapshot.fromJson([
          [
            ['series', 's', 'title'],
            [
              [
                {_peer: 1},
                'Another title',
                false,
              ],
            ],
          ],
        ]),
      ],
      encodeCover: _cover,
      decodeCover: _cover,
    );
    final field = store.conflicts.single;
    OrganizationConflictContext? review(Set<String> hidden) =>
        store.reviewSubject([field], hiddenSeries: hidden, encodeCover: _cover);

    db.execute("UPDATE series SET title=? WHERE id='s'", [field.values.last]);
    final changes = db.select('SELECT total_changes()').single[0];
    final live = review({})!;
    expect(live.inUse(field, 0), false);
    expect(live.inUse(field, 1), true);
    expect(live.series['s'], field.values.last);
    expect(review({'s'}), isNull);
    expect(db.select('SELECT total_changes()').single[0], changes);

    db.execute("UPDATE series SET title='Unsynced edit' WHERE id='s'");
    final local = review({})!;
    expect(local.current[field], 'Unsynced edit');
    expect(local.inUse(field, 0), false);
    expect(local.inUse(field, 1), false);
    expect(store.conflicts.single.values, field.values);
  });

  for (final remarks in [false, true]) {
    test(
      'staging skips journal writeback and preserves the canonical row, remarks=$remarks',
      () {
        final db = _seed(), peer = _seed(), reference = _seed();
        final table = remarks
            ? 'library_remarks_sync'
            : 'library_organization_sync';
        final open = remarks
            ? SqliteLibraryOrganization.remarks
            : SqliteLibraryOrganization.new;
        final snapshot = open(peer).capture(_peer, encodeCover: _cover);
        final store = open(db), journals = StagedOrganizationJournals();
        db.execute('BEGIN');
        store.mergeAndCapture(
          [OrganizationSnapshot.fromJson(snapshot.toJson(), remarks: remarks)],
          device: _local,
          prepared: store.prepareMerge(_local, encodeCover: _cover),
          encodeCover: _cover,
          decodeCover: _cover,
          journals: journals,
        );
        db.execute('COMMIT');
        expect(db.select('SELECT * FROM $table'), isEmpty);
        final row = journals.rowsFor(db)[table]!;
        // Both replicas had existing rows before either created a clock.
        // Compare to a normal merge, including both concurrent writers.
        final ordinary = open(reference);
        ordinary.capture(_local, encodeCover: _cover);
        ordinary.merge(
          [OrganizationSnapshot.fromJson(snapshot.toJson(), remarks: remarks)],
          encodeCover: _cover,
          decodeCover: _cover,
        );
        ordinary.capture(_local, encodeCover: _cover);
        expect([row.materialized, row.revisions], _journal(reference, table));
        expect(() => journals.rowsFor(peer), throwsStateError);
      },
    );

    test(
      'existing journal keeps both writers with one publication, remarks=$remarks',
      () {
        final table = remarks
            ? 'library_remarks_sync'
            : 'library_organization_sync';
        final open = remarks
            ? SqliteLibraryOrganization.remarks
            : SqliteLibraryOrganization.new;
        final sender = _seed(), reference = _seed(), db = _seed();
        final source = open(sender),
            sequential = open(reference),
            store = open(db);
        for (final s in [source, sequential, store]) {
          s.capture(_first, encodeCover: _cover);
        }
        sender.execute('''
        UPDATE series SET title='Remote' WHERE id='s';
        UPDATE publications SET title='Remote volume' WHERE id='p';
        DELETE FROM shelves;
        UPDATE series_remarks SET body='Remote review';
        DELETE FROM publication_remarks;
        UPDATE publication_documents SET sort_order=2;
      ''');
        final peer = OrganizationSnapshot.fromJson(
          source.capture(_peer, encodeCover: _cover).toJson(),
          remarks: remarks,
        );
        for (final d in [db, reference]) {
          d.execute('''
          UPDATE series SET title='Local',author='Local author' WHERE id='s';
          UPDATE series_remarks SET body='Local review';
          INSERT INTO publication_remarks VALUES ('p2','Second memo');
        ''');
        }
        const imported =
            '''
        UPDATE publications SET title='Temporary' WHERE id='p';
        INSERT INTO documents(id,format,page_count,created_at,updated_at)
          VALUES ('unseen','cbz',3,'$_date','$_date');
      ''';
        sequential.capture(_local, encodeCover: _cover);
        reference.execute(imported);
        sequential.merge(
          [peer],
          encodeCover: _cover,
          decodeCover: _cover,
          retiredDocuments: const {'d2'},
        );
        final expected = sequential.capture(_local, encodeCover: _cover);
        var writes = 0;
        final watcher = db.updatesSync.listen((event) {
          if (event.tableName == table) writes++;
        });
        addTearDown(watcher.cancel);
        db.execute('BEGIN');
        final pending = store.prepareMerge(_local, encodeCover: _cover);
        expect(writes, 0);
        db.execute(imported);
        final actual = store.mergeAndCapture(
          [peer],
          device: _local,
          prepared: pending,
          encodeCover: _cover,
          decodeCover: _cover,
          retiredDocuments: const {'d2'},
        );
        db.execute('COMMIT');
        expect(writes, 1);
        expect(actual.toJson(), expected.toJson());
        expect(actual.encodeJson(), jsonEncode(expected.toJson()));
        final restricted = actual.filtered(
          allow: (path) =>
              path.first != (remarks ? 'series_remarks' : 'series'),
          allowRelatedUrl: (_) => true,
        );
        expect(restricted.encodeJson(), jsonEncode(restricted.toJson()));
        expect(restricted.encodeJson(), isNot(actual.encodeJson()));
        expect(jsonEncode(actual.toJson()), isNot(contains('Private')));
        expect(_journal(db, table), _journal(reference, table));
        expect(store.conflicts.single.field, remarks ? 'body' : 'title');
        expect(
          store.capture(_local, encodeCover: _cover).toJson(),
          actual.toJson(),
        );
        expect(writes, 1);
        for (final t in [
          'series',
          'publications',
          'documents',
          'shelves',
          'shelf_series',
          'series_remarks',
          'publication_remarks',
          'publication_documents',
        ]) {
          expect(
            db.select('SELECT * FROM $t').rows,
            reference.select('SELECT * FROM $t').rows,
            reason: t,
          );
        }
      },
    );
  }

  test('large link batch preserves ordering, missing and retired books', () {
    final db = _seed(), store = SqliteLibraryOrganization(db);
    db.execute('''
      WITH RECURSIVE volumes(n) AS (
        VALUES(1) UNION ALL SELECT n+1 FROM volumes WHERE n<300
      )
      INSERT INTO documents(id,format,page_count,created_at,updated_at)
        SELECT 'doc'||n, 'cbz', 9, '$_date', '$_date' FROM volumes;
      INSERT INTO publication_documents
        SELECT 'p2', id, 3 FROM documents WHERE id LIKE 'doc%';
      INSERT INTO publication_documents
        SELECT 'p', id, 1 FROM documents WHERE id LIKE 'doc%';
    ''');
    store.capture(_first, encodeCover: _cover);
    final peer = OrganizationSnapshot.fromJson([
      for (final id in ['doc1', 'doc2', 'doc3', 'doc4'])
        [
          ['document_publications', id, 'links'],
          [
            [
              {_first: 2},
              switch (id) {
                'doc1' => [],
                'doc2' => [
                  ['missing', 2],
                ],
                _ => [
                  ['p2', 7],
                ],
              },
              false,
            ],
          ],
        ],
    ]);
    var writes = 0;
    final updates = db.updatesSync.listen((event) {
      if (event.tableName == 'publication_documents') writes++;
    });
    addTearDown(updates.cancel);
    db.execute('BEGIN');
    store.mergeAndCapture(
      [peer],
      device: _local,
      prepared: store.prepareMerge(_local, encodeCover: _cover),
      encodeCover: _cover,
      decodeCover: _cover,
      retiredDocuments: const {'doc3'},
    );
    db.execute('COMMIT');
    expect(writes, 5);
    List<List<Object?>> links(String id) => db.select(
      'SELECT publication_id,sort_order FROM publication_documents WHERE document_id=? ORDER BY publication_id',
      [id],
    ).rows;
    expect(links('doc1'), isEmpty);
    expect(links('doc4'), [
      ['p2', 7],
    ]);
    for (final id in ['doc2', 'doc3', 'doc5']) {
      expect(links(id), [
        ['p', 1],
        ['p2', 3],
      ]);
    }
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'equal clocks with distinct values survive, older clocks do not overwrite',
    () {
      final db = _seed(), store = SqliteLibraryOrganization(db);
      store.capture(_first, encodeCover: _cover);
      OrganizationSnapshot merge(int counter, String title) {
        final peer = OrganizationSnapshot.fromJson([
          [
            ['series', 's', 'title'],
            [
              [
                {_first: counter},
                title,
                false,
              ],
            ],
          ],
        ]);
        db.execute('BEGIN');
        final result = store.mergeAndCapture(
          [peer],
          device: _local,
          prepared: store.prepareMerge(_local, encodeCover: _cover),
          encodeCover: _cover,
          decodeCover: _cover,
        );
        db.execute('COMMIT');
        return result;
      }

      merge(1, 'Other');
      expect(
        store.conflicts.single.values,
        unorderedEquals(['Series', 'Other']),
      );
      final after = merge(2, 'Latest');
      expect(store.conflicts, isEmpty);
      final changes = db.select('SELECT total_changes()').single[0];
      expect(merge(1, 'Outdated').toJson(), after.toJson());
      expect(db.select('SELECT total_changes()').single[0], changes);
      expect(
        db.select("SELECT title FROM series WHERE id='s'").single[0],
        'Latest',
      );
    },
  );

  test(
    'preparation rejects stale, cross-journal and out-of-transaction use',
    () {
      final db = _seed(), store = SqliteLibraryOrganization(db);
      store.capture(_first, encodeCover: _cover);
      PreparedOrganizationMerge prepare() =>
          store.prepareMerge(_local, encodeCover: _cover);
      expect(prepare, throwsStateError);
      db.execute('BEGIN');
      final pending = prepare();
      void publish(SqliteLibraryOrganization target, String actor) =>
          target.mergeAndCapture(
            [OrganizationSnapshot.fromJson([])],
            device: actor,
            prepared: pending,
            encodeCover: _cover,
            decodeCover: _cover,
          );
      expect(
        () => publish(SqliteLibraryOrganization.remarks(db), _local),
        throwsStateError,
      );
      expect(() => publish(store, _peer), throwsStateError);
      db.execute(
        "UPDATE library_organization_sync SET materialized=materialized || ' '",
      );
      expect(() => publish(store, _local), throwsStateError);
      db.execute('ROLLBACK');
      expect(() => publish(store, _local), throwsStateError);
    },
  );

  test('failed final write leaves local edits intact and retryable', () {
    final db = _seed(), store = SqliteLibraryOrganization(db);
    store.capture(_first, encodeCover: _cover);
    final old = _journal(db, 'library_organization_sync');
    db.execute('''
      UPDATE series SET title='Local' WHERE id='s';
      CREATE TEMP TRIGGER reject BEFORE UPDATE ON library_organization_sync
        BEGIN SELECT RAISE(ABORT,'no commit'); END;
      BEGIN;
    ''');
    final pending = store.prepareMerge(_local, encodeCover: _cover);
    void apply() => store.mergeAndCapture(
      [
        OrganizationSnapshot.fromJson([
          [
            ['publications', 'p', 'title'],
            [
              [
                {_first: 2},
                'Changed',
                false,
              ],
            ],
          ],
        ]),
      ],
      device: _local,
      prepared: pending,
      encodeCover: _cover,
      decodeCover: _cover,
    );
    expect(apply, throwsA(isA<SqliteException>()));
    expect(_journal(db, 'library_organization_sync'), old);
    expect(
      db.select("SELECT title FROM publications WHERE id='p'").single[0],
      'Volume',
    );
    db.execute('DROP TRIGGER reject');
    apply();
    db.execute('COMMIT');
    expect(
      db.select("SELECT title FROM publications WHERE id='p'").single[0],
      'Changed',
    );
    expect(
      db.select("SELECT title FROM series WHERE id='s'").single[0],
      'Local',
    );
  });
}
