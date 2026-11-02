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
  Future<Uint8List> readExact(
    int offset,
    int length, {
    CancellationToken? cancellation,
  }) async {
    if (offset < 0 || length < 0) {
      throw RangeError('Negative read range: offset=$offset length=$length');
    }
    if (length == 0) return Uint8List(0);

    final output = Uint8List(length);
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
      output.setRange(written, written + chunk.length, chunk);
      written += chunk.length;
    }
    return output;
  }
}

/// Stable server revision, when available, without reading the complete body.
abstract interface class VersionedRandomAccessDataSource
    implements RandomAccessDataSource {
  Future<String?> contentRevision();
}
