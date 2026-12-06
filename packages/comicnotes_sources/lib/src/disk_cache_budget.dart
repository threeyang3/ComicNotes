import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Shared logical-byte budget for disposable files in one app isolate.
/// All writers reserve the temporary file's full size before they write.
final class DiskCacheBudget {
  DiskCacheBudget({
    required Directory directory,
    required Iterable<String> cacheDirectories,
    required int maxBytes,
  }) : _root = p.normalize(p.absolute(directory.path)),
       _names = Set.of(cacheDirectories),
       _maxBytes = maxBytes;

  final String _root;
  final Set<String> _names;
  final _entries = <String, _CacheFile>{};
  final _readers = <String, int>{};
  Future<void> _operations = Future.value();
  int _maxBytes, _reserved = 0, _bytes = 0, _pendingOperations = 0;
  bool _initialized = false;

  bool retains(File file) => !_initialized || _entries.containsKey(_path(file));

  Future<void> setLimit(int maxBytes) {
    assert(maxBytes >= 0);
    _maxBytes = maxBytes;
    return trim();
  }

  Future<void> trim() => _serialize(() async {
    if (await _initialize()) await _evict();
  });

  /// Reuse recovered metadata for a cache with its own entry limit.
  /// Results are in eviction order and omit files removed by the shared budget.
  Future<List<({File file, int bytes, DateTime touched})>?> filesIn(
    Directory directory,
  ) => _serialize(() async {
    final path = _path(directory);
    if (!await _initialize() || !await _safeParent(path)) return null;
    await _evict();
    return [
      for (final MapEntry(key: file, :value) in _entries.entries)
        if (p.dirname(file) == path)
          (file: File(file), bytes: value.bytes, touched: value.touched),
    ];
  });

  Future<void Function()?> protect(File file) {
    if (_initialized && _pendingOperations == 0) {
      final path = _path(file);
      final entry = _entries[path];
      if (entry == null) return Future.value();
      final now = DateTime.now();
      if (now.difference(entry.persisted) <= const Duration(minutes: 1)) {
        _entries.remove(path);
        _entries[path] = entry;
        entry.touched = now;
        return Future.value(_retain(path));
      }
    }
    return _serialize(() async {
      if (!await _initialize()) return null;
      final path = _path(file);
      final entry = _entries.remove(path);
      if (entry == null) return null;
      _entries[path] = entry;
      final now = DateTime.now();
      entry.touched = now;
      if (now.difference(entry.persisted) > const Duration(minutes: 1)) {
        if (!await _safeParent(p.dirname(path)) ||
            await FileSystemEntity.type(path, followLinks: false) !=
                FileSystemEntityType.file) {
          _forget(path);
          return null;
        }
        entry.persisted = now;
        try {
          await file.setLastModified(now);
        } on FileSystemException {}
      }
      return _retain(path);
    });
  }

  void Function() _retain(String path) {
    _readers[path] = (_readers[path] ?? 0) + 1;
    var released = false;
    return () {
      if (released) return;
      released = true;
      final readers = _readers[path] ?? 0;
      if (readers <= 1) {
        _readers.remove(path);
      } else {
        _readers[path] = readers - 1;
      }
      if (_overLimit(0)) unawaited(trim());
    };
  }

  Future<DiskCacheReservation?> reserve(Directory parent, int bytes) =>
      _serialize(() async {
        if (bytes <= 0 || (_maxBytes > 0 && bytes > _maxBytes)) return null;
        if (!await _initialize() || !await _safeParent(_path(parent))) {
          return null;
        }
        if (_overLimit(bytes) && !_canFit(bytes)) return null;
        await _evict(bytes);
        if (_overLimit(bytes)) return null;
        _reserved += bytes;
        return DiskCacheReservation._(this, bytes);
      });

  /// Used by older cache-specific entry limits, using the same read leases.
  Future<bool> remove(File file) => _serialize(() async {
    if (!await _initialize()) return false;
    final path = _path(file);
    if (_readers.containsKey(path)) return false;
    if (!_entries.containsKey(path)) return true;
    return _delete(path);
  });

  /// Forgets files removed by the existing manual cleanup, which already
  /// prevents new and active readers/writers for this cache directory.
  Future<void> didClear(Directory directory) => _serialize(() async {
    final path = _path(directory);
    for (final file
        in _entries.keys.where((file) => p.isWithin(path, file)).toList()) {
      _forget(file);
    }
  });

  Future<T> _serialize<T>(Future<T> Function() operation) {
    _pendingOperations++;
    final task = _operations.then((_) => operation()).whenComplete(() {
      _pendingOperations--;
    });
    _operations = task.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return task;
  }

  static String _path(FileSystemEntity file) =>
      p.normalize(p.absolute(file.path));

  bool _ownedPath(String path) {
    if (!p.isWithin(_root, path)) return false;
    return _names.contains(p.split(p.relative(path, from: _root)).first);
  }

  Future<bool> _safeParent(String path) async {
    if (!_ownedPath(path)) return false;
    for (var current = path; current != _root; current = p.dirname(current)) {
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.notFound) {
        return false;
      }
    }
    return true;
  }

  Future<bool> _initialize() async {
    if (_initialized) return true;
    try {
      if (await FileSystemEntity.type(_root, followLinks: false) !=
          FileSystemEntityType.directory)
        return false;
      for (final name in _names) {
        final path = p.join(_root, name);
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.directory)
          continue;
        await for (final file in Directory(
          path,
        ).list(recursive: true, followLinks: false)) {
          if (file is! File) continue;
          final stat = await file.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          _record(_path(file), stat.size, stat.modified);
          final leaf = p.basename(file.path);
          if (leaf.startsWith('.part-') ||
              leaf.endsWith('.part') ||
              p
                  .split(p.relative(file.path, from: path))
                  .any((name) => name.startsWith('pending-'))) {
            await _delete(_path(file));
          }
        }
      }
      final byAge = _entries.entries.toList()
        ..sort((a, b) {
          final order = a.value.touched.compareTo(b.value.touched);
          return order == 0 ? a.key.compareTo(b.key) : order;
        });
      _entries
        ..clear()
        ..addEntries(byAge);
      _initialized = true;
      return true;
    } on FileSystemException {
      _entries.clear();
      _bytes = 0;
      return false;
    }
  }

  bool _overLimit(int incoming) =>
      _maxBytes > 0 && _bytes + _reserved + incoming > _maxBytes;

  bool _canFit(int incoming) {
    final protected = _readers.keys.fold(
      _reserved + incoming,
      (bytes, path) => bytes + (_entries[path]?.bytes ?? 0),
    );
    return protected <= _maxBytes;
  }

  Future<void> _evict([int incoming = 0]) async {
    if (!_overLimit(incoming)) return;
    for (final path in _entries.keys.toList(growable: false)) {
      if (!_overLimit(incoming)) break;
      if (!_readers.containsKey(path)) await _delete(path);
    }
  }

  Future<bool> _delete(String path) async {
    if (!await _safeParent(p.dirname(path))) return false;
    try {
      await File(path).delete();
    } on FileSystemException {
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        return false;
      }
    }
    _forget(path);
    return true;
  }

  void _forget(String path) => _bytes -= _entries.remove(path)?.bytes ?? 0;

  void _record(String path, int bytes, DateTime touched) {
    _forget(path);
    _entries[path] = _CacheFile(bytes, touched);
    _bytes += bytes;
  }
}

final class DiskCacheReservation {
  DiskCacheReservation._(this._budget, this._bytes);

  final DiskCacheBudget _budget;
  final int _bytes;
  Future<void Function()?>? _finished;

  /// Complete after publishing or removing staging. If removing the staging
  /// file failed, pass it so it remains accounted for and can be retried.
  Future<void Function()?> finish({
    File? published,
    File? staging,
    bool holdPublished = false,
  }) => _finished ??= _budget._serialize(() async {
    void Function()? release;
    for (final file in [published, staging].nonNulls) {
      try {
        final path = DiskCacheBudget._path(file);
        final stat = await file.stat();
        if (_budget._ownedPath(path) &&
            stat.type == FileSystemEntityType.file) {
          _budget._record(path, stat.size, DateTime.now());
          if (holdPublished && identical(file, published)) {
            release = _budget._retain(path);
          }
        }
      } on FileSystemException {}
    }
    _budget._reserved -= _bytes;
    await _budget._evict();
    return release;
  });
}

final class _CacheFile {
  _CacheFile(this.bytes, this.touched) : persisted = touched;

  final int bytes;
  DateTime touched, persisted;
}
