import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'disk_cache_budget.dart';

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
    this.budget,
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
  final DiskCacheBudget? budget;
  final LinkedHashMap<String, _DiskBlock> _entries = LinkedHashMap();
  final _readers = <String, int>{};
  final _pendingBlocks = <String, Uint8List>{};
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

  /// Let a caller overlap the one-time directory scan with remote discovery.
  /// Does not open any block, reserve a session or require a content identity.
  Future<void> warmIndex() async {
    if (_ready && _generation == (generation?.call() ?? 0)) return;
    final release = await acquire?.call() ?? () {};
    try {
      await _initialize();
    } finally {
      release();
    }
  }

  Future<void> _initialize() async {
    final current = generation?.call() ?? 0;
    if (_generation != current) {
      _entries.clear();
      _bytes = 0;
      _ready = false;
      _generation = current;
    }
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
      final shared = await budget?.filesIn(directory);
      if (budget != null && shared == null) return;
      final type = await FileSystemEntity.type(
        directory.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) {
        await directory.create(recursive: true);
      } else if (type != FileSystemEntityType.directory) {
        return;
      }
      for (final (:file, :bytes, :touched)
          in shared ?? await _readLocalIndex()) {
        final name = p.basename(file.path);
        final isBlock = _blockName.hasMatch(name);
        if (name.startsWith('.part-') ||
            (isBlock && (bytes <= 32 || bytes > maxBytes))) {
          await _removeIndexedFile(file);
          continue;
        }
        if (!isBlock) continue;
        _entries[name] = _DiskBlock(name, bytes, touched);
        _bytes += bytes;
      }
      await _evict(0, 0);
      _ready = true;
    } on FileSystemException {
      // A full/unavailable disk cannot make an otherwise readable comic fail.
      _entries.clear();
      _bytes = 0;
    }
  }

  Future<List<({File file, int bytes, DateTime touched})>>
  _readLocalIndex() async {
    final found = <({File file, int bytes, DateTime touched})>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      if (!name.startsWith('.part-') && !_blockName.hasMatch(name)) continue;
      final stat = await entry.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      found.add((file: entry, bytes: stat.size, touched: stat.modified));
    }
    return found..sort((a, b) => a.touched.compareTo(b.touched));
  }

  Future<Uint8List?> _read(String key, int block, int? expectedLength) async {
    final name = '$key.$block.block';
    if (_pendingBlocks[name] case final pending?) {
      if (expectedLength == null || pending.length == expectedLength) {
        return pending;
      }
    }
    final entry = _entries.remove(name);
    if (entry == null) return null;
    _entries[name] = entry;
    final file = File(p.join(directory.path, name));
    _readers[name] = (_readers[name] ?? 0) + 1;
    void Function()? release;
    var discard = false;
    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        _forget(name, entry);
        return null;
      }
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        discard = true;
        return null;
      }
      if (budget case final budget?) {
        release = await budget.protect(file);
        if (release == null) {
          _forget(name, entry);
          return null;
        }
      }
      if (expectedLength != null && entry.size != expectedLength + 32) {
        discard = true;
        return null;
      }
      // A changed file must not turn a small indexed block into an
      // unbounded allocation before its length and digest have been checked.
      final input = await file.open();
      final Uint8List bytes;
      try {
        bytes = await input.read(entry.size + 1);
      } finally {
        await input.close();
      }
      if (bytes.length != entry.size) {
        discard = true;
        return null;
      }
      final payload = Uint8List.sublistView(bytes, 32);
      final digest = await _sha256Bytes(payload);
      for (var i = 0; i < 32; i++) {
        if (bytes[i] != digest[i]) {
          discard = true;
          return null;
        }
      }
      final now = DateTime.now();
      if (budget == null &&
          now.difference(entry.touched) > const Duration(minutes: 1)) {
        entry.touched = now;
        // Persist approximate LRU order without writing a manifest per read.
        try {
          await file.setLastModified(now);
        } on FileSystemException {}
      }
      return payload;
    } on FileSystemException {
      discard = true;
      return null;
    } finally {
      release?.call();
      final readers = _readers[name]! - 1;
      if (readers == 0) {
        _readers.remove(name);
        if (discard && await _removeIndexedFile(file)) _forget(name, entry);
      } else {
        _readers[name] = readers;
      }
    }
  }

  void _forget(String name, _DiskBlock expected) {
    if (!identical(_entries[name], expected)) return;
    _entries.remove(name);
    _bytes -= expected.size;
  }

  Future<void> _write(String key, int block, Uint8List bytes) {
    final size = bytes.length + 32;
    if (!_ready ||
        bytes.isEmpty ||
        size > maxBytes ||
        size + _pendingBytes > maxPendingBytes) {
      return Future.value();
    }
    final name = '$key.$block.block';
    _pendingBytes += size;
    _pendingBlocks[name] = bytes;
    final task = _writes.then((_) => _publish(key, block, bytes));
    // Every accepted write is owned by its session until close, and buffered
    // bytes stay bounded even when the network is faster than the disk.
    _writes = task.whenComplete(() {
      _pendingBytes -= size;
      if (identical(_pendingBlocks[name], bytes)) _pendingBlocks.remove(name);
    });
    return _writes;
  }

  Future<void> _publish(String key, int block, Uint8List bytes) async {
    final name = '$key.$block.block';
    final target = File(p.join(directory.path, name));
    if (_entries[name] case final existing?) {
      if (budget?.retains(target) ?? true) return;
      _forget(name, existing);
    }
    final temporary = File(p.join(directory.path, '.part-${_temporaryId++}'));
    DiskCacheReservation? reservation;
    File? published;
    try {
      final size = bytes.length + 32;
      await _evict(size, 1);
      // If an eviction failed, respect the disk limit rather than admitting
      // another block and exceeding the configured budget.
      if (_bytes + size > maxBytes || _entries.length >= maxEntries) return;
      if (budget case final budget?) {
        reservation = await budget.reserve(directory, size);
        if (reservation == null) return;
      } else if (await FileSystemEntity.type(
            directory.path,
            followLinks: false,
          ) !=
          FileSystemEntityType.directory) {
        return;
      }
      final digest = await _sha256Bytes(bytes);
      final output = await temporary.open(mode: FileMode.write);
      try {
        await output.writeFrom(digest);
        await output.writeFrom(bytes);
      } finally {
        await output.close();
      }
      published = await temporary.rename(target.path);
      _entries[name] = _DiskBlock(name, size, DateTime.now());
      _bytes += size;
    } on FileSystemException {
      // Cache persistence is best effort. Incomplete files never become hits.
    } finally {
      if (await FileSystemEntity.type(directory.path, followLinks: false) ==
          FileSystemEntityType.directory) {
        await _removeFile(temporary);
      }
      await reservation?.finish(published: published, staging: temporary);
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
      if (!_readers.containsKey(entry.name) &&
          await _removeIndexedFile(File(p.join(directory.path, entry.name)))) {
        _forget(entry.name, entry);
      }
    }
  }

  Future<bool> _removeIndexedFile(File file) async {
    if (budget case final budget?) return budget.remove(file);
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return false;
    }
    return _removeFile(file);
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
  final Set<Future<Uint8List?>> _reads = {};
  Future<void>? _closing;
  int hitBytes = 0, hitBlocks = 0, missBlocks = 0;

  Future<Uint8List?> read(int block, [int? expectedLength]) async {
    if (_closing != null) return null;
    final task = _cache._read(_key, block, expectedLength);
    _reads.add(task);
    Uint8List? bytes;
    try {
      bytes = await task;
    } finally {
      _reads.remove(task);
    }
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
      await Future.wait([..._writes, ..._reads]);
    } finally {
      _release();
    }
  }
}

const _isolateHashThreshold = 512 * 1024;

Future<List<int>> _sha256Bytes(Uint8List bytes) {
  if (bytes.length < _isolateHashThreshold) {
    return Future.value(sha256.convert(bytes).bytes);
  }
  final payload = TransferableTypedData.fromList([bytes]);
  return Isolate.run(
    () => sha256.convert(payload.materialize().asUint8List()).bytes,
    debugName: 'RangeCache SHA-256',
  );
}

final class _DiskBlock {
  _DiskBlock(this.name, this.size, this.touched);
  final String name;
  final int size;
  DateTime touched;
}

/// Per-reader diagnostics. Source ranges count coalesced reads, which may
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
