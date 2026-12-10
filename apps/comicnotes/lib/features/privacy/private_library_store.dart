import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef PrivateLibraryCredentials = ({
  String pinVerifier,
  String recoveryVerifier,
});

/// Device-local copy of the synced privacy state. The app owns unlock sessions.
final class PrivateLibraryStore extends ChangeNotifier {
  PrivateLibraryStore({this.file}) {
    final path = file;
    if (path == null) return;
    try {
      final type = FileSystemEntity.typeSync(path.path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        if (path.parent.existsSync() &&
            path.parent
                .listSync(followLinks: false)
                .any((entry) => entry.path == path.path)) {
          throw const FormatException('Unreadable privacy state');
        }
        return;
      }
      if (type != FileSystemEntityType.file ||
          path.lengthSync() > _maximumBytes) {
        throw const FormatException('Invalid local privacy file');
      }
      final raw = jsonDecode(path.readAsStringSync());
      if (raw case {'device': final String device, 'state': final Object state}
          when _deviceId.hasMatch(device) &&
              (raw.length == 2 ||
                  raw.length == 3 && raw.containsKey('aliases'))) {
        _state = PrivateLibrarySnapshot._decode(state);
        _aliases = _readAliases(raw['aliases']);
        _hiddenSeriesIds = _projectHidden(_state, _aliases);
        _device = device;
      } else {
        throw const FormatException('Invalid local privacy state');
      }
    } on FormatException {
      _unavailable = true;
    } on FileSystemException {
      _unavailable = true;
    }
  }

  static const fileName = 'private-library.json';

  final File? file;
  String _device = generateUuidV4();
  PrivateLibrarySnapshot _state = PrivateLibrarySnapshot._(const [], const {});
  Map<SeriesId, Set<SeriesId>> _aliases = const {};
  Set<SeriesId> _hiddenSeriesIds = const {};
  bool _unavailable = false;
  int _localRevision = 0;

  bool get unavailable => _unavailable;
  int get localRevision => _localRevision;
  Set<SeriesId> get hiddenSeriesIds => _hiddenSeriesIds;
  PrivateLibraryCredentials? get credentials => _state.credentials;

  PrivateLibrarySnapshot get snapshot {
    _requireAvailable();
    return _state;
  }

  void saveCredentials({
    required String pinVerifier,
    required String recoveryVerifier,
  }) {
    _requireAvailable();
    final next = _readCredentials([pinVerifier, recoveryVerifier]);
    if (_state._credentials.length == 1 && credentials == next) return;
    _commit(
      PrivateLibrarySnapshot._([
        _Revision(_nextClock(_state._credentials, _device), next),
      ], _state._series),
      local: true,
    );
  }

  void setHidden(SeriesId id, bool hidden) {
    _requireAvailable();
    _readSeriesId(id.value);
    if (credentials == null) throw StateError(tr('隐私空间尚未设置 PIN。'));
    final series = {..._state._series};
    var changed = false;
    for (final member in _aliases[id] ?? {id}) {
      final previous = series[member] ?? const [];
      if (previous.isEmpty && !hidden ||
          previous.length == 1 && previous.single.value == hidden) {
        continue;
      }
      series[member] = [_Revision(_nextClock(previous, _device), hidden)];
      changed = true;
    }
    if (changed) {
      _commit(
        PrivateLibrarySnapshot._(_state._credentials, series),
        local: true,
      );
    }
  }

  void merge(PrivateLibraryStore source) =>
      _merge([source.snapshot], _aliasLinks(source._aliases));

  void mergeSnapshots(Iterable<PrivateLibrarySnapshot> snapshots) =>
      _merge(snapshots, const []);

  /// Only library sync supplies proven identities from accepted documents.
  /// Persist the local projection so a restart before the next sync is safe.
  void linkVerifiedSeries(Iterable<(SeriesId, SeriesId)> links) =>
      _merge(const [], links);

  void _merge(
    Iterable<PrivateLibrarySnapshot> snapshots,
    Iterable<(SeriesId, SeriesId)> links,
  ) {
    _requireAvailable();
    var next = _state;
    for (final incoming in snapshots) {
      next = next._merge(incoming);
    }
    final aliases = _mergeAliases(_aliases, links);
    if (next._encoded != _state._encoded || !identical(aliases, _aliases)) {
      _commit(next, local: false, aliases: aliases);
    }
  }

  void _requireAvailable() {
    if (unavailable) throw StateError(tr('本机隐私空间资料无法读取。'));
  }

  void _commit(
    PrivateLibrarySnapshot next, {
    required bool local,
    Map<SeriesId, Set<SeriesId>>? aliases,
  }) {
    final target = file;
    if (next._series.length > _maximumSeries) {
      throw const FormatException('Too many privacy series records');
    }
    final nextAliases = aliases ?? _aliases;
    final state = jsonEncode({
      'device': _device,
      'state': next._toJson(),
      if (nextAliases.isNotEmpty)
        'aliases': [
          for (final (first, second) in _aliasLinks(nextAliases))
            [first.value, second.value],
        ],
    });
    if (utf8.encode(state).length > _maximumBytes) {
      throw FormatException(tr('隐私空间同步资料过大。'));
    }
    if (target != null) {
      final stage = target.parent.createTempSync('.manjian-private-library-');
      try {
        final pending = File.fromUri(stage.uri.resolve(fileName));
        pending.writeAsStringSync(state, flush: true);
        pending.renameSync(target.path);
      } finally {
        try {
          stage.deleteSync(recursive: true);
        } on FileSystemException {
          // A leftover staging directory cannot undo the committed rename.
        }
      }
    }
    _state = next;
    _aliases = nextAliases;
    _hiddenSeriesIds = _projectHidden(next, nextAliases);
    if (local) _localRevision++;
    notifyListeners();
  }
}

Map<SeriesId, Set<SeriesId>> _readAliases(Object? raw) {
  if (raw == null) return const {};
  if (raw is! List<Object?> || raw.length > _maximumSeries) {
    throw const FormatException('Invalid private series aliases');
  }
  return _mergeAliases(const {}, [
    for (final row in raw)
      if (row case [final String first, final String second])
        (_readSeriesId(first), _readSeriesId(second))
      else
        throw const FormatException('Invalid private series alias'),
  ]);
}

Map<SeriesId, Set<SeriesId>> _mergeAliases(
  Map<SeriesId, Set<SeriesId>> original,
  Iterable<(SeriesId, SeriesId)> links,
) {
  Map<SeriesId, Set<SeriesId>>? updated;
  for (final (first, second) in links) {
    if (first == second) continue;
    _readSeriesId(first.value);
    _readSeriesId(second.value);
    final current = updated ?? original;
    final firstGroup = current[first] ?? {first};
    if (firstGroup.contains(second)) continue;
    final group = {...firstGroup, ...?current[second], second};
    final next = updated ??= {...original};
    for (final id in group) {
      next[id] = group;
    }
  }
  if ((updated?.length ?? 0) > _maximumSeries) {
    throw const FormatException('Too many private series aliases');
  }
  return updated ?? original;
}

Iterable<(SeriesId, SeriesId)> _aliasLinks(
  Map<SeriesId, Set<SeriesId>> groups,
) sync* {
  final remaining = groups.keys.toSet();
  while (remaining.isNotEmpty) {
    final group = groups[remaining.first]!;
    remaining.removeAll(group);
    final ordered = group.toList()..sort((a, b) => a.value.compareTo(b.value));
    for (final alias in ordered.skip(1)) {
      yield (ordered.first, alias);
    }
  }
}

Set<SeriesId> _projectHidden(
  PrivateLibrarySnapshot snapshot,
  Map<SeriesId, Set<SeriesId>> groups,
) => Set.unmodifiable({
  for (final id in snapshot.hiddenSeriesIds) ...groups[id] ?? {id},
});

/// The sync representation carries verifiers and series decisions. It leaves
/// out device-local state and keeps reveal decisions to prevent stale replay.
final class PrivateLibrarySnapshot {
  PrivateLibrarySnapshot._(this._credentials, this._series);

  final List<_Revision<PrivateLibraryCredentials>> _credentials;
  final Map<SeriesId, List<_Revision<bool>>> _series;

  bool get isEmpty => _credentials.isEmpty;
  PrivateLibraryCredentials? get credentials => _credentials.lastOrNull?.value;
  late final Set<SeriesId> hiddenSeriesIds = Set.unmodifiable({
    for (final entry in _series.entries)
      if (entry.value.any((revision) => revision.value)) entry.key,
  });

  late final String _encoded = jsonEncode(_toJson());
  Uint8List encode() => utf8.encode(_encoded);

  factory PrivateLibrarySnapshot.decode(Uint8List bytes) {
    if (bytes.length > _maximumBytes) {
      throw const FormatException('Privacy sync snapshot too large');
    }
    return PrivateLibrarySnapshot._decode(jsonDecode(utf8.decode(bytes)));
  }

  factory PrivateLibrarySnapshot._decode(Object? raw) {
    if (raw case {
      'format': 'manjian-private-library',
      'version': 1,
      'credentials': final List<Object?> credentials,
      'series': final Map<String, Object?> series,
    } when raw.length == 4 && series.length <= _maximumSeries) {
      if (credentials.isEmpty && series.isNotEmpty) {
        throw const FormatException('Missing privacy credentials');
      }
      return PrivateLibrarySnapshot._(
        _readHeads(credentials, _readCredentials),
        {
          for (final entry in series.entries)
            _readSeriesId(entry.key): _readHeads(
              entry.value,
              _readHidden,
              allowEmpty: false,
            ),
        },
      );
    }
    throw const FormatException('Invalid privacy sync snapshot');
  }

  PrivateLibrarySnapshot _merge(PrivateLibrarySnapshot incoming) {
    final series = {..._series};
    for (final entry in incoming._series.entries) {
      series.update(
        entry.key,
        (old) => _mergeHeads(old, entry.value),
        ifAbsent: () => entry.value,
      );
    }
    if (series.length > _maximumSeries) {
      throw const FormatException('Too many privacy series records');
    }
    return PrivateLibrarySnapshot._(
      _mergeHeads(_credentials, incoming._credentials),
      series,
    );
  }

  Map<String, Object?> _toJson() => {
    'format': 'manjian-private-library',
    'version': 1,
    'credentials': [
      for (final revision in _credentials)
        [
          revision.clock,
          [revision.value.pinVerifier, revision.value.recoveryVerifier],
        ],
    ],
    'series': {
      for (final id
          in _series.keys.toList()..sort((a, b) => a.value.compareTo(b.value)))
        id.value: [
          for (final revision in _series[id]!) [revision.clock, revision.value],
        ],
    },
  };
}

final class _Revision<T> {
  _Revision(this.clock, this.value);

  final Map<String, int> clock;
  final T value;
  late final String clockKey = jsonEncode(clock);

  bool observes(_Revision<T> other) => other.clock.entries.every(
    (entry) => (clock[entry.key] ?? 0) >= entry.value,
  );
}

const _maximumBytes = 8 * 1024 * 1024;
const _maximumSeries = 20000;
const _maximumDevices = 64;
const _maximumRevision = 9007199254740991;
final _deviceId = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);
final _invalidSeriesCharacters = RegExp(r'[\x00-\x1f\x7f]');
final _verifier = RegExp(r'^pbkdf2-sha256-v1:[a-f0-9]{32}:[a-f0-9]{64}$');

SeriesId _readSeriesId(String id) {
  if (id.isEmpty || id.length > 4096 || _invalidSeriesCharacters.hasMatch(id)) {
    throw const FormatException('Invalid private series identity');
  }
  return SeriesId(id);
}

PrivateLibraryCredentials _readCredentials(Object? raw) {
  if (raw case [
    final String pin,
    final String recovery,
  ] when _verifier.hasMatch(pin) && _verifier.hasMatch(recovery)) {
    return (pinVerifier: pin, recoveryVerifier: recovery);
  }
  throw const FormatException('Invalid privacy credentials');
}

bool _readHidden(Object? raw) {
  if (raw is bool) return raw;
  throw const FormatException('Invalid series visibility');
}

List<_Revision<T>> _readHeads<T>(
  Object? raw,
  T Function(Object?) read, {
  bool allowEmpty = true,
}) {
  if (raw is! List<Object?> ||
      !allowEmpty && raw.isEmpty ||
      raw.length > _maximumDevices) {
    throw const FormatException('Invalid privacy revisions');
  }
  return _mergeHeads([], [
    for (final revision in raw)
      if (revision case [final Map<String, Object?> clock, final Object value])
        _Revision(_readClock(clock), read(value))
      else
        throw const FormatException('Invalid privacy revision'),
  ]);
}

Map<String, int> _readClock(Map<String, Object?> raw) {
  if (raw.isEmpty || raw.length > _maximumDevices) {
    throw const FormatException('Invalid privacy revision clock');
  }
  return {
    for (final device in raw.keys.toList()..sort())
      device: switch (raw[device]) {
        final int counter
            when _deviceId.hasMatch(device) &&
                counter > 0 &&
                counter < _maximumRevision =>
          counter,
        _ => throw const FormatException('Invalid privacy revision clock'),
      },
  };
}

Map<String, int> _nextClock<T>(List<_Revision<T>> versions, String device) {
  final clock = <String, int>{};
  for (final revision in versions) {
    for (final entry in revision.clock.entries) {
      if ((clock[entry.key] ?? 0) < entry.value) clock[entry.key] = entry.value;
    }
  }
  clock[device] = (clock[device] ?? 0) + 1;
  return _readClock(clock);
}

List<_Revision<T>> _mergeHeads<T>(
  List<_Revision<T>> local,
  List<_Revision<T>> incoming,
) {
  final byClock = <String, _Revision<T>>{};
  for (final revision in [...local, ...incoming]) {
    if (byClock.putIfAbsent(revision.clockKey, () => revision).value !=
        revision.value) {
      throw const FormatException('Conflicting privacy revision');
    }
  }
  final heads = [
    for (final candidate in byClock.values)
      if (!byClock.values.any(
        (other) => !identical(other, candidate) && other.observes(candidate),
      ))
        candidate,
  ]..sort((a, b) => a.clockKey.compareTo(b.clockKey));
  if (heads.length > _maximumDevices) {
    throw const FormatException('Too many concurrent privacy revisions');
  }
  return heads;
}
