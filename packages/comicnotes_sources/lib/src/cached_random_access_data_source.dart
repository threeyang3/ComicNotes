import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'cancellation.dart';
import 'random_access_data_source.dart';

/// Bounded LRU block cache with shared loads and contiguous-miss coalescing.
/// Only blocks intersecting the requested range are loaded. Batches remain at
/// most four blocks and within cache capacity; cancellation is caller-local.
final class CachedRandomAccessDataSource
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource {
  CachedRandomAccessDataSource(
    this._upstream, {
    this.blockSize = 256 * 1024,
    this.maxCachedBytes = 32 * 1024 * 1024,
  }) {
    if (blockSize <= 0) throw ArgumentError.value(blockSize, 'blockSize');
    if (maxCachedBytes < blockSize) {
      throw ArgumentError.value(
        maxCachedBytes,
        'maxCachedBytes',
        'Must hold at least one cache block',
      );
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
  Future<void>? _closeFuture;
  bool _closed = false;

  @override
  Future<String?> contentRevision() async {
    _ensureOpen();
    final input = _upstream;
    final revision = input is VersionedRandomAccessDataSource
        ? await input.contentRevision()
        : null;
    _ensureOpen();
    return revision;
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
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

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
      throw RangeError(
        'Read offset $offset exceeds source length $sourceLength',
      );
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
        final take = math.min(
          blocks[i].length - inside,
          targetLength - written,
        );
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
      while (index <= last &&
          !_blocks.containsKey(index) &&
          !_inFlight.containsKey(index)) {
        index++;
      }
      final loads = <int, Completer<Uint8List>>{
        for (var block = begin; block < index; block++)
          block: Completer<Uint8List>(),
      };
      // Register the entire range before any upstream operation can complete.
      for (final entry in loads.entries) {
        _inFlight[entry.key] = entry.value.future;
        pending.add(entry.value.future);
      }
      unawaited(_loadRange(loads, sourceLength));
    }
    return Future.wait(pending);
  }

  Future<void> _loadRange(
    Map<int, Completer<Uint8List>> loads,
    int sourceLength,
  ) async {
    final first = loads.keys.first;
    final start = first * blockSize;
    final count =
        math.min((loads.keys.last + 1) * blockSize, sourceLength) - start;
    try {
      final bytes = await _upstream.readExact(start, count);
      for (final entry in loads.entries) {
        final begin = (entry.key - first) * blockSize;
        final block = bytes.sublist(
          begin,
          math.min(begin + blockSize, bytes.length),
        );
        _insert(entry.key, block);
        entry.value.complete(block);
      }
    } catch (error, stack) {
      for (final completion in loads.values) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }
    } finally {
      for (final entry in loads.entries) {
        if (identical(_inFlight[entry.key], entry.value.future))
          _inFlight.remove(entry.key);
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
  Future<void> close() {
    final pending = _closeFuture;
    if (pending != null) return pending;
    final completion = Completer<void>();
    _closeFuture = completion.future;
    _closed = true;
    unawaited(_finishClose(completion));
    return completion.future;
  }

  Future<void> _finishClose(Completer<void> completion) async {
    try {
      final length = _lengthInFlight;
      await Future.wait([
        if (length != null)
          length.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        for (final read in _inFlight.values.toList(growable: false))
          read.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
      ]);
      _blocks.clear();
      _cachedBytes = 0;
      await _upstream.close();
      completion.complete();
    } catch (error, stack) {
      completion.completeError(error, stack);
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}
