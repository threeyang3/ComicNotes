import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'cancellation.dart';
import 'persistent_range_cache.dart';
import 'random_access_data_source.dart';
import 'source_exception.dart';

/// Bounded LRU block cache with shared loads and contiguous-miss coalescing.
/// Requests load only intersecting blocks. Batches fit within cache capacity,
/// with a default limit of [defaultMaxBlocksPerBatch] blocks per batch.
final class CachedRandomAccessDataSource
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  CachedRandomAccessDataSource(
    this._upstream, {
    this.blockSize = 256 * 1024,
    this.maxCachedBytes = 32 * 1024 * 1024,
    this.persistentCache,
    this.persistentIdentity,
    CancellationToken? ownerCancellation,
  }) {
    if (blockSize <= 0) throw ArgumentError.value(blockSize, 'blockSize');
    if (maxCachedBytes < blockSize) {
      throw ArgumentError.value(
        maxCachedBytes,
        'maxCachedBytes',
        'Must hold at least one cache block',
      );
    }
    _stopOnOwnerCancel = ownerCancellation?.onCancel(_lifetime.cancel);
  }

  final RandomAccessDataSource _upstream;
  final int blockSize;
  final int maxCachedBytes;
  final PersistentRangeCache? persistentCache;
  final String? persistentIdentity;
  final LinkedHashMap<int, Uint8List> _blocks = LinkedHashMap();
  final Map<int, _PendingRange> _inFlight = {};
  final _draining = <_PendingRange>{};
  final _lifetime = CancellationController();
  late final void Function()? _stopOnOwnerCancel;
  int _cachedBytes = 0;
  int? _length;
  Future<int>? _lengthInFlight;
  Future<void>? _closeFuture;
  bool _closed = false;
  PersistentRangeCacheSession? _disk;
  bool _initialRevisionLoaded = false;
  String? _initialRevision;

  /// Counts compressed/source bytes, not decoded image memory or HTTP metadata.
  int get persistentHitBytes => _disk?.hitBytes ?? 0;
  int get persistentHitBlocks => _disk?.hitBlocks ?? 0;
  int upstreamReadBytes = 0;
  int upstreamReadRequests = 0;

  /// A finer alignment requested by the transport should reduce over-read
  /// without splitting one contiguous MiB into many smaller round trips.
  /// Preserve four-block batches for other sources and custom alignments.
  int get defaultMaxBlocksPerBatch {
    final input = _upstream;
    if (blockSize < 256 * 1024 &&
        input is RangeCacheBlockHint &&
        (input as RangeCacheBlockHint).preferredBlockSize == blockSize) {
      return (1024 * 1024) ~/ blockSize;
    }
    return 4;
  }

  // Keep the normal 256 KiB read window on a fast link, without changing
  // cache keys. A slow or stale sample restores fine alignment on the next
  // miss. Never wait on unrelated cached or in-flight padding blocks.
  (int, int) _readWindow(int first, int last, int limit, int length) {
    const alignment = 256 * 1024;
    final input = _upstream;
    if (blockSize >= alignment ||
        alignment % blockSize != 0 ||
        input is! RangeCacheBlockHint ||
        (input as RangeCacheBlockHint).preferredBlockSize != blockSize ||
        input is! RemoteReadThroughput ||
        ((input as RemoteReadThroughput).recentBytesPerSecond ?? 0) <
            1024 * 1024) {
      return (first, last);
    }
    final group = alignment ~/ blockSize;
    final start = first - first % group;
    final end = math.min(
      (last ~/ group + 1) * group - 1,
      (length - 1) ~/ blockSize,
    );
    if ((start == first && end == last) || end - start + 1 > limit) {
      return (first, last);
    }
    for (var i = start; i <= end; i++) {
      if (_blocks.containsKey(i) || _inFlight.containsKey(i)) {
        return (first, last);
      }
    }
    return (start, end);
  }

  @override
  Future<String?> initialContentRevision() async {
    _ensureOpen();
    if (_initialRevisionLoaded) return _initialRevision;
    final input = _upstream;
    final revision = input is InitialSourceRevision
        ? await _lifetime.token.wait(input.initialContentRevision())
        : null;
    _ensureOpen();
    _initialRevisionLoaded = true;
    return _initialRevision = revision;
  }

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
    final task = _loadLength();
    _lengthInFlight = task;
    try {
      return await task;
    } finally {
      if (identical(_lengthInFlight, task)) _lengthInFlight = null;
    }
  }

  Future<int> _loadLength() async {
    final cache = persistentCache;
    final input = _upstream;
    // Only this explicit capability promises a fresh, strong content version.
    // Generic contentRevision() may contain an mtime or a reused link revision.
    final revision = cache != null && input is InitialSourceRevision
        ? await _lifetime.token.wait(input.initialContentRevision())
        : null;
    _ensureOpen();
    if (cache != null && input is InitialSourceRevision) {
      _initialRevisionLoaded = true;
      _initialRevision = revision;
    }
    final value = await input.length();
    _ensureOpen();
    if (value < 0) throw StateError('Source returned a negative length');
    if (cache != null && revision != null && revision.isNotEmpty) {
      final session = await cache.open(
        identity: jsonEncode([persistentIdentity, input.identifier]),
        revision: revision,
        length: value,
        blockSize: blockSize,
      );
      if (_closed) {
        await session.close();
        _ensureOpen();
      }
      _disk = session;
    }
    return _length = value;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
    int? maxBlocksPerBatch,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (maxBlocksPerBatch != null && maxBlocksPerBatch <= 0) {
      throw ArgumentError.value(maxBlocksPerBatch, 'maxBlocksPerBatch');
    }
    if (offset < 0 || maxLength < 0) {
      throw RangeError('Negative read range: offset=$offset length=$maxLength');
    }
    // The handle's version and length validation are shared across all pages.
    final pendingLength = length();
    final sourceLength =
        await (cancellation?.wait(pendingLength) ?? pendingLength);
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
    var firstBlock = offset ~/ blockSize;
    final lastBlock = (offset + targetLength - 1) ~/ blockSize;
    final batchBlocks = math.min(
      maxBlocksPerBatch ?? defaultMaxBlocksPerBatch,
      maxCachedBytes ~/ blockSize,
    );
    void copyBlock(int index, Uint8List bytes) {
      final start = index * blockSize - offset;
      output.setRange(
        math.max(0, start),
        math.min(targetLength, start + bytes.length),
        bytes,
        math.max(0, -start),
      );
    }

    // Cached headers should not consume any of the next network batch. A
    // fully cached read also avoids creating a future per block.
    while (firstBlock <= lastBlock) {
      final hit = _cachedBlock(firstBlock);
      if (hit == null) break;
      copyBlock(firstBlock++, hit);
    }
    if (firstBlock > lastBlock) return output;

    // A first batch of misses can evict later hits before we reach them.
    // Copy these into the caller's output now, without pinning extra blocks.
    final hits = <int>[];
    final later = firstBlock + batchBlocks;
    if (later <= lastBlock) {
      for (final index in _blocks.keys) {
        if (index >= later && index <= lastBlock) hits.add(index);
      }
      hits.sort();
      for (final index in hits) {
        copyBlock(index, _cachedBlock(index)!);
      }
    }
    hits.add(lastBlock + 1);
    for (final stop in hits) {
      while (firstBlock < stop) {
        _ensureOpen();
        cancellation?.throwIfCancelled();
        final endBlock = math.min(stop - 1, firstBlock + batchBlocks - 1);
        final (start, end) = _readWindow(
          firstBlock,
          endBlock,
          batchBlocks,
          sourceLength,
        );
        final blocks = await _batch(start, end, sourceLength, cancellation);
        _ensureOpen();
        cancellation?.throwIfCancelled();
        while (firstBlock <= endBlock) {
          copyBlock(firstBlock, blocks[firstBlock - start]);
          firstBlock++;
        }
      }
      firstBlock = stop + 1;
    }
    return output;
  }

  Uint8List? _cachedBlock(int index) {
    final bytes = _blocks.remove(index);
    if (bytes != null) _blocks[index] = bytes;
    return bytes;
  }

  Future<List<Uint8List>> _batch(
    int first,
    int last,
    int sourceLength,
    CancellationToken? cancellation,
  ) async {
    final pending = <Future<Uint8List>>[];
    final interests = <_PendingRange>{};
    final starts = <_PendingRange>[];
    var index = first;
    while (index <= last) {
      final cached = _cachedBlock(index);
      if (cached != null) {
        pending.add(Future.value(cached));
        index++;
        continue;
      }
      final existing = _inFlight[index];
      if (existing != null) {
        interests.add(existing);
        pending.add(existing.blocks[index]!.future);
        index++;
        continue;
      }
      final begin = index;
      while (index <= last &&
          !_blocks.containsKey(index) &&
          !_inFlight.containsKey(index)) {
        index++;
      }
      final range = _PendingRange(begin, index);
      interests.add(range);
      // Register the entire range before any upstream operation can complete.
      for (final entry in range.blocks.entries) {
        _inFlight[entry.key] = range;
        pending.add(entry.value.future);
      }
      _draining.add(range);
      starts.add(range);
    }
    for (final range in interests) {
      range.readers++;
    }
    void release() {
      for (final range in interests) {
        if (--range.readers == 0 && !range.done.isCompleted) {
          // Allow a new reader to retry before a cancelled transport drains.
          _forget(range);
          range.controller.cancel();
        }
      }
      interests.clear();
    }

    // Attach every waiter before dispatch. An adapter may revoke its session
    // synchronously, even while opening the first of several missing runs.
    final result = Future.wait(pending, eagerError: true);
    final waiting = cancellation?.wait(result) ?? result;
    final unregister = cancellation?.onCancel(release);
    try {
      for (final range in starts) {
        unawaited(_loadRange(range, sourceLength));
      }
      return await waiting;
    } finally {
      unregister?.call();
      release();
    }
  }

  void _forget(_PendingRange range) {
    for (final index in range.blocks.keys) {
      if (identical(_inFlight[index], range)) _inFlight.remove(index);
    }
  }

  Future<void> _loadRange(_PendingRange range, int sourceLength) async {
    final loads = range.blocks;
    final unregister = _lifetime.token.onCancel(range.controller.cancel);
    final cancellation = range.controller.token;
    final first = loads.keys.first;
    try {
      cancellation.throwIfCancelled();
      final disk = _disk;
      final cached = disk == null
          ? null
          : await Future.wait([
              for (final index in loads.keys)
                disk.read(
                  index,
                  math.min(blockSize, sourceLength - index * blockSize),
                ),
            ]);
      _ensureOpen();
      cancellation.throwIfCancelled();
      // An overlapping reader may need only the hits. Release them before any
      // missing neighbor can stall, fail or be cancelled by the original page.
      if (cached != null) {
        for (var i = 0; i < cached.length; i++) {
          final hit = cached[i];
          if (hit == null) continue;
          _insert(first + i, hit);
          loads[first + i]!.complete(hit);
        }
      }
      final end = first + loads.length;
      var index = first;
      while (index < end) {
        if (cached?[index - first] != null) {
          index++;
          continue;
        }
        // Keep neighboring disk misses coalesced, just like memory misses.
        final beginBlock = index++;
        while (index < end && cached?[index - first] == null) {
          index++;
        }
        final start = beginBlock * blockSize;
        final count = math.min(index * blockSize, sourceLength) - start;
        _ensureOpen();
        final blocks = await _upstream.readExactBlocks(
          start,
          count,
          blockSize: blockSize,
          cancellation: cancellation,
        );
        cancellation.throwIfCancelled();
        upstreamReadRequests++;
        upstreamReadBytes += count;
        for (var block = beginBlock; block < index; block++) {
          final bytesForBlock = blocks[block - beginBlock];
          _insert(block, bytesForBlock);
          if (!_closed) disk?.write(block, bytesForBlock);
          loads[block]!.complete(bytesForBlock);
        }
      }
    } catch (error, stack) {
      final failure =
          _closed &&
              error is SourceException &&
              error.kind == SourceErrorKind.cancelled
          ? StateError('Data source is closed')
          : error;
      for (final completion in loads.values) {
        if (!completion.isCompleted) completion.completeError(failure, stack);
      }
    } finally {
      unregister();
      _forget(range);
      _draining.remove(range);
      range.done.complete();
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
    // Version initialization may be fetching a link. Stop this wait first so
    // close reaches the owner transport instead of waiting for its timeout.
    _stopOnOwnerCancel?.call();
    _lifetime.cancel();
    unawaited(_finishClose(completion));
    return completion.future;
  }

  Future<void> _finishClose(Completer<void> completion) async {
    try {
      final length = _lengthInFlight;
      await Future.wait([
        if (length != null)
          length.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
        for (final range in _draining) range.done.future,
      ]);
      _blocks.clear();
      _cachedBytes = 0;
      try {
        await _disk?.close();
      } finally {
        await _upstream.close();
      }
      completion.complete();
    } catch (error, stack) {
      completion.completeError(error, stack);
    } finally {
      try {
        persistentCache?.onReadSummary?.call(
          RangeCacheReadSummary(
            versioned: _disk != null,
            diskHitBytes: persistentHitBytes,
            sourceReadBytes: upstreamReadBytes,
            sourceReadRanges: upstreamReadRequests,
          ),
        );
      } catch (_) {
        // Optional diagnostics cannot change the reader's close result.
      }
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
    _lifetime.token.throwIfCancelled();
  }
}

/// Adjacent blocks share one range transfer, including its cancellation.
final class _PendingRange {
  _PendingRange(int first, int end)
    : blocks = {for (var i = first; i < end; i++) i: Completer<Uint8List>()};

  final Map<int, Completer<Uint8List>> blocks;
  final controller = CancellationController();
  final done = Completer<void>();
  int readers = 0;
}
