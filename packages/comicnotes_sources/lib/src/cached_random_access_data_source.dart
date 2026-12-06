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
/// with at most four blocks per batch by default.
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
  final Map<int, Future<Uint8List>> _inFlight = {};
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
    int maxBlocksPerBatch = 4,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    if (maxBlocksPerBatch <= 0) {
      throw ArgumentError.value(maxBlocksPerBatch, 'maxBlocksPerBatch');
    }
    if (offset < 0 || maxLength < 0) {
      throw RangeError('Negative read range: offset=$offset length=$maxLength');
    }
    // A page request may be superseded while another page still needs the
    // same length validation or range. Stop only this wait; shared work keeps
    // its owner lifetime and remains available to the surviving reader.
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
    var written = 0;
    final lastBlock = (offset + targetLength - 1) ~/ blockSize;
    final batchBlocks = math.min(
      maxBlocksPerBatch,
      maxCachedBytes ~/ blockSize,
    );
    while (written < targetLength) {
      _ensureOpen();
      cancellation?.throwIfCancelled();
      final firstBlock = (offset + written) ~/ blockSize;
      final endBlock = math.min(lastBlock, firstBlock + batchBlocks - 1);
      final pendingBlocks = _batch(firstBlock, endBlock, sourceLength);
      final blocks = await (cancellation?.wait(pendingBlocks) ?? pendingBlocks);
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
    try {
      final disk = _disk;
      final cached = disk == null
          ? List<Uint8List?>.filled(loads.length, null)
          : await Future.wait([
              for (final index in loads.keys)
                disk.read(
                  index,
                  math.min(blockSize, sourceLength - index * blockSize),
                ),
            ]);
      _ensureOpen();
      var index = first;
      while (index <= loads.keys.last) {
        final hit = cached[index - first];
        if (hit != null) {
          _insert(index, hit);
          loads[index]!.complete(hit);
          index++;
          continue;
        }
        // Keep neighboring disk misses coalesced, just like memory misses.
        final beginBlock = index;
        while (index <= loads.keys.last && cached[index - first] == null) {
          index++;
        }
        final start = beginBlock * blockSize;
        final count = math.min(index * blockSize, sourceLength) - start;
        _ensureOpen();
        final bytes = await _upstream.readExact(
          start,
          count,
          cancellation: _lifetime.token,
        );
        upstreamReadRequests++;
        upstreamReadBytes += bytes.length;
        final singleBlock = index == beginBlock + 1;
        for (var block = beginBlock; block < index; block++) {
          final begin = (block - beginBlock) * blockSize;
          // readExact returns an owned buffer. Split larger reads so each
          // cached block can be evicted without retaining the other blocks.
          final bytesForBlock = singleBlock
              ? bytes
              : bytes.sublist(begin, math.min(begin + blockSize, bytes.length));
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
        for (final read in _inFlight.values.toList(growable: false))
          read.then<void>((_) {}, onError: (Object _, StackTrace __) {}),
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
