import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';

import 'sync_timestamp.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Identity never falls back to a title, a viewport page, or a signed URL.
final class ReadingDataIdentity {
  const ReadingDataIdentity(
    this.kind,
    this.documentId,
    this.fingerprint,
    this.id,
  );

  final String kind, documentId, fingerprint, id;
  String get key => jsonEncode([kind, documentId, fingerprint, id]);

  Map<String, Object?> toJson() => {
    'kind': kind,
    'documentId': documentId,
    'fingerprint': fingerprint,
    'id': id,
  };

  factory ReadingDataIdentity.fromJson(Object? value) {
    if (value is! Map || value.length != 4) {
      throw const FormatException('Invalid reading data identity');
    }
    final kind = value['kind'];
    if (!const {'epub-location', 'epub-bookmark', 'text-note'}.contains(kind)) {
      throw const FormatException('Unknown reading data kind');
    }
    String identifier(String name) {
      final text = value[name];
      if (text is! String ||
          text.isEmpty ||
          text.length > 512 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
        throw const FormatException('Invalid reading data identifier');
      }
      return text;
    }

    final result = ReadingDataIdentity(
      kind as String,
      identifier('documentId'),
      identifier('fingerprint'),
      identifier('id'),
    );
    if (kind == 'epub-location' && result.id != 'location') {
      throw const FormatException('Invalid location identity');
    }
    return result;
  }
}

/// A bounded vector clock distinguishes an observed edit from a concurrent one.
/// Tombstones retain the same identity and clock, preventing stale resurrection.
final class ReadingDataVersion {
  ReadingDataVersion({
    required this.identity,
    required Map<String, int> clock,
    required this.updatedAt,
    required Map<String, Object?>? value,
  }) : clock = Map.unmodifiable(clock),
       value = value == null
           ? null
           : _freezeJson(value) as Map<String, Object?>;

  final ReadingDataIdentity identity;
  final Map<String, int> clock;
  final DateTime updatedAt;
  final Map<String, Object?>? value;
  bool get deleted => value == null;
  late final String contentKey = _canonical(value);
  late final String revisionKey = _canonical(clock);
  late final int storedBytes = utf8.encode(jsonEncode(toJson())).length + 1;
  late final String key = sha256
      .convert(utf8.encode(_canonical(toJson())))
      .toString();

  Map<String, Object?> toJson() => {
    'identity': identity.toJson(),
    'clock': {
      for (final actor in clock.keys.toList()..sort()) actor: clock[actor],
    },
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'value': value,
  };

  factory ReadingDataVersion.fromJson(Object? value) {
    if (value is! Map || value.length != 4 || !value.containsKey('value')) {
      throw const FormatException('Invalid reading data revision');
    }
    final rawClock = value['clock'];
    if (rawClock is! Map || rawClock.isEmpty || rawClock.length > 64) {
      throw const FormatException('Invalid reading data clock');
    }
    final clock = <String, int>{};
    for (final entry in rawClock.entries) {
      final actor = entry.key;
      final counter = entry.value;
      if (actor is! String ||
          !_actor.hasMatch(actor) ||
          counter is! int ||
          counter <= 0 ||
          counter >= 9007199254740991) {
        throw const FormatException('Invalid reading data clock entry');
      }
      clock[actor] = counter;
    }
    final payload = value['value'];
    if (payload != null && payload is! Map<String, Object?>) {
      throw const FormatException('Invalid reading data content');
    }
    return ReadingDataVersion(
      identity: ReadingDataIdentity.fromJson(value['identity']),
      clock: clock,
      updatedAt: readSyncTimestamp(value['updatedAt']).toUtc(),
      value: payload as Map<String, Object?>?,
    );
  }
}

typedef ReadingDataValue = ({
  ReadingDataIdentity identity,
  Map<String, Object?> value,
});

/// Immutable state embedded in the same atomic file as its visible values.
/// No transport or network access occurs here. Local settings never enter it.
final class ReadingDataVersions {
  ReadingDataVersions._(
    this.deviceId,
    Map<String, List<ReadingDataVersion>> rows,
  ) : _rows = Map.unmodifiable({
        for (final entry in rows.entries)
          entry.key: List<ReadingDataVersion>.unmodifiable(entry.value),
      });

  ReadingDataVersions._incremental(this.deviceId, this._rows, this._knownUsage);

  static const maximumRecords = 20000;
  static const maximumVersionsPerRecord = 16;
  static const maximumBytes = 32 * 1024 * 1024;
  final String deviceId;
  final Map<String, List<ReadingDataVersion>> _rows;
  ({int count, int bytes})? _knownUsage;
  ({int count, int bytes}) get _usage => _knownUsage ??= _measure(_rows.values);

  Iterable<ReadingDataVersion> get versions sync* {
    for (final key in _rows.keys.toList()..sort()) {
      yield* _rows[key]!;
    }
  }

  List<List<ReadingDataVersion>> get conflicts => List.unmodifiable([
    for (final rows in _rows.values)
      if (rows.length > 1 &&
          rows.map((row) => row.contentKey).toSet().length > 1 &&
          rows.first.identity.kind != 'epub-location')
        rows,
  ]);

  Iterable<ReadingDataVersion> get selected => _rows.values.map(_select);

  ReadingDataVersion? selectedFor(String identityKey) {
    final rows = _rows[identityKey];
    return rows == null ? null : _select(rows);
  }

  factory ReadingDataVersions.bootstrap(Iterable<ReadingDataValue> values) {
    final rows = <String, List<ReadingDataVersion>>{};
    for (final entry in values) {
      final digest = sha256.convert(utf8.encode(_canonical(entry.value)));
      rows[entry.identity.key] = [
        ReadingDataVersion(
          identity: entry.identity,
          clock: {'legacy-$digest': 1},
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          value: entry.value,
        ),
      ];
    }
    return ReadingDataVersions._(generateUuidV4(), rows);
  }

  factory ReadingDataVersions.fromJson(Object? value) {
    if (value is! Map ||
        value.length != 3 ||
        value['version'] != 1 ||
        value['deviceId'] is! String ||
        !_device.hasMatch(value['deviceId'] as String)) {
      throw const FormatException('Unknown local reading sync data');
    }
    final rows = decodeRows(value['records']);
    return ReadingDataVersions._(value['deviceId'] as String, {}).merge(rows);
  }

  static List<ReadingDataVersion> decodeRows(Object? value) {
    if (value is! List || value.length > maximumRecords) {
      throw const FormatException('Reading data record limit exceeded');
    }
    // Bound serialized data before recursively copying any record contents.
    if (utf8.encode(jsonEncode(value)).length > maximumBytes) {
      throw const FormatException('Reading data size limit exceeded');
    }
    return [for (final row in value) ReadingDataVersion.fromJson(row)];
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'deviceId': deviceId,
    'records': [for (final row in versions) row.toJson()],
  };

  /// The visible note/bookmark already lives in this same atomic local file.
  /// Refer to it by digest instead of serializing every long excerpt twice.
  /// Alternate conflict contents and tombstones remain self-contained.
  Map<String, Object?> toLocalJson(Iterable<ReadingDataValue> values) {
    final materialized = {
      for (final entry in values) entry.identity.key: entry.value,
    };
    return {
      'version': 1,
      'deviceId': deviceId,
      'records': [
        for (final row in versions)
          if (!row.deleted &&
              _canonical(materialized[row.identity.key]) == row.contentKey)
            {
              'identity': row.identity.toJson(),
              'clock': row.clock,
              'updatedAt': row.updatedAt.toUtc().toIso8601String(),
              'valueRef': sha256
                  .convert(utf8.encode(row.contentKey))
                  .toString(),
            }
          else
            row.toJson(),
      ],
    };
  }

  factory ReadingDataVersions.fromLocalJson(
    Object? raw,
    Iterable<ReadingDataValue> values,
  ) {
    if (raw is! Map ||
        raw['records'] is! List ||
        (raw['records'] as List).length > maximumRecords) {
      throw const FormatException('Invalid local reading sync data');
    }
    final materialized = {
      for (final entry in values) entry.identity.key: entry.value,
    };
    final rows = <Object?>[];
    for (final row in raw['records'] as List) {
      if (row is Map && row.containsKey('valueRef')) {
        if (row.length != 4 || row['valueRef'] is! String) {
          throw const FormatException('Invalid local reading data reference');
        }
        final identity = ReadingDataIdentity.fromJson(row['identity']);
        final payload = materialized[identity.key];
        if (payload == null ||
            sha256.convert(utf8.encode(_canonical(payload))).toString() !=
                row['valueRef']) {
          throw const FormatException('Local reading data reference mismatch');
        }
        rows.add({
          'identity': identity.toJson(),
          'clock': row['clock'],
          'updatedAt': row['updatedAt'],
          'value': payload,
        });
      } else {
        rows.add(row);
      }
    }
    return ReadingDataVersions.fromJson({...raw, 'records': rows});
  }

  /// Records local edits against the last materialized state. Unchanged data
  /// does not acquire a new revision merely because it was read or synced.
  ReadingDataVersions capture(Iterable<ReadingDataValue> values, DateTime now) {
    final incoming = {for (final entry in values) entry.identity.key: entry};
    final next = {..._rows};
    var changed = false;
    for (final key in {..._rows.keys, ...incoming.keys}) {
      final current = _rows[key];
      final fresh = incoming[key];
      final old = current == null ? null : _select(current);
      if (_canonical(fresh?.value) == _canonical(old?.value)) continue;
      changed = true;
      final identity = fresh?.identity ?? old!.identity;
      if (identity.kind == 'epub-location' && fresh == null) {
        // Evictable viewport history is not a user deletion and needs no
        // permanent tombstone. Bookmarks and text notes always retain theirs.
        next.remove(key);
        continue;
      }
      next[key] = [_edit(identity, current ?? const [], fresh?.value, now)];
    }
    return changed ? _checked(next) : this;
  }

  /// A location edit cannot change bookmarks or their deletion markers.
  /// Charge the new revision against the same bounds as a full commit.
  ReadingDataVersions recordLocation(
    ReadingDataIdentity identity,
    Map<String, Object?> value,
    DateTime now, {
    ReadingDataIdentity? evicted,
  }) {
    final key = identity.key;
    final prior = _rows[key] ?? const <ReadingDataVersion>[];
    final replacement = _edit(identity, prior, value, now);
    final next = {..._rows};
    final removed = evicted == null ? null : next.remove(evicted.key);
    final deducted = _measure([prior, ?removed]);
    final usage = _usage;
    final count = usage.count - deducted.count + 1;
    final bytes = usage.bytes - deducted.bytes + replacement.storedBytes;
    _requireBudget(count, bytes);
    next[key] = List.unmodifiable([replacement]);
    return ReadingDataVersions._incremental(deviceId, Map.unmodifiable(next), (
      count: count,
      bytes: bytes,
    ));
  }

  /// Compose previously committed position changes with their EPUB snapshot.
  /// The saved clock is reused without manufacturing another edit on startup.
  ReadingDataVersions restoreLocations(
    Map<String, ReadingDataVersion?> changes,
  ) {
    final next = {..._rows};
    for (final entry in changes.entries) {
      final row = entry.value;
      if (row == null) {
        next.remove(entry.key);
      } else {
        next[entry.key] = [row];
      }
    }
    return _checked(next);
  }

  ReadingDataVersions merge(Iterable<ReadingDataVersion> incoming) {
    final next = {
      for (final entry in _rows.entries) entry.key: [...entry.value],
    };
    var count = next.values.fold<int>(0, (sum, rows) => sum + rows.length);
    for (final row in incoming) {
      final rows = next.putIfAbsent(row.identity.key, () => []);
      // A device counter must describe one immutable edit. Reject inconsistent
      // copies before any owner can commit a partially decoded manifest.
      for (final old in rows) {
        if (old.revisionKey == row.revisionKey && old.key != row.key) {
          throw const FormatException('Conflicting reading data clock');
        }
      }
      if (rows.any((old) => old.key == row.key)) continue;
      final previousCount = rows.length;
      rows.add(row);
      final reduced = _reduce(rows);
      if (reduced.length > maximumVersionsPerRecord) {
        throw FormatException(tr('阅读资料冲突版本过多，请先处理已有冲突。'));
      }
      count += reduced.length - previousCount;
      if (count > maximumRecords) {
        throw const FormatException('Reading data record limit exceeded');
      }
      next[row.identity.key] = reduced;
    }
    return _checked(next);
  }

  /// Explicit restoration starts a new writer incarnation. Keeping old clocks
  /// preserves causal evidence without reusing counters from a rolled-back file.
  ReadingDataVersions rotatedForRestore() =>
      ReadingDataVersions._(generateUuidV4(), _rows);

  ReadingDataVersions resolve(
    String identityKey,
    String selectedKey,
    DateTime now,
  ) {
    final rows = _rows[identityKey];
    final choice = rows?.where((row) => row.key == selectedKey).firstOrNull;
    if (rows == null || choice == null || rows.length < 2) {
      throw StateError(tr('阅读资料已更新，请重新检查冲突。'));
    }
    return _checked({
      ..._rows,
      identityKey: [_edit(choice.identity, rows, choice.value, now)],
    });
  }

  /// Drop only disposable locations to keep the existing document budget.
  ReadingDataVersions retainLocations(Set<String> identityKeys) => _checked({
    for (final entry in _rows.entries)
      if (entry.value.first.identity.kind != 'epub-location' ||
          identityKeys.contains(entry.key))
        entry.key: entry.value,
  });

  ReadingDataVersion _edit(
    ReadingDataIdentity identity,
    List<ReadingDataVersion> previous,
    Map<String, Object?>? value,
    DateTime now,
  ) {
    final clock = _joinClock(previous);
    clock[deviceId] = (clock[deviceId] ?? 0) + 1;
    if (clock.length > 64 || clock[deviceId]! >= 9007199254740991) {
      throw FormatException(tr('阅读资料的设备修订过多，未覆盖原有内容。'));
    }
    var timestamp = now.toUtc();
    for (final row in previous) {
      if (!timestamp.isAfter(row.updatedAt)) {
        timestamp = row.updatedAt.add(const Duration(microseconds: 1));
      }
    }
    return ReadingDataVersion(
      identity: identity,
      clock: clock,
      updatedAt: timestamp,
      value: value,
    );
  }

  static ({int count, int bytes}) _measure(
    Iterable<List<ReadingDataVersion>> groups,
  ) {
    var count = 0;
    var bytes = 0;
    for (final entries in groups) {
      if (entries.length > maximumVersionsPerRecord) {
        throw FormatException(tr('阅读资料冲突版本过多，请先处理已有冲突。'));
      }
      for (final row in entries) {
        count++;
        bytes += row.storedBytes;
      }
    }
    return (count: count, bytes: bytes);
  }

  static void _requireBudget(int count, int bytes) {
    if (count > maximumRecords || bytes > maximumBytes) {
      throw FormatException(tr('阅读资料同步记录超过上限，未删除已有内容。'));
    }
  }

  ReadingDataVersions _checked(Map<String, List<ReadingDataVersion>> rows) {
    final usage = _measure(rows.values);
    _requireBudget(usage.count, usage.bytes);
    return ReadingDataVersions._(deviceId, rows).._knownUsage = usage;
  }
}

List<ReadingDataVersion> _reduce(List<ReadingDataVersion> rows) {
  // Keep independent clocks even when their contents happen to match. Creating
  // a synthetic joined clock here can dominate a third branch that neither
  // original edit observed, making the result depend on peer iteration order.
  // Only an actual local edit or explicit conflict choice joins observations.
  final result = rows
      .where(
        (row) => !rows.any(
          (other) =>
              !identical(row, other) && _dominates(other.clock, row.clock),
        ),
      )
      .toList();
  result.sort((a, b) => a.key.compareTo(b.key));
  return result;
}

bool _dominates(Map<String, int> a, Map<String, int> b) =>
    b.entries.every((entry) => (a[entry.key] ?? 0) >= entry.value) &&
    a.entries.any((entry) => entry.value > (b[entry.key] ?? 0));

Map<String, int> _joinClock(Iterable<ReadingDataVersion> rows) {
  final result = <String, int>{};
  for (final row in rows) {
    for (final entry in row.clock.entries) {
      if (entry.value > (result[entry.key] ?? 0)) {
        result[entry.key] = entry.value;
      }
    }
  }
  return result;
}

ReadingDataVersion _select(List<ReadingDataVersion> rows) =>
    (rows.toList()..sort((a, b) {
          // A concurrent edit is retained for explicit recovery, but cannot make
          // a deleted bookmark or note reappear on an unattended sync.
          if (a.deleted != b.deleted) return a.deleted ? -1 : 1;
          final time = b.updatedAt.compareTo(a.updatedAt);
          return time == 0 ? a.key.compareTo(b.key) : time;
        }))
        .first;

final _device = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _actor = RegExp(
  r'^(?:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|legacy-[0-9a-f]{64})$',
);

String _canonical(Object? value) {
  Object? ordered(Object? item) {
    if (item is Map) {
      final keys = item.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: ordered(item[key])};
    }
    if (item is List) return [for (final child in item) ordered(child)];
    return item;
  }

  return jsonEncode(ordered(value));
}

/// Deterministic content comparison independent of JSON object field order.
String readingDataCanonical(Object? value) => _canonical(value);

Object? _freezeJson(Object? value) {
  if (value is Map) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries)
        entry.key as String: _freezeJson(entry.value),
    });
  }
  if (value is List) return List<Object?>.unmodifiable(value.map(_freezeJson));
  return value;
}
