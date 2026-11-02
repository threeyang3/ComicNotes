import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'cancellation.dart';
import 'random_access_data_source.dart';

/// Bounded block cache for random-access sources.
///
/// Blocks are evicted in least-recently-used order. Concurrent requests for the
/// same missing block share one upstream operation. Caller cancellation does
/// not cancel a shared in-flight block load; each caller still observes its
/// cancellation before and after awaiting the shared operation.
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
  bool _closed = false;

  @override
  Future<String?> contentRevision() async {
    _ensureOpen();
    final input = _upstream;
    return input is VersionedRandomAccessDataSource
        ? input.contentRevision()
        : null;
  }

  @override
  String get identifier => 'cache:${_upstream.identifier}';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _ensureOpen();
    return _length ??= await _upstream.length();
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
      // At most 1 MiB with the default block size; do not expand beyond the
      // requested blocks or the configured cache capacity.
      final count = math.min(4, maxCachedBytes ~/ blockSize);
      final endBlock = math.min(lastBlock, firstBlock + count - 1);
      final blocks = await _batch(firstBlock, endBlock, sourceLength);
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
    final indices = [for (var i = first; i <= last; i++) i];
    if (indices.length == 1 ||
        indices.any(
          (i) => _blocks.containsKey(i) || _inFlight.containsKey(i),
        )) {
      return Future.wait(indices.map(_block));
    }
    final start = first * blockSize;
    final length = math.min((last + 1) * blockSize, sourceLength) - start;
    final range = _upstream.readExact(start, length);
    final pending = <Future<Uint8List>>[];
    for (final index in indices) {
      final future = range
          .then((bytes) {
            final begin = (index - first) * blockSize;
            // Copy so eviction can release individual blocks of the combined read.
            final block = Uint8List.fromList(
              bytes.sublist(begin, math.min(begin + blockSize, bytes.length)),
            );
            _insert(index, block);
            return block;
          })
          .whenComplete(() {
            _inFlight.remove(index);
          });
      _inFlight[index] = future;
      pending.add(future);
    }
    return Future.wait(pending);
  }

  Future<Uint8List> _block(int index) async {
    final cached = _blocks.remove(index);
    if (cached != null) {
      _blocks[index] = cached;
      return cached;
    }

    final existing = _inFlight[index];
    if (existing != null) return existing;

    final future = _loadBlock(index);
    _inFlight[index] = future;
    try {
      final bytes = await future;
      _insert(index, bytes);
      return bytes;
    } finally {
      _inFlight.remove(index);
    }
  }

  Future<Uint8List> _loadBlock(int index) async {
    final sourceLength = await length();
    final start = index * blockSize;
    if (start >= sourceLength) return Uint8List(0);
    final target = math.min(blockSize, sourceLength - start);
    return _upstream.readExact(start, target);
  }

  void _insert(int index, Uint8List bytes) {
    if (bytes.isEmpty) return;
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
      await Future.wait(
        pending.map((future) async {
          try {
            await future;
          } catch (_) {}
        }),
      );
    }
    _blocks.clear();
    _cachedBytes = 0;
    await _upstream.close();
  }

  void _ensureOpen() {
    if (_closed) throw StateError('Data source is closed');
  }
}
