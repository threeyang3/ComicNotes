import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'cancellation.dart';
import 'random_access_data_source.dart';

/// Bounded LRU block cache with shared loads and contiguous-miss coalescing.
///
/// A partially cached page must not degenerate into one network request per
/// missing block. Only blocks intersecting the requested range are loaded;
/// batches remain at most four blocks and within the configured cache capacity.
/// Caller cancellation never cancels another caller's shared block operation.
final class CachedRandomAccessDataSource
    implements CancellableRandomAccessDataSource, VersionedRandomAccessDataSource {
  CachedRandomAccessDataSource(
    this._upstream, {
    this.blockSize = 256 * 1024,
    this.maxCachedBytes = 32 * 1024 * 1024,
  }) {
    if (blockSize <= 0) throw ArgumentError.value(blockSize, 'blockSize');
    if (maxCachedBytes < blockSize) {
      throw ArgumentError.value(maxCachedBytes, 'maxCachedBytes',
          'Must hold at least one cache block');
    }
  }

  final RandomAccessDataSource _upstream;
  final int blockSize;
  final int maxCachedBytes;
  final LinkedHashMap<int, Uint8List> _blocks = LinkedHashMap();
  final Map<int, Future<Uint8List>> _inFlight = {};
  int _cachedBytes = 0;
  int? _length;
  Future<int>? _lengthInFlight;
  bool _closed = false;

  @override
  Future<String?> contentRevision() async {
    _ensureOpen();
    final input = _upstream;
    return input is VersionedRandomAccessDataSource ? input.contentRevision() : null;
  }

  @override
  String get identifier => 'cache:${_upstream.identifier}';
  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _ensureOpen();
    final cached = _length;
    if (cached != null) return cached;
    final pending = _lengthInFlight;
    if (pending != null) return pending;
    // Share the checked future, not the raw response: every joining caller
    // must observe closure and invalid-length failures, too.
    final task = Future<int>.sync(_upstream.length).then((value) {
      _ensureOpen();
      if (value < 0) throw StateError('Source returned a negative length');
      return _length = value;
    });
    _lengthInFlight = task;
    try {
      return await task;
    } finally {
      if (identical(_lengthInFlight, task)) _lengthInFlight = null;
    }
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) => readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (offset < 0 || maxLength < 0) {
      throw RangeError('Negative read range: offset=$offset length=$maxLength');
    }
    final sourceLength = await length();
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (offset > sourceLength) {
      throw RangeError('Read offset $offset exceeds source length $sourceLength');
    }
    if (maxLength == 0 || offset == sourceLength) return Uint8List(0);

    final targetLength = math.min(maxLength, sourceLength - offset);
    final output = Uint8List(targetLength);
    var written = 0;
    final lastBlock = (offset + targetLength - 1) ~/ blockSize;
    while (written < targetLength) {
      _ensureOpen();
      cancellation?.throwIfCancelled();
      final firstBlock = (offset + written) ~/ blockSize;
      final count = math.min(4, maxCachedBytes ~/ blockSize);
      final endBlock = math.min(lastBlock, firstBlock + count - 1);
      final blocks = await _batch(firstBlock, endBlock, sourceLength);
      _ensureOpen();
      cancellation?.throwIfCancelled();
      for (var i = 0; i < blocks.length; i++) {
        final inside = offset + written - (firstBlock + i) * blockSize;
        final take = math.min(blocks[i].length - inside, targetLength - written);
        output.setRange(written, written + take, blocks[i], inside);
        written += take;
      }
    }
    return output;
  }

  Future<List<Uint8List>> _batch(int first, int last, int sourceLength) {
    final pending = <Future<Uint8List>>[];
    var index = first;
    while (index <= last) {
      final cached = _blocks.remove(index);
      if (cached != null) {
        _blocks[index] = cached;
        pending.add(Future.value(cached));
        index++;
        continue;
      }
      final existing = _inFlight[index];
      if (existing != null) {
        pending.add(existing);
        index++;
        continue;
      }
      final begin = index;
      while (index <= last && !_blocks.containsKey(index) && !_inFlight.containsKey(index)) {
        index++;
      }
      // Register every block before beginning IO, so overlapping readers join
      // the range even when the upstream starts synchronously.
      final loads = <int, Completer<Uint8List>>{
        for (var block = begin; block < index; block++) block: Completer<Uint8List>(),
      };
      for (final entry in loads.entries) {
        _inFlight[entry.key] = entry.value.future;
        pending.add(entry.value.future);
      }
      unawaited(_loadRange(loads, sourceLength));
    }
    return Future.wait(pending);
  }

  Future<void> _loadRange(Map<int, Completer<Uint8List>> loads, int sourceLength) async {
    final first = loads.keys.first;
    final start = first * blockSize;
    final count = math.min((loads.keys.last + 1) * blockSize, sourceLength) - start;
    try {
      final bytes = await _upstream.readExact(start, count);
      for (final entry in loads.entries) {
        final begin = (entry.key - first) * blockSize;
        // Copy blocks so evicting one does not retain the complete range buffer.
        final block = bytes.sublist(begin, math.min(begin + blockSize, bytes.length));
        _insert(entry.key, block);
        entry.value.complete(block);
      }
    } catch (error, stack) {
      for (final completion in loads.values) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }
    } finally {
      for (final entry in loads.entries) {
        if (identical(_inFlight[entry.key], entry.value.future)) _inFlight.remove(entry.key);
      }
    }
  }

  void _insert(int index, Uint8List bytes) {
    if (_closed || bytes.isEmpty) return;
    final previous = _blocks.remove(index);
    if (previous != null) _cachedBytes -= previous.length;
    _blocks[index] = bytes;
    _cachedBytes += bytes.length;
    while (_cachedBytes > maxCachedBytes && _blocks.length > 1) {
      final oldest = _blocks.keys.first;
      final removed = _blocks.remove(oldest)!;
      _cachedBytes -= removed.length;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final pending = _inFlight.values.toList(growable: false);
    if (pending.isNotEmpty) {
      await Future.wait(pending.map((future) async {
        try { await future; } catch (_) {}
      }));
    }
    _blocks.clear();
    _cachedBytes = 0;
    await _upstream.close();
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}
