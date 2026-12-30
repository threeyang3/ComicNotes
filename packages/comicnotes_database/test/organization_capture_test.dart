import 'dart:convert';
import 'dart:isolate';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _actor = '00000000-0000-4000-8000-000000000001';
const _receiver = '00000000-0000-4000-8000-000000000002';
const _other = '00000000-0000-4000-8000-000000000003';
const _date = '2026-01-01T00:00:00Z';
const _cover = 'file:///test/cover.png';
const _missing = 'file:///test/missing.png';

String? _encodeCover(String path) =>
    path == _cover ? 'manjian-cover:${'a' * 64}' : null;

Object _project(OrganizationSnapshot snapshot) =>
    (Isolate.current.controlPort, jsonEncode(snapshot.toJson()));

Database _seed() {
  final db = sqlite3.openInMemory();
  addTearDown(db.dispose);
  migrateComicNotesDatabase(db);
  db.execute('''
    INSERT INTO series (id,title,cover_uri,created_at,updated_at) VALUES
      ('series','Cloud 雲','$_cover','$_date','$_date'),
      ('catalog','Local only',NULL,'$_date','$_date');
    INSERT INTO series_field_locks VALUES ('series','title');
    INSERT INTO catalog_local_objects VALUES ('series','catalog');
    INSERT INTO publications(id,series_id,type,title,sort_order,cover_uri)
      VALUES ('vol','series','volume','First',0,'$_missing');
    INSERT INTO documents(id,format,page_count,created_at,updated_at)
      VALUES ('doc','cbz',4,'$_date','$_date');
    INSERT INTO publication_documents(publication_id,document_id,sort_order)
      VALUES ('vol','doc',2);
    INSERT INTO document_editions(document_id,label,manual)
      VALUES ('doc','Paperback',1);
    INSERT INTO series_remarks VALUES ('series','Margin note');
    INSERT INTO publication_remarks VALUES ('vol','A chapter');
    INSERT INTO shelves(id,title,created_at) VALUES ('s','Shelf','$_date');
  ''');
  return db;
}

List<Object?>? _journal(Database db, String name) => db
    .select('SELECT materialized,revisions FROM $name')
    .firstOrNull
    ?.values
    .toList();

(Database, SqliteLibraryOrganization) _bootstrap({bool remarks = false}) {
  final db = sqlite3.openInMemory();
  addTearDown(db.dispose);
  migrateComicNotesDatabase(db);
  final store = remarks
      ? SqliteLibraryOrganization.remarks(db)
      : SqliteLibraryOrganization(db);
  store.capture(_receiver, encodeCover: _encodeCover);
  db.execute('''
    INSERT INTO series(id,title,created_at,updated_at)
      VALUES ('series','Imported','$_date','$_date');
    INSERT INTO publications(id,series_id,type,title,sort_order)
      VALUES ('vol','series','volume','First',0);
    INSERT INTO documents(id,format,title,page_count,created_at,updated_at)
      VALUES ('doc','cbz','First',4,'$_date','$_date');
    INSERT INTO publication_documents(publication_id,document_id)
      VALUES ('vol','doc');
  ''');
  return (db, store);
}

void main() {
  test(
    'Japanese cover paths stay out of new, legacy and concurrent metadata heads',
    () async {
      final db = _seed();
      final sender = SqliteLibraryOrganization(db);
      final data = {
        'provider': 'ja_wikipedia',
        'id': 123,
        'localImage': '/Users/private/metadata-covers/test.img',
        'thumbnail': 'file:///Users/private/thumbnail.jpg',
        'image': 'https://ndlsearch.ndl.go.jp/thumbnail/9784088829999.jpg',
        'coverLocal': _cover,
        'applied': {'cover_uri': _cover},
      };
      db.execute('INSERT INTO series_metadata VALUES (?,?,?)', [
        'series',
        jsonEncode(data),
        _date,
      ]);
      final snapshot = sender.capture(_actor, encodeCover: _encodeCover);
      void verify(OrganizationSnapshot value) {
        for (final wire in [value.encodeJson(), jsonEncode(value.toJson())]) {
          expect(wire, isNot(contains('localImage')));
          expect(wire, isNot(contains('/Users/private')));
          expect(wire, isNot(contains('file:')));
          expect(wire, contains('https://ndlsearch.ndl.go.jp'));
          expect(wire, contains('manjian-cover:'));
        }
      }

      verify(snapshot);
      final wire = snapshot.toJson() as List;
      final item = wire.singleWhere(
        (e) => e[0][0] == 'series_metadata' && e[0][2] == 'data',
      );
      final legacy = jsonEncode({
        ...jsonDecode(item[1][0][1] as String) as Map,
        'localImage': '/Users/private/old.img',
      });
      item[1][0][1] = legacy;
      item[1].add([
        {_other: 1},
        legacy,
        false,
      ]);
      verify(OrganizationSnapshot.fromJson(wire));
      db.execute('UPDATE library_organization_sync SET revisions=?', [
        jsonEncode(wire),
      ]);
      final prepared = await sender.prepareCapture(
        _actor,
        encodeCover: _encodeCover,
      );
      verify(prepared.snapshot);
      sender.commitCapture(prepared);
      verify(sender.capture(_actor, encodeCover: _encodeCover));
    },
  );
  for (final remarks in [false, true]) {
    test(
      'first merge publishes the sequential journal in one write, remarks=$remarks',
      () {
        final source = _seed();
        final sender = remarks
            ? SqliteLibraryOrganization.remarks(source)
            : SqliteLibraryOrganization(source);
        sender.capture(_actor, encodeCover: _encodeCover);
        source.execute('DELETE FROM shelves');
        final rows =
            sender.capture(_actor, encodeCover: _encodeCover).toJson() as List;
        if (!remarks) {
          final title = rows.singleWhere(
            (r) => r[0][0] == 'series' && r[0][2] == 'title',
          );
          title[1].add([
            {_other: 1},
            'Concurrent title',
            true,
          ]);
        }
        final peer =
            OrganizationSnapshot.fromJson(
              rows.reversed.toList(),
              remarks: remarks,
            ).filtered(
              allow: (path) =>
                  path.first != 'document_publications' &&
                  path.first != 'series_field_locks',
              allowRelatedUrl: (_) => true,
            );
        final (expected, reference) = _bootstrap(remarks: remarks);
        final (db, receiver) = _bootstrap(remarks: remarks);
        final table = remarks
            ? 'library_remarks_sync'
            : 'library_organization_sync';
        expect(
          reference.merge(
            [peer],
            encodeCover: _encodeCover,
            decodeCover: (_) => _cover,
          ),
          greaterThan(0),
        );
        final sequential = reference.capture(
          _receiver,
          encodeCover: _encodeCover,
        );
        var writes = 0;
        final updates = db.updatesSync.listen((event) {
          if (event.tableName == table) writes++;
        });
        addTearDown(updates.cancel);
        final actual = receiver.mergeAndCapture(
          [peer],
          device: _receiver,
          encodeCover: _encodeCover,
          decodeCover: (_) => _cover,
        );
        expect(writes, 1);
        expect(_journal(db, table), _journal(expected, table));
        expect(actual.toJson(), sequential.toJson());
        expect(
          receiver.capture(_receiver, encodeCover: _encodeCover).toJson(),
          actual.toJson(),
        );
        expect(writes, 1);
        if (!remarks) {
          expect(receiver.conflicts.single.field, 'title');
          expect(db.select('SELECT title FROM documents').single[0], isNull);
          final links = (actual.toJson() as List).singleWhere(
            (r) => r[0][0] == 'document_publications',
          );
          expect(links[1].single[0], {_receiver: 1});
        }
      },
    );
  }

  test(
    'no-count merge and combined capture retain existing heads and aliases',
    () {
      final peer = OrganizationSnapshot.fromJson(
        SqliteLibraryOrganization(
          _seed(),
        ).capture(_actor, encodeCover: _encodeCover).toJson(),
      );
      final (expected, reference) = _bootstrap();
      final (db, receiver) = _bootstrap();
      final (uncounted, other) = _bootstrap();
      const aliases = {'doc': 'local'};
      for (final (database, journal) in [
        (expected, reference),
        (db, receiver),
        (uncounted, other),
      ]) {
        database.execute('''
        INSERT INTO documents(id,format,title,page_count,created_at,updated_at)
          VALUES ('local','cbz','Local title',4,'$_date','$_date');
      ''');
        journal.capture(_receiver, encodeCover: _encodeCover);
      }
      reference.merge(
        [peer],
        encodeCover: _encodeCover,
        decodeCover: (_) => _cover,
        documentAliases: aliases,
      );
      expect(
        other.merge(
          [peer],
          encodeCover: _encodeCover,
          decodeCover: (_) => _cover,
          documentAliases: aliases,
          countChanges: false,
        ),
        0,
      );
      expect(
        _journal(uncounted, 'library_organization_sync'),
        _journal(expected, 'library_organization_sync'),
      );
      final sequential = reference.capture(
        _receiver,
        encodeCover: _encodeCover,
      );
      final actual = receiver.mergeAndCapture(
        [peer],
        device: _receiver,
        encodeCover: _encodeCover,
        decodeCover: (_) => _cover,
        documentAliases: aliases,
      );
      expect(actual.toJson(), sequential.toJson());
      expect(
        _journal(db, 'library_organization_sync'),
        _journal(expected, 'library_organization_sync'),
      );
    },
  );

  test(
    'wire clocks and link pairs remain valid if the decoded input is edited',
    () {
      final raw =
          SqliteLibraryOrganization(
                _seed(),
              ).capture(_actor, encodeCover: _encodeCover).toJson()
              as List;
      final peer = OrganizationSnapshot.fromJson(raw);
      final expected = jsonEncode(peer.toJson());
      final links = raw
          .singleWhere((r) => r[0][0] == 'document_publications')[1]
          .single;
      links[0][_actor] = 0;
      links[1].single[0] = 'unverified';
      expect(jsonEncode(peer.toJson()), expected);
    },
  );

  test('an empty journal still excludes catalog-only objects', () {
    final source = _seed();
    source.execute('DELETE FROM catalog_local_objects');
    final peer = OrganizationSnapshot.fromJson(
      SqliteLibraryOrganization(
        source,
      ).capture(_actor, encodeCover: _encodeCover).toJson(),
    );
    final (db, store) = _bootstrap();
    db.execute('''
      INSERT INTO series(id,title,created_at,updated_at)
        VALUES ('catalog','Private','$_date','$_date');
      INSERT INTO catalog_local_objects VALUES ('series','catalog');
    ''');
    final actual = store.mergeAndCapture(
      [peer],
      device: _receiver,
      encodeCover: _encodeCover,
      decodeCover: (_) => _cover,
    );
    expect(actual.seriesCreationTimes, isNot(contains('catalog')));
    expect(
      db.select("SELECT title FROM series WHERE id='catalog'").single[0],
      'Private',
    );
    expect(
      jsonEncode(_journal(db, 'library_organization_sync')),
      isNot(contains('catalog')),
    );
  });

  test(
    'a rejected combined journal rolls back all product rows before retry',
    () {
      final peer = OrganizationSnapshot.fromJson(
        SqliteLibraryOrganization(
          _seed(),
        ).capture(_actor, encodeCover: _encodeCover).toJson(),
      );
      final (db, store) = _bootstrap();
      final before = _journal(db, 'library_organization_sync');
      db.execute('''
      CREATE TEMP TRIGGER reject_publish BEFORE UPDATE ON library_organization_sync
      BEGIN SELECT RAISE(ABORT,'journal unavailable'); END;
    ''');
      OrganizationSnapshot publish() => store.mergeAndCapture(
        [peer],
        device: _receiver,
        encodeCover: _encodeCover,
        decodeCover: (_) => _cover,
      );
      expect(publish, throwsA(isA<SqliteException>()));
      expect(_journal(db, 'library_organization_sync'), before);
      expect(db.select('SELECT title FROM documents').single[0], 'First');
      expect(db.select('SELECT title FROM series').single[0], 'Imported');
      db.execute('DROP TRIGGER reject_publish');
      expect(publish().isEmpty, isFalse);
      expect(db.select('SELECT title FROM documents').single[0], isNull);
    },
  );

  test('merge compares raw columns and validates newly inserted parents', () {
    final source = _seed(), target = _seed();
    final receiver = SqliteLibraryOrganization(target);
    receiver.capture(_actor, encodeCover: _encodeCover);
    source.execute('''
      INSERT INTO series(id,title,created_at,updated_at)
        VALUES ('new','Parent','$_date','$_date');
      INSERT INTO publications(id,series_id,type,title,sort_order)
        VALUES ('new-vol','new','volume','New volume',3);
      INSERT INTO documents(id,format,page_count,created_at,updated_at)
        VALUES ('absent','cbz',4,'$_date','$_date');
    ''');
    // Simulate the intermediate values from a V1 import. An unavailable
    // local cover is deliberately absent from the encoded baseline.
    target.execute('''
      UPDATE series SET title='Old',sort_title='Old',original_title='Other',
        author='Author',description='Description',publication_status='ongoing',
        cover_uri='$_missing',created_at='2025-01-01T00:00:00Z' WHERE id='series';
      UPDATE publications SET title='Old',type='special',number=3,
        sort_order=7,release_date='$_date' WHERE id='vol';
      UPDATE documents SET title='First';
    ''');
    final incoming = SqliteLibraryOrganization(
      source,
    ).capture(_actor, encodeCover: _encodeCover);
    int merge() => receiver.merge(
      [incoming],
      encodeCover: _encodeCover,
      decodeCover: (_) => _cover,
    );
    expect(merge(), 5);
    const columns =
        'SELECT id,title,sort_title,original_title,author,description,publication_status,created_at FROM series ORDER BY id';
    expect(target.select(columns).rows, source.select(columns).rows);
    expect(
      target.select("SELECT cover_uri FROM series WHERE id='series'").single[0],
      _missing,
    );
    const publications = 'SELECT * FROM publications ORDER BY id';
    expect(target.select(publications).rows, source.select(publications).rows);
    expect(target.select('SELECT id,title FROM documents').rows, [
      ['doc', null],
    ]);
    expect(target.select('PRAGMA foreign_key_check'), isEmpty);
    final revisions = target
        .select('SELECT * FROM series_browse_revisions')
        .rows;
    expect(merge(), 0);
    expect(
      target.select('SELECT * FROM series_browse_revisions').rows,
      revisions,
    );
  });

  test(
    'a late repeated title update rolls back the journal and browse revisions',
    () {
      final db = _seed();
      db.execute('''
      INSERT INTO documents(id,format,title,page_count,created_at,updated_at)
        VALUES ('second','cbz','Second',4,'$_date','$_date');
      INSERT INTO publication_documents(publication_id,document_id,sort_order)
        VALUES ('vol','second',3);
    ''');
      final store = SqliteLibraryOrganization(db);
      final original = store.capture(_actor, encodeCover: _encodeCover);
      db.execute('''
      UPDATE documents SET title='Placeholder';
      CREATE TEMP TRIGGER reject_second BEFORE UPDATE OF title ON documents
      WHEN NEW.id='second' BEGIN SELECT RAISE(ABORT, 'reject title'); END;
    ''');
      int merge() => store.merge(
        [original],
        encodeCover: _encodeCover,
        decodeCover: (_) => _cover,
      );
      final journal = _journal(db, 'library_organization_sync');
      final revisions = db.select('SELECT * FROM series_browse_revisions').rows;
      expect(merge, throwsA(isA<SqliteException>()));
      expect(
        db.select("SELECT 1 FROM documents WHERE title='Placeholder'"),
        hasLength(2),
      );
      expect(_journal(db, 'library_organization_sync'), journal);
      expect(
        db.select('SELECT * FROM series_browse_revisions').rows,
        revisions,
      );
      db.execute('DROP TRIGGER reject_second');
      expect(merge(), 2);
      expect(db.select('SELECT title FROM documents ORDER BY id').rows, [
        [null],
        ['Second'],
      ]);
      expect(merge(), 0);
    },
  );

  test(
    'projection and journal keep canonical order and independent clocks',
    () async {
      final db = _seed();
      for (final id in ['s-1', 's.9', 's ', 's"2', 's\\2', '云笺', 's[2]']) {
        db.execute('INSERT INTO shelves(id,title,created_at) VALUES (?,?,?)', [
          id,
          id,
          _date,
        ]);
      }
      final store = SqliteLibraryOrganization(db);
      final prepared = await store.prepareCapture(
        _actor,
        encodeCover: _encodeCover,
      );
      final rows = prepared.snapshot.toJson() as List;
      final paths = [for (final row in rows) jsonEncode(row[0])];
      expect(paths, paths.toList()..sort());
      final wire = jsonEncode(rows);
      rows.first[1].first[0][_actor] = 19;
      expect(rows.last[1].first[0][_actor], 1);
      store.commitCapture(prepared);
      expect(_journal(db, 'library_organization_sync')!.last, wire);
      expect(jsonEncode(prepared.snapshot.toJson()), wire);
      expect(
        jsonEncode(store.capture(_actor, encodeCover: _encodeCover).toJson()),
        wire,
      );
    },
  );

  for (final remarks in [false, true]) {
    test(
      'prepared capture matches synchronous journals, remarks=$remarks',
      () async {
        final foreground = _seed(), background = _seed();
        final table = remarks
            ? 'library_remarks_sync'
            : 'library_organization_sync';
        final open = remarks
            ? SqliteLibraryOrganization.remarks
            : SqliteLibraryOrganization.new;
        final expected = open(foreground), actual = open(background);
        for (final sql in [
          null,
          "UPDATE series SET title='Revised' WHERE id='series'; DELETE FROM shelves; DELETE FROM publication_remarks",
          null,
        ]) {
          if (sql != null) {
            foreground.execute(sql);
            background.execute(sql);
          }
          final snapshot = expected.capture(_actor, encodeCover: _encodeCover);
          final old = _journal(background, table);
          final prepared = await actual.prepareCapture(
            _actor,
            encodeCover: _encodeCover,
            project: _project,
          );
          expect(background.autocommit, isTrue);
          expect(_journal(background, table), old);
          final (port, json) = prepared.projection as (SendPort, String);
          expect(port, isNot(Isolate.current.controlPort));
          expect(json, jsonEncode(snapshot.toJson()));
          expect(json, isNot(contains('Local only')));
          expect(prepared.snapshot.toJson(), snapshot.toJson());
          expect(
            prepared.files,
            remarks ? {} : {_cover: _encodeCover(_cover), _missing: null},
          );
          final count = background.select('SELECT total_changes()').single[0];
          actual.commitCapture(prepared);
          expect(_journal(background, table), _journal(foreground, table));
          if (old != null && sql == null) {
            expect(
              background.select('SELECT total_changes()').single[0],
              count,
            );
          }
        }
      },
    );
  }

  test('rejects stale capture if either journal column changes', () async {
    final db = _seed();
    final journal = SqliteLibraryOrganization(db);
    final capture = await journal.prepareCapture(
      _actor,
      encodeCover: _encodeCover,
    );
    expect(
      () => SqliteLibraryOrganization.remarks(db).commitCapture(capture),
      throwsStateError,
    );
    expect(
      () => SqliteLibraryOrganization(_seed()).commitCapture(capture),
      throwsStateError,
    );
    journal.commitCapture(capture);
    expect(() => journal.commitCapture(capture), throwsStateError);
    for (final column in ['materialized', 'revisions']) {
      db.execute("UPDATE series SET title=title || '!' WHERE id='series'");
      final pending = journal.prepareCapture(_actor, encodeCover: _encodeCover);
      db.execute("UPDATE library_organization_sync SET $column=$column || ' '");
      final changed = _journal(db, 'library_organization_sync');
      final prepared = await pending;
      expect(() => journal.commitCapture(prepared), throwsStateError);
      expect(_journal(db, 'library_organization_sync'), changed);
    }
  });

  test(
    'projection failure and outer rollback never publish a journal',
    () async {
      final db = _seed();
      final store = SqliteLibraryOrganization(db);
      await expectLater(
        store.prepareCapture(
          _actor,
          encodeCover: _encodeCover,
          project: (_) => throw const FormatException('projection failed'),
        ),
        throwsFormatException,
      );
      expect(_journal(db, 'library_organization_sync'), isNull);
      final prepared = await store.prepareCapture(
        _actor,
        encodeCover: _encodeCover,
      );
      db.execute('BEGIN');
      store.commitCapture(prepared);
      expect(_journal(db, 'library_organization_sync'), isNotNull);
      db.execute('ROLLBACK');
      expect(_journal(db, 'library_organization_sync'), isNull);
    },
  );
}
