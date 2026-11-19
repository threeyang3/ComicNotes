import 'dart:convert';
import 'dart:math';

import 'package:comicnotes/features/sync/reading_data_versions.dart';
import 'package:flutter_test/flutter_test.dart';

const _identity = ReadingDataIdentity('text-note', 'doc', 'revision', 'note');
final _when = DateTime.utc(2026, 11, 19);

ReadingDataValue _value(String body) =>
    (identity: _identity, value: {'body': body});
String _records(ReadingDataVersions value) =>
    jsonEncode([for (final row in value.versions) row.toJson()]);

void main() {
  test(
    'causal edits converge regardless of peer order; replay is idempotent',
    () {
      final baseA = ReadingDataVersions.bootstrap([_value('original')]);
      final baseB = ReadingDataVersions.bootstrap([_value('original')]);
      final a = baseA.capture([_value('A edit')], _when);
      final b = baseB.capture([_value('B edit')], _when);
      final ab = a.merge(b.versions);
      final ba = b.merge(a.versions);
      expect(_records(ab), _records(ba));
      expect(ab.conflicts.single.length, 2);
      expect(
        _records(ab.merge(baseA.versions).merge(a.versions)),
        _records(ab),
      );

      final chosen = ab.conflicts.single.firstWhere(
        (row) => row.value!['body'] == 'B edit',
      );
      final resolved = ab.resolve(_identity.key, chosen.key, _when);
      expect(resolved.conflicts, isEmpty);
      expect(resolved.selected.single.value!['body'], 'B edit');
      expect(
        _records(resolved.merge(a.versions).merge(b.versions)),
        _records(resolved),
      );
      expect(_records(ba.merge(resolved.versions)), _records(resolved));
    },
  );

  test(
    'concurrent deletion hides a note but retains edit for explicit recovery',
    () {
      final a = ReadingDataVersions.bootstrap([_value('original')]);
      final b = ReadingDataVersions.bootstrap([_value('original')]);
      final removed = a.capture(const [], _when);
      final edited = b.capture([_value('offline edit')], _when);
      final merged = removed.merge(edited.versions);
      expect(merged.selected.single.deleted, isTrue);
      expect(merged.conflicts.single.length, 2);
      final restored = ReadingDataVersions.fromJson(
        jsonDecode(jsonEncode(merged.toJson())),
      );
      expect(restored.selected.single.deleted, isTrue);
      expect(_records(restored.merge(a.versions)), _records(restored));

      final recovery = restored.conflicts.single.firstWhere(
        (row) => !row.deleted,
      );
      final resolved = restored.resolve(_identity.key, recovery.key, _when);
      expect(resolved.selected.single.value!['body'], 'offline edit');
      expect(resolved.merge(removed.versions).conflicts, isEmpty);
    },
  );

  test('observed deletion is permanent on old snapshot replay and restart', () {
    final a = ReadingDataVersions.bootstrap([_value('original')]);
    final edited = a.capture([_value('new')], _when);
    final removed = edited.capture(const [], _when);
    final restarted = ReadingDataVersions.fromJson(removed.toJson());
    expect(restarted.merge(edited.versions).selected.single.deleted, isTrue);
    expect(restarted.merge(a.versions).conflicts, isEmpty);
  });

  test('equivalent offline edits join without inventing another user edit', () {
    final a = ReadingDataVersions.bootstrap([
      _value('old'),
    ]).capture([_value('same')], _when);
    final b = ReadingDataVersions.bootstrap([
      _value('old'),
    ]).capture([_value('same')], _when.add(const Duration(seconds: 1)));
    final joined = a.merge(b.versions);
    expect(joined.conflicts, isEmpty);
    expect(joined.versions, hasLength(2));
    expect(
      joined.versions.expand((row) => row.clock.keys).toSet(),
      hasLength(3),
    );
    expect(_records(joined.capture([_value('same')], _when)), _records(joined));
    expect(_records(b.merge(a.versions)), _records(joined));
  });

  test(
    'local files reference long visible contents once and verify their digest',
    () {
      final value = _value('long excerpt ' * 1000);
      final state = ReadingDataVersions.bootstrap([value]);
      final compact = state.toLocalJson([value]);
      expect(jsonEncode(compact).length, lessThan(1000));
      final restored = ReadingDataVersions.fromLocalJson(compact, [value]);
      expect(_records(restored), _records(state));
      expect(
        () => ReadingDataVersions.fromLocalJson(compact, [_value('tampered')]),
        throwsFormatException,
      );
      expect(
        () => ReadingDataVersions.fromJson(compact),
        throwsFormatException,
      );
    },
  );

  test(
    'revision values are deeply immutable and clock equivocation is rejected',
    () {
      final original = ReadingDataVersions.bootstrap([
        (
          identity: _identity,
          value: {
            'nested': {'body': 'untouched'},
          },
        ),
      ]);
      final row = original.versions.single;
      expect(
        () => (row.value!['nested'] as Map)['body'] = 'mutated',
        throwsUnsupportedError,
      );
      final forged = ReadingDataVersion(
        identity: row.identity,
        clock: row.clock,
        updatedAt: row.updatedAt,
        value: {
          'nested': {'body': 'forged'},
        },
      );
      expect(() => original.merge([forged]), throwsFormatException);
      expect(
        (original.selected.single.value!['nested'] as Map)['body'],
        'untouched',
      );
    },
  );

  test(
    'oversized concurrent variant sets fail before replacing existing values',
    () {
      final base = ReadingDataVersions.bootstrap([_value('base')]);
      final branches = [
        for (var index = 0; index < 17; index++)
          ...ReadingDataVersions.bootstrap([
            _value('base'),
          ]).capture([_value('edit $index')], _when).versions,
      ];
      expect(() => base.merge(branches), throwsFormatException);
      expect(base.selected.single.value!['body'], 'base');
    },
  );

  test('unknown local version and invalid clocks fail closed', () {
    final state = ReadingDataVersions.bootstrap([_value('base')]);
    expect(
      () => ReadingDataVersions.fromJson({...state.toJson(), 'version': 2}),
      throwsFormatException,
    );
    final row = state.versions.single.toJson();
    expect(
      () => ReadingDataVersion.fromJson({
        ...row,
        'clock': {'unknown': 1},
      }),
      throwsFormatException,
    );
    expect(
      () => ReadingDataVersion.fromJson({
        ...row,
        'clock': {state.deviceId: -1},
      }),
      throwsFormatException,
    );
  });
  test('duplicate mirrored manifests count unique retained versions only', () {
    final record = ReadingDataVersions.bootstrap([
      _value('one'),
    ]).versions.single;
    final repeated = Iterable.generate(
      ReadingDataVersions.maximumRecords + 1,
      (_) => record,
    );
    final merged = ReadingDataVersions.bootstrap(const []).merge(repeated);
    expect(merged.versions, hasLength(1));

    final fullManifest = ReadingDataVersions.bootstrap([
      for (var index = 0; index < 7000; index++)
        (
          identity: ReadingDataIdentity(
            'text-note',
            'doc',
            'revision',
            'note-$index',
          ),
          value: {'body': 'Mirrored note $index'},
        ),
    ]).versions.toList();
    var accumulator = ReadingDataVersions.bootstrap(const []);
    for (var device = 0; device < 3; device++) {
      accumulator = accumulator.merge(fullManifest);
      expect(accumulator.versions, hasLength(7000));
    }
    expect(accumulator.conflicts, isEmpty);
  });

  test(
    'same-content branches preserve causal evidence in either arrival order',
    () {
      var a = ReadingDataVersions.bootstrap([_value('base')]);
      var b = ReadingDataVersions.bootstrap([_value('base')]);
      var c = ReadingDataVersions.bootstrap([_value('base')]);
      a = a.capture([_value('one')], _when);
      b = b.merge(a.versions);
      c = c.capture([_value('one')], _when);
      a = a.capture([_value('two')], _when);
      final forward = ReadingDataVersions.bootstrap(
        const [],
      ).merge([...a.versions, ...b.versions, ...c.versions]);
      final reverse = ReadingDataVersions.bootstrap(
        const [],
      ).merge([...c.versions, ...b.versions, ...a.versions]);
      expect(_records(forward), _records(reverse));
      expect(
        forward.conflicts.single.map((row) => row.value!['body']).toSet(),
        {'one', 'two'},
      );
    },
  );

  test('generated causal histories converge independently of device order', () {
    for (var seed = 0; seed < 120; seed++) {
      final random = Random(seed);
      final devices = List.generate(
        3,
        (_) => ReadingDataVersions.bootstrap([_value('base')]),
      );
      for (var step = 0; step < 70; step++) {
        final index = random.nextInt(devices.length);
        if (random.nextBool()) {
          final next = random.nextInt(4);
          devices[index] = devices[index].capture(
            next == 3 ? [] : [_value('value-$next')],
            _when.add(Duration(microseconds: step)),
          );
        } else {
          devices[index] = devices[index].merge(
            devices[random.nextInt(devices.length)].versions,
          );
        }
      }
      final forward = ReadingDataVersions.bootstrap(
        const [],
      ).merge([for (final state in devices) ...state.versions]);
      final reverse = ReadingDataVersions.bootstrap(
        const [],
      ).merge([for (final state in devices.reversed) ...state.versions]);
      expect(_records(forward), _records(reverse), reason: 'seed $seed');
      for (final state in devices) {
        expect(
          _records(state.merge(forward.versions)),
          _records(forward),
          reason: 'seed $seed',
        );
      }
    }
  });
}
