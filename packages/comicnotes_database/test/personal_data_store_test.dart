import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_database/src/personal_data_store.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const kind = 'vocabulary';
final now = DateTime.utc(2026, 11, 19);

class Fixture {
  Fixture({int maximumBytes = SqlitePersonalDataStore.maximumBytes}) {
    store = SqlitePersonalDataStore(
      database,
      maximumStoredBytes: maximumBytes,
      now: () => now,
    );
    database.execute('CREATE TABLE projection(id TEXT PRIMARY KEY,value TEXT)');
    store.registerKind(
      kind,
      validate: (id, value) {
        if (value != null && (value.length != 1 || value['text'] is! String)) {
          throw const FormatException('Invalid fixture payload');
        }
      },
      project: (id, rows) {
        if (failProjectionFor == id)
          throw StateError('Synthetic projection failure');
        final selected = selectPersonalDataVersion(rows);
        database.execute(
          'INSERT INTO projection(id,value) VALUES(?,?) '
          'ON CONFLICT(id) DO UPDATE SET value=excluded.value',
          [id, selected.deleted ? null : jsonEncode(selected.value)],
        );
      },
    );
  }
  final Database database = sqlite3.openInMemory();
  late final SqlitePersonalDataStore store;
  String? failProjectionFor;
  PersonalDataVersion write(String id, String? text, {String? token}) =>
      store.transaction(() {
        final value = text == null ? null : <String, Object?>{'text': text};
        final result = store.write(kind, id, value, expectedToken: token);
        database.execute(
          'INSERT INTO projection(id,value) VALUES(?,?) '
          'ON CONFLICT(id) DO UPDATE SET value=excluded.value',
          [id, value == null ? null : jsonEncode(value)],
        );
        return result;
      });
  String? visible(String id) {
    final rows = database.select('SELECT value FROM projection WHERE id=?', [
      id,
    ]);
    if (rows.isEmpty || rows.single['value'] == null) return null;
    return (jsonDecode(rows.single['value'] as String) as Map)['text']
        as String;
  }

  Future<void> close() async {
    await store.dispose();
    database.dispose();
  }
}

void main() {
  late Fixture a, b, c;
  setUp(() {
    a = Fixture();
    b = Fixture();
    c = Fixture();
  });
  tearDown(() async {
    await a.close();
    await b.close();
    await c.close();
  });

  test(
    'warm capacity checks avoid rescanning and isolate a rolled-back savepoint',
    () async {
      final db = _ObservedDatabase(sqlite3.openInMemory());
      addTearDown(db.dispose);
      final store = SqlitePersonalDataStore(db, maximumStoredVersions: 5);
      addTearDown(store.dispose);
      store.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
      void write(String id, int value) =>
          store.write(kind, id, {'value': value});
      store.transaction(() {
        for (var i = 0; i < 4; i++) {
          write('initial-$i', i);
        }
      });
      expect(db.capacityScans, 1);
      for (var i = 0; i < 16; i++) {
        write('initial-0', 100 + i);
      }
      expect(db.capacityScans, 1);
      store.transaction(() {
        expect(
          () => store.transaction(() {
            write('failed', 0);
            throw StateError('Test nested rollback');
          }),
          throwsStateError,
        );
        write('fifth', 0);
      });
      expect(db.capacityScans, 1);
      expect(store.selected(kind, 'failed'), isNull);
      expect(
        () => write('sixth', 0),
        throwsA(isA<PersonalDataCapacityException>()),
      );
      expect(db.capacityScans, 1);
      expect(store.allVersions(), hasLength(5));
      expect(store.selected(kind, 'sixth'), isNull);
    },
  );

  test('raw inner savepoint rollback cannot undercount versions', () async {
    final db = _ObservedDatabase(sqlite3.openInMemory());
    addTearDown(db.dispose);
    final store = SqlitePersonalDataStore(db, maximumStoredVersions: 2);
    addTearDown(store.dispose);
    store.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
    final first = a.write('conflict', 'first');
    final second = b.write('conflict', 'second');
    store.merge([first, second]);
    final token = store.token(kind, 'conflict');
    expect(store.versions(kind, 'conflict'), hasLength(2));
    expect(db.capacityScans, 1);

    expect(
      () => store.transaction(() {
        db.execute('SAVEPOINT caller');
        store.resolve(kind, 'conflict', first.key, expectedToken: token);
        expect(store.versions(kind, 'conflict'), hasLength(1));
        db.execute('ROLLBACK TO SAVEPOINT caller');
        db.execute('RELEASE SAVEPOINT caller');
        store.write(kind, 'overflow', {'text': 'third'});
      }),
      throwsA(isA<PersonalDataCapacityException>()),
    );
    expect(store.versions(kind, 'conflict'), hasLength(2));
    expect(store.selected(kind, 'overflow'), isNull);
    expect(db.capacityScans, 1);
  });

  test('raw inner savepoint rollback cannot undercount stored bytes', () async {
    final db = _ObservedDatabase(sqlite3.openInMemory());
    addTearDown(db.dispose);
    final store = SqlitePersonalDataStore(db, maximumStoredBytes: 1000);
    addTearDown(store.dispose);
    store.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
    final initial = store.write(kind, 'existing', {'text': 'a' * 640});

    expect(
      () => store.transaction(() {
        db.execute('SAVEPOINT caller');
        store.write(kind, 'existing', {'text': 'small'});
        db.execute('ROLLBACK TO SAVEPOINT caller');
        db.execute('RELEASE SAVEPOINT caller');
        // Update the same identity again after its first edit was rolled back.
        store.write(kind, 'existing', {'text': 'b' * 640});
        store.write(kind, 'overflow', {'text': 'c' * 200});
      }),
      throwsA(isA<PersonalDataCapacityException>()),
    );
    expect(store.selected(kind, 'existing')!.key, initial.key);
    expect(store.selected(kind, 'overflow'), isNull);
    expect(db.capacityScans, 1);
  });

  test('large merges use one capacity scan, then reuse its size', () async {
    final db = _ObservedDatabase(sqlite3.openInMemory());
    addTearDown(db.dispose);
    final store = SqlitePersonalDataStore(db);
    addTearDown(store.dispose);
    store.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
    store.write(kind, 'existing', {'text': 'initial'});
    expect(db.capacityScans, 1);

    store.merge([
      for (var i = 0; i < 100; i++) a.write('incoming-$i', 'remote'),
    ]);
    expect(db.capacityScans, 2);
    expect(db.indexedBudgetReads, 0);
    expect(store.allVersions(), hasLength(101));

    store.write(kind, 'existing', {'text': 'updated'});
    expect(db.capacityScans, 2);
    expect(db.indexedBudgetReads, 1);
  });

  test(
    'capacity reconciles changes from another connection and raw local writes',
    () async {
      final dir = Directory.systemTemp.createTempSync('journal-budget-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/library.sqlite';
      final db = _ObservedDatabase(sqlite3.open(path));
      addTearDown(db.dispose);
      final store = SqlitePersonalDataStore(
        db,
        maximumStoredVersions: 2,
        maximumStoredBytes: 1000,
      );
      addTearDown(store.dispose);
      store.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
      store.write(kind, 'first', {'text': 'tracked'});
      expect(db.capacityScans, 1);

      final peerDb = sqlite3.open(path);
      addTearDown(peerDb.dispose);
      final peer = SqlitePersonalDataStore(peerDb);
      addTearDown(peer.dispose);
      peer.registerKind(kind, validate: (_, _) {}, project: (_, _) {});
      peer.write(kind, 'external', {'text': 'external'});
      expect(
        () => store.write(kind, 'over-count', {'text': 'excess'}),
        throwsA(isA<PersonalDataCapacityException>()),
      );
      expect(db.capacityScans, 2);
      expect(store.selected(kind, 'over-count'), isNull);

      // Reestablish a warm baseline, then change just the persisted byte count.
      store.write(kind, 'first', {'text': 'new tracked value'});
      final capacityScans = db.capacityScans;
      db.execute(
        'UPDATE personal_data_versions SET byte_count=1000 WHERE record_id=?',
        ['external'],
      );
      expect(
        () => store.write(kind, 'first', {'text': 'over-bytes'}),
        throwsA(isA<PersonalDataCapacityException>()),
      );
      expect(db.capacityScans, capacityScans + 1);
      expect(
        store.selected(kind, 'first')!.value!['text'],
        'new tracked value',
      );
      expect(store.selected(kind, 'external')!.value!['text'], 'external');

      db.execute('DELETE FROM personal_data_versions');
      store.write(kind, 'after-delete', {'text': 'fits restored capacity'});
      expect(store.allVersions().single.id, 'after-delete');
      store.verifyCapacity();
    },
  );

  test(
    'legacy prepare hook runs after full validation and rolls back with projection failure',
    () async {
      var prepared = 0;
      a.store.registerKind(
        'personal-review',
        validate: (_, value) {
          if (value != null &&
              value.keys.toSet().difference({'text'}).isNotEmpty) {
            throw const FormatException('invalid peer');
          }
        },
        prepareMerge: (id) {
          prepared++;
          a.store.bootstrap('personal-review', id, {'text': 'local legacy'});
        },
        project: (_, _) {},
      );
      PersonalDataVersion candidate(String id, Map<String, Object?> value) =>
          PersonalDataVersion(
            kind: 'personal-review',
            id: id,
            clock: {'00000000-0000-4000-8000-000000000001': 1},
            updatedAt: now,
            value: value,
          );
      final valid = candidate('original', {'text': 'remote'});
      expect(
        () => a.store.merge([
          valid,
          candidate('other', {'secret': 'rejected'}),
        ]),
        throwsFormatException,
      );
      expect(prepared, 0);
      b.write('failing', 'other domain');
      a.failProjectionFor = 'failing';
      final events = <PersonalDataChange>[];
      final listener = a.store.changes.listen(events.add);
      expect(
        () => a.store.merge([valid, ...b.store.allVersions()]),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(a.store.allVersions(), isEmpty);
      expect(events, isEmpty);
      a.failProjectionFor = null;
      a.store.merge([valid]);
      expect(
        a.store.conflicts().single.map((row) => row.value!['text']).toSet(),
        {'local legacy', 'remote'},
      );
      await listener.cancel();
    },
  );

  test(
    'restore refuses a corrupted journal before changing writer identity',
    () {
      a.write('word', 'untampered');
      final writer = a.store.writerId;
      a.database.execute('UPDATE personal_data_versions SET value_json=?', [
        jsonEncode({'text': 'tampered'}),
      ]);
      expect(
        () => SqlitePersonalDataStore.rotateWriterForRestore(a.database),
        throwsFormatException,
      );
      expect(a.store.writerId, writer);
    },
  );

  test(
    'legacy bootstrap is deterministic and once-only markers commit atomically',
    () {
      a.store.transaction(() {
        a.store.bootstrap(kind, 'word', {'text': 'human'});
        a.store.markBootstrapped(kind);
      });
      b.store.bootstrap(kind, 'word', {'text': 'human'});
      expect(
        a.store.versions(kind, 'word').single.key,
        b.store.versions(kind, 'word').single.key,
      );
      expect(a.store.needsBootstrap(kind), isFalse);
      expect(b.store.needsBootstrap(kind), isTrue);
      expect(
        () => b.store.transaction(() {
          b.store.markBootstrapped(kind);
          throw StateError('failed backfill');
        }),
        throwsStateError,
      );
      expect(b.store.needsBootstrap(kind), isTrue);
      final deleted = a.write('deleted', null);
      expect(
        a.store.bootstrap(kind, 'deleted', {'text': 'old'}).key,
        deleted.key,
      );
    },
  );

  test(
    'repeat snapshots are idempotent and old values cannot resurrect deletes',
    () {
      final initial = a.write('word', 'first');
      expect(b.store.merge([initial]), isTrue);
      final revision = b.store.revision;
      expect(b.store.merge([initial, initial]), isFalse);
      expect(b.store.revision, revision);
      final deletion = a.write('word', null);
      b.store.merge([deletion]);
      b.store.merge([initial]);
      expect(b.visible('word'), isNull);
      expect(b.store.versions(kind, 'word').single.deleted, isTrue);
    },
  );

  test(
    'concurrent edit and deletion retain candidates and require explicit resolution',
    () {
      b.store.merge([a.write('word', 'shared')]);
      final edit = a.write('word', 'my draft');
      final deletion = b.write('word', null);
      a.store.merge([deletion]);
      b.store.merge([edit]);
      expect(a.store.conflicts(kind: kind).single, hasLength(2));
      expect(a.visible('word'), isNull);
      expect(
        () => a.write('word', 'silently overwrite'),
        throwsA(isA<PersonalDataConflictException>()),
      );
      final token = a.store.token(kind, 'word');
      final selected = a.store.resolve(
        kind,
        'word',
        edit.key,
        expectedToken: token,
      );
      expect(a.visible('word'), 'my draft');
      expect(a.store.conflicts(), isEmpty);
      b.store.merge([selected]);
      b.store.merge([deletion, edit]);
      expect(b.visible('word'), 'my draft');
      expect(b.store.versions(kind, 'word'), hasLength(1));
    },
  );

  test(
    'stale draft and stale conflict dialogs fail without touching projection',
    () {
      a.write('word', 'start');
      b.store.merge(a.store.allVersions());
      final stale = a.store.token(kind, 'word');
      a.store.merge([b.write('word', 'new')]);
      expect(
        () => a.write('word', 'old draft', token: stale),
        throwsA(isA<PersonalDataConflictException>()),
      );
      expect(a.visible('word'), 'new');
      c.store.merge(a.store.allVersions());
      final local = a.write('word', 'branch A');
      a.store.merge([c.write('word', 'branch C')]);
      final staleConflict = a.store.token(kind, 'word');
      b.write('word', 'branch B');
      a.store.merge(b.store.allVersions());
      expect(
        () => a.store.resolve(
          kind,
          'word',
          local.key,
          expectedToken: staleConflict,
        ),
        throwsA(isA<PersonalDataConflictException>()),
      );
      expect(a.store.versions(kind, 'word'), hasLength(3));
    },
  );

  test(
    'projection failure rolls back every imported record and local event',
    () async {
      final events = <PersonalDataChange>[];
      final subscription = b.store.changes.listen(events.add);
      addTearDown(subscription.cancel);
      a.write('one', 'one');
      a.write('two', 'two');
      b.failProjectionFor = 'two';
      expect(() => b.store.merge(a.store.allVersions()), throwsStateError);
      await Future<void>.delayed(Duration.zero);
      expect(b.store.allVersions(), isEmpty);
      expect(b.visible('one'), isNull);
      expect(b.database.select('SELECT * FROM projection'), isEmpty);
      expect(events, isEmpty);
      expect(b.store.revision, 0);
    },
  );

  test('local SQL failure rolls back edit history and emits nothing', () async {
    final events = <PersonalDataChange>[];
    final subscription = a.store.changes.listen(events.add);
    addTearDown(subscription.cancel);
    expect(
      () => a.store.transaction(() {
        a.store.write(kind, 'one', {'text': 'one'});
        a.database.execute('INSERT INTO missing_table VALUES(1)');
      }),
      throwsA(isA<SqliteException>()),
    );
    await Future<void>.delayed(Duration.zero);
    expect(a.store.allVersions(), isEmpty);
    expect(events, isEmpty);
  });

  test('import events are distinct from committed local edits', () async {
    final events = <PersonalDataChange>[];
    final subscription = b.store.changes.listen(events.add);
    addTearDown(subscription.cancel);
    b.store.merge([a.write('one', 'import')]);
    b.write('one', 'local');
    await Future<void>.delayed(Duration.zero);
    expect(events.map((e) => e.local), [false, true]);
    expect(events.every((e) => e.kinds.single == kind), isTrue);
  });

  test('equal concurrent values never synthesize a dominating vector', () {
    final x = a.write('word', 'same');
    final y = b.write('word', 'same');
    c.store.merge([x]);
    final z = c.write('word', 'third branch');
    final sequences = [
      [x, y, z],
      [z, y, x],
      [y, x, z],
      [y, z, x],
    ];
    String? expected;
    for (final sequence in sequences) {
      var rows = <PersonalDataVersion>[];
      for (final row in sequence) {
        rows = reducePersonalDataVersions([...rows, row]);
      }
      expect(rows.map((v) => v.key).toSet(), {y.key, z.key});
      final serialized = jsonEncode(rows.map((v) => v.toJson()).toList());
      expected ??= serialized;
      expect(serialized, expected);
    }
  });

  test('same clock with altered content rejects whole merge', () {
    final original = a.write('word', 'original');
    final forged = PersonalDataVersion(
      kind: kind,
      id: 'word',
      clock: original.clock,
      updatedAt: original.updatedAt,
      value: const {'text': 'changed'},
    );
    b.store.merge([original]);
    expect(
      () => b.store.merge([a.write('other', 'new'), forged]),
      throwsFormatException,
    );
    expect(b.visible('word'), 'original');
    expect(b.visible('other'), isNull);
  });

  test(
    'restoring an older writer incarnation keeps a new edit as a candidate',
    () {
      final old = a.write('word', 'old');
      b.store.merge([old]);
      final writer = a.store.writerId;
      final later = a.write('word', 'later');
      b.database.execute('UPDATE personal_data_state SET writer_id=?', [
        writer,
      ]);
      SqlitePersonalDataStore.rotateWriterForRestore(b.database);
      expect(b.store.writerId, isNot(writer));
      final restored = b.write('word', 'after restore');
      b.store.merge([later]);
      expect(b.store.versions(kind, 'word').map((v) => v.key).toSet(), {
        restored.key,
        later.key,
      });
    },
  );

  test(
    'record, clock, payload and storage limits reject before data loss',
    () async {
      final small = Fixture(maximumBytes: 1024);
      addTearDown(small.close);
      small.write('one', 'kept');
      expect(() => small.write('two', 'x' * 2000), throwsFormatException);
      expect(small.visible('one'), 'kept');
      expect(small.visible('two'), isNull);
      final versions = [
        for (var i = 0; i < 17; i++)
          PersonalDataVersion(
            kind: kind,
            id: 'many',
            clock: {
              '00000000-0000-4000-8000-${i.toRadixString(16).padLeft(12, '0')}':
                  1,
            },
            updatedAt: now,
            value: {'text': '$i'},
          ),
      ];
      a.store.merge(versions.take(16));
      expect(() => a.store.merge([versions.last]), throwsFormatException);
      expect(a.store.versions(kind, 'many'), hasLength(16));
      expect(
        () => PersonalDataVersion(
          kind: kind,
          id: 'large',
          clock: {a.store.writerId: 1},
          updatedAt: now,
          value: {'text': 'x' * PersonalDataVersion.maximumBytes},
        ),
        throwsFormatException,
      );
      expect(
        () => PersonalDataVersion(
          kind: 'settings',
          id: 'secret',
          clock: {a.store.writerId: 1},
          updatedAt: now,
          value: const {'apiKey': 'no'},
        ),
        throwsFormatException,
      );
    },
  );
}

// Records SQL calls while forwarding all fixture operations to real SQLite.
final class _ObservedDatabase implements Database {
  _ObservedDatabase(this._database);
  final Database _database;
  int capacityScans = 0, indexedBudgetReads = 0;

  @override
  ResultSet select(String sql, [List<Object?> parameters = const []]) {
    if (sql.contains('SUM(byte_count)')) capacityScans++;
    if (sql.startsWith('SELECT byte_count FROM personal_data_versions WHERE')) {
      indexedBudgetReads++;
    }
    return _database.select(sql, parameters);
  }

  @override
  void execute(String sql, [List<Object?> parameters = const []]) =>
      _database.execute(sql, parameters);

  @override
  Stream<SqliteUpdate> get updatesSync => _database.updatesSync;

  @override
  int get updatedRows => _database.updatedRows;

  @override
  bool get autocommit => _database.autocommit;

  @override
  void dispose() => _database.dispose();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
