import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A bounded, disposable disk cache of bytes already requested by a reader.
///
/// Callers must provide a freshly checked, strong content revision. A stable
/// file locator alone, size/mtime, and a signed download URL are not revisions.
/// One instance owns one directory in the app's isolate. The optional activity
/// callbacks coordinate with the app's cache-cleanup UI.
final class PersistentRangeCache {
  PersistentRangeCache(
    this.directory, {
    this.maxBytes = 128 * 1024 * 1024,
    this.maxEntries = 4096,
    this.maxPendingBytes = 4 * 1024 * 1024,
    this.acquire,
    this.generation,
    this.onReadSummary,
  }) {
    if (maxBytes <= 32 || maxEntries <= 0 || maxPendingBytes <= 0) {
      throw ArgumentError('Cache limits must be positive and hold a block');
    }
  }

  final Directory directory;
  final int maxBytes, maxEntries, maxPendingBytes;
  final Future<void Function()> Function()? acquire;
  final int Function()? generation;
  final void Function(RangeCacheReadSummary)? onReadSummary;
  final LinkedHashMap<String, _DiskBlock> _entries = LinkedHashMap();
  Future<void>? _initializing;
  Future<void> _writes = Future.value();
  int? _generation;
  int _bytes = 0, _pendingBytes = 0, _temporaryId = 0;
  bool _ready = false;

  static final _blockName = RegExp(r'^[a-f0-9]{64}\.[0-9]+\.block$');

  /// Includes representation, version, known size and block layout in the key.
  /// Use an unknown size only with a content digest as the revision. Only this
  /// key and block numbers reach disk.
  Future<PersistentRangeCacheSession> open({
    required String identity,
    required String revision,
    required int? length,
    required int blockSize,
  }) async {
    if (revision.isEmpty || (length != null && length < 0) || blockSize <= 0) {
      throw ArgumentError('A versioned cache requires a valid source');
    }
    final release = await acquire?.call() ?? () {};
    try {
      final current = generation?.call() ?? 0;
      if (_generation != current) {
        _entries.clear();
        _bytes = 0;
        _ready = false;
        _generation = current;
      }
      await _initialize();
      final key = sha256
          .convert(
            utf8.encode(
              jsonEncode([
                'remote-range-v1',
                identity,
                revision,
                length,
                blockSize,
              ]),
            ),
          )
          .toString();
      return PersistentRangeCacheSession._(this, key, release);
    } catch (_) {
      release();
      rethrow;
    }
  }

  Future<void> _initialize() async {
    if (_ready) return;
    final pending = _initializing;
    if (pending != null) return pending;
    final task = _loadIndex();
    _initializing = task;
    try {
      await task;
    } finally {
      if (identical(_initializing, task)) _initializing = null;
    }
  }

  Future<void> _loadIndex() async {
    try {
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        await directory.create(recursive: true);
      } else if (type != FileSystemEntityType.directory) {
        return;
      }
      final found = <_DiskBlock>[];
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = p.basename(entry.path);
        if (name.startsWith('.part-')) {
          await _removeFile(entry);
          continue;
        }
        if (!_blockName.hasMatch(name)) continue;
        final stat = await entry.stat();
        if (stat.size <= 32 || stat.size > maxBytes) {
          await _removeFile(entry);
          continue;
        }
        found.add(_DiskBlock(name, stat.size, stat.modified));
      }
      found.sort((a, b) => a.touched.compareTo(b.touched));
      for (final entry in found) {
        _entries[entry.name] = entry;
        _bytes += entry.size;
      }
      await _evict(0, 0);
      _ready = true;
    } on FileSystemException {
      // A full/unavailable disk cannot make an otherwise readable comic fail.
      _entries.clear();
      _bytes = 0;
    }
  }

  Future<Uint8List?> _read(String key, int block, int? expectedLength) async {
    final name = '$key.$block.block';
    final entry = _entries.remove(name);
    if (entry == null) return null;
    _entries[name] = entry;
    final file = File(p.join(directory.path, name));
    try {
      if (expectedLength != null && entry.size != expectedLength + 32) {
        await _discard(name, entry);
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.length != entry.size) {
        await _discard(name, entry);
        return null;
      }
      final payload = Uint8List.sublistView(bytes, 32);
      final digest = sha256.convert(payload).bytes;
      for (var i = 0; i < 32; i++) {
        if (bytes[i] != digest[i]) {
          await _discard(name, entry);
          return null;
        }
      }
      final now = DateTime.now();
      if (now.difference(entry.touched) > const Duration(minutes: 1)) {
        entry.touched = now;
        // Persist approximate LRU order without writing a manifest per read.
        try {
          await file.setLastModified(now);
        } on FileSystemException {}
      }
      return payload;
    } on FileSystemException {
      await _discard(name, entry);
      return null;
    }
  }

  Future<void> _discard(String name, _DiskBlock expected) async {
    if (!identical(_entries[name], expected)) return;
    _entries.remove(name);
    _bytes -= expected.size;
    await _removeFile(File(p.join(directory.path, name)));
  }

  Future<void> _write(String key, int block, Uint8List bytes) {
    final size = bytes.length + 32;
    if (!_ready ||
        bytes.isEmpty ||
        size > maxBytes ||
        size + _pendingBytes > maxPendingBytes) {
      return Future.value();
    }
    _pendingBytes += size;
    final task = _writes.then((_) => _publish(key, block, bytes));
    // Every accepted write is owned by its session until close, and buffered
    // bytes stay bounded even when the network is faster than the disk.
    _writes = task.whenComplete(() => _pendingBytes -= size);
    return _writes;
  }

  Future<void> _publish(String key, int block, Uint8List bytes) async {
    final name = '$key.$block.block';
    if (_entries.containsKey(name)) return;
    final temporary = File(p.join(directory.path, '.part-${_temporaryId++}'));
    try {
      final size = bytes.length + 32;
      await _evict(size, 1);
      // If an eviction failed, respect the disk limit rather than admitting
      // another block and exceeding the configured budget.
      if (_bytes + size > maxBytes || _entries.length >= maxEntries) return;
      final output = await temporary.open(mode: FileMode.write);
      try {
        await output.writeFrom(sha256.convert(bytes).bytes);
        await output.writeFrom(bytes);
      } finally {
        await output.close();
      }
      await temporary.rename(p.join(directory.path, name));
      _entries[name] = _DiskBlock(name, size, DateTime.now());
      _bytes += size;
    } on FileSystemException {
      // Cache persistence is best effort. Incomplete files never become hits.
    } finally {
      await _removeFile(temporary);
    }
  }

  Future<void> _evict(int incomingBytes, int incomingEntries) async {
    if (_bytes + incomingBytes <= maxBytes &&
        _entries.length + incomingEntries <= maxEntries)
      return;
    final candidates = _entries.values.toList(growable: false);
    for (final entry in candidates) {
      if (_bytes + incomingBytes <= maxBytes &&
          _entries.length + incomingEntries <= maxEntries)
        break;
      if (await _removeFile(File(p.join(directory.path, entry.name)))) {
        if (identical(_entries[entry.name], entry)) {
          _entries.remove(entry.name);
          _bytes -= entry.size;
        }
      }
    }
  }

  static Future<bool> _removeFile(File file) async {
    try {
      await file.delete();
      return true;
    } on FileSystemException {
      return !await file.exists();
    }
  }
}

final class PersistentRangeCacheSession {
  PersistentRangeCacheSession._(this._cache, this._key, this._release);
  final PersistentRangeCache _cache;
  final String _key;
  final void Function() _release;
  final Set<Future<void>> _writes = {};
  Future<void>? _closing;
  int hitBytes = 0, hitBlocks = 0, missBlocks = 0;

  Future<Uint8List?> read(int block, [int? expectedLength]) async {
    if (_closing != null) return null;
    final bytes = await _cache._read(_key, block, expectedLength);
    if (bytes == null) {
      missBlocks++;
    } else {
      hitBlocks++;
      hitBytes += bytes.length;
    }
    return bytes;
  }

  void write(int block, Uint8List bytes) {
    if (_closing != null) return;
    final task = _cache._write(_key, block, bytes);
    _writes.add(task);
    unawaited(task.whenComplete(() => _writes.remove(task)));
  }

  Future<void> close() => _closing ??= _finishClose();

  Future<void> _finishClose() async {
    try {
      await Future.wait(_writes.toList(growable: false));
    } finally {
      _release();
    }
  }
}

final class _DiskBlock {
  _DiskBlock(this.name, this.size, this.touched);
  final String name;
  final int size;
  DateTime touched;
}

/// Per-reader diagnostics. Source ranges count calls to readExact, which may
/// involve several HTTP requests or retries. Metadata/link calls are excluded.
final class RangeCacheReadSummary {
  const RangeCacheReadSummary({
    required this.versioned,
    required this.diskHitBytes,
    required this.sourceReadBytes,
    required this.sourceReadRanges,
  });
  final bool versioned;
  final int diskHitBytes, sourceReadBytes, sourceReadRanges;
}
