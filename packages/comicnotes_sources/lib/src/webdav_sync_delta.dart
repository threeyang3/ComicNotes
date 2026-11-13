part of 'webdav_storage_source.dart';

const _maximumDeltaOperations = 2048;
const _maximumDeltaPath = 32;

/// A bounded delta over the exact published JSON, independent of the
/// application's merge model. A different object key order needs replacement.
List<List<Object?>>? _makeSyncDelta(Uint8List base, Uint8List current) {
  final operations = <List<Object?>>[];
  void add(List<Object?> operation) {
    if (operations.length >= _maximumDeltaOperations) {
      throw const FormatException('Sync delta is too large');
    }
    operations.add(operation);
  }

  void compare(Object? previous, Object? next, List<Object> path) {
    if (_sameJsonValue(previous, next)) return;
    if (path.length < _maximumDeltaPath) {
      if (previous is Map<String, Object?> &&
          next is Map<String, Object?> &&
          _sameJsonKeys(previous, next)) {
        for (final key in previous.keys) {
          compare(previous[key], next[key], [...path, key]);
        }
        return;
      }
      if (previous is List<Object?> && next is List<Object?>) {
        if (previous.length == next.length) {
          for (var i = 0; i < previous.length; i++) {
            compare(previous[i], next[i], [...path, i]);
          }
        } else {
          var start = 0;
          final common = math.min(previous.length, next.length);
          while (start < common &&
              _sameJsonValue(previous[start], next[start])) {
            start++;
          }
          var end = 0;
          while (end < common - start &&
              _sameJsonValue(
                previous[previous.length - end - 1],
                next[next.length - end - 1],
              )) {
            end++;
          }
          add([
            'splice',
            path,
            start,
            previous.length - end - start,
            next.sublist(start, next.length - end),
          ]);
        }
        return;
      }
    }
    add(['set', path, next]);
  }

  try {
    compare(
      jsonDecode(utf8.decode(base)),
      jsonDecode(utf8.decode(current)),
      [],
    );
    return operations;
  } on FormatException {
    return null;
  }
}

bool _sameJsonKeys(Map<String, Object?> a, Map<String, Object?> b) {
  if (a.length != b.length) return false;
  final keys = b.keys.iterator;
  return a.keys.every((key) => keys.moveNext() && keys.current == key);
}

bool _sameJsonValue(Object? a, Object? b) {
  if (a is Map<String, Object?> && b is Map<String, Object?>) {
    return _sameJsonKeys(a, b) &&
        a.entries.every((entry) => _sameJsonValue(entry.value, b[entry.key]));
  }
  if (a is List<Object?> && b is List<Object?>) {
    return a.length == b.length &&
        a.indexed.every((item) => _sameJsonValue(item.$2, b[item.$1]));
  }
  return a.runtimeType == b.runtimeType && a == b;
}

Uint8List _applySyncDelta(Uint8List bytes, List<Object?> operations) {
  if (operations.length > _maximumDeltaOperations) throw _invalidDelta;
  Object? root = jsonDecode(utf8.decode(bytes));

  Object? get(Object? node, Object? key) => switch ((node, key)) {
    (final Map<String, Object?> m, final String k) when m.containsKey(k) =>
      m[k],
    (final List<Object?> l, final int i) when i >= 0 && i < l.length => l[i],
    _ => throw _invalidDelta,
  };

  Object? at(List<Object?> path) => path.fold<Object?>(root, get);

  for (final operation in operations) {
    switch (operation) {
      case ['set', final List<Object?> path, final value]
          when path.length <= _maximumDeltaPath:
        if (path.isEmpty) {
          root = value;
        } else {
          final parent = at(path.sublist(0, path.length - 1));
          final key = path.last;
          get(parent, key); // Require an existing entry.
          switch ((parent, key)) {
            case (final Map<String, Object?> m, final String k):
              m[k] = value;
            case (final List<Object?> l, final int i):
              l[i] = value;
            default:
              throw _invalidDelta;
          }
        }
      case [
            'splice',
            final List<Object?> path,
            final int start,
            final int count,
            final List<Object?> insertion,
          ]
          when path.length <= _maximumDeltaPath && start >= 0 && count >= 0:
        final list = at(path);
        if (list is! List<Object?> ||
            start > list.length ||
            count > list.length - start) {
          throw _invalidDelta;
        }
        list.replaceRange(start, start + count, insertion);
      default:
        throw _invalidDelta;
    }
  }
  return Uint8List.fromList(utf8.encode(jsonEncode(root)));
}

const _invalidDelta = FormatException('Invalid incremental sync manifest');

typedef _DeltaHead = ({String base, String digest, List<Object?> operations});

_DeltaHead _decodeDeltaHead(Uint8List bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value
      case final Map<String, Object?> map &&
          {
            'version': 1,
            'base': final String base,
            'digest': final String digest,
            'operations': final List<Object?> operations,
          }
      when map.length == 4 &&
          WebDavSyncStorage._imageHash.hasMatch(base) &&
          WebDavSyncStorage._imageHash.hasMatch(digest) &&
          operations.length <= _maximumDeltaOperations &&
          (operations.isEmpty == (base == digest))) {
    return (base: base, digest: digest, operations: operations);
  }
  throw _invalidDelta;
}
