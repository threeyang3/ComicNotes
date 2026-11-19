import 'dart:async';
import 'dart:convert';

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
