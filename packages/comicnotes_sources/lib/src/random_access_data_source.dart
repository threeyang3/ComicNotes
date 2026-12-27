import 'dart:math' as math;
import 'dart:typed_data';

import 'cancellation.dart';
import 'source_exception.dart';

abstract interface class RandomAccessDataSource {
  String get identifier;

  @Deprecated('Random-access capability belongs to StorageSource capabilities.')
  bool get supportsRandomAccess;

  Future<int> length();

  /// Reads up to [maxLength] bytes starting at [offset]. Short reads are
  /// allowed. `offset == length` returns an empty buffer.
  Future<Uint8List> read(int offset, int maxLength);

  Future<void> close();
}

/// Recent useful network throughput of this open file, in bytes per second.
/// Unknown or stale measurements return null. Reading this never starts I/O.
abstract interface class RemoteReadThroughput {
  int? get recentBytesPerSecond;
}

/// Optional upper bound in bytes for default archive cache blocks. A smaller
/// alignment can avoid downloading unused parts of neighboring entries.
abstract interface class RangeCacheBlockHint {
  int get preferredBlockSize;
}

/// Optional capability for transports that can abort or observe cancellation
/// while a read is in flight. Keeping this separate preserves compatibility
/// with simple/local data sources while remote adapters can opt in.
abstract interface class CancellableRandomAccessDataSource
    implements RandomAccessDataSource {
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  });
}

@Deprecated('Remote sources are asynchronous. Prefer RandomAccessDataSource.')
abstract interface class SynchronousRandomAccessDataSource
    implements RandomAccessDataSource {
  int get lengthSync;
  Uint8List readSync(int offset, int length);
}

extension RandomAccessDataSourceExactRead on RandomAccessDataSource {
  /// Reads [length] bytes into a new buffer owned by the caller.
  Future<Uint8List> readExact(
    int offset,
    int length, {
    CancellationToken? cancellation,
  }) async {
    final blocks = await readExactBlocks(
      offset,
      length,
      blockSize: math.max(1, length),
      cancellation: cancellation,
    );
    return blocks.isEmpty ? Uint8List(0) : blocks.single;
  }

  /// Requests a contiguous range but fills independently owned blocks. This
  /// lets a bounded cache evict individual blocks without first allocating a
  /// second range-sized buffer or retaining the transport's backing store.
  Future<List<Uint8List>> readExactBlocks(
    int offset,
    int length, {
    required int blockSize,
    CancellationToken? cancellation,
  }) async {
    if (offset < 0 || length < 0) {
      throw RangeError('Negative read range: offset=$offset length=$length');
    }
    if (blockSize <= 0) throw ArgumentError.value(blockSize, 'blockSize');
    final blocks = <Uint8List>[];
    var written = 0;
    while (written < length) {
      cancellation?.throwIfCancelled();
      final remaining = length - written;
      final source = this;
      final chunk = source is CancellableRandomAccessDataSource
          ? await source.readCancellable(
              offset + written,
              remaining,
              cancellation: cancellation,
            )
          : await source.read(offset + written, remaining);
      cancellation?.throwIfCancelled();
      if (chunk.isEmpty) {
        throw const SourceException(
          kind: SourceErrorKind.integrity,
          message: 'Unexpected end of source while reading exact range',
          retryable: false,
        );
      }
      if (chunk.length > remaining) {
        throw const SourceException(
          kind: SourceErrorKind.protocol,
          message: 'Source returned more bytes than requested',
          retryable: false,
        );
      }
      var consumed = 0;
      while (consumed < chunk.length) {
        final inside = written % blockSize;
        if (inside == 0) {
          blocks.add(Uint8List(math.min(blockSize, length - written)));
        }
        final block = blocks.last;
        final take = math.min(block.length - inside, chunk.length - consumed);
        block.setRange(inside, inside + take, chunk, consumed);
        consumed += take;
        written += take;
      }
    }
    return blocks;
  }
}

/// Stable server revision, when available, without reading the complete body.
abstract interface class VersionedRandomAccessDataSource
    implements RandomAccessDataSource {
  Future<String?> contentRevision();
}

/// A fresh, strong content revision for reusing bytes from an earlier open.
///
/// Call before reading bytes, and obtain [length] after this call completes.
/// Implementations may reuse metadata fetched by the current open or request a
/// fresh server validator. They must not trust metadata retained from an earlier
/// open, signed download URLs, file size alone, modification times or weak ETags.
/// A missing reliable validator returns null and disables cross-open byte reuse.
///
/// The result is fixed for this handle. Calling again must still check that the
/// handle and its account session are active. Subsequent network reads must keep
/// the same representation/version or report an integrity failure.
///
/// This revision is only one part of a cache key: callers must also isolate the
/// account/source, stable [identifier], representation and [length].
abstract interface class InitialSourceRevision
    implements RandomAccessDataSource {
  Future<String?> initialContentRevision();
}
