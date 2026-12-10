import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

/// A fail-closed budget, not a cache. Reserve the entire requested range before
/// invoking the underlying transport, including failed and repeated requests.
/// No caller can opt into a whole-file fallback or raise this production cap.
final class CompanionProbeBudget {
  CompanionProbeBudget(this.fileSize) {
    if (fileSize <= 0) throw ArgumentError.value(fileSize, 'fileSize');
  }

  static const maximumBytes = 8 * 1024 * 1024;
  static const maximumRequests = 64;
  final int fileSize;
  int reservedBytes = 0;
  int requests = 0;
  bool _exhausted = false;

  // Even a very small book is never read in full. The 25% ceiling also leaves
  // headroom for provider-level authorization retries of the same byte range.
  bool get exhausted => _exhausted;

  int get byteLimit => math.min(maximumBytes, fileSize ~/ 4);

  void reserve(int offset, int count) {
    if (offset < 0 ||
        count < 0 ||
        offset > fileSize ||
        count > fileSize - offset) {
      throw RangeError('Invalid bounded verification range');
    }
    if (count == 0) return;
    if (_exhausted ||
        requests >= maximumRequests ||
        count > byteLimit - reservedBytes) {
      _exhausted = true;
      throw const CompanionProbeLimitException();
    }
    requests++;
    reservedBytes += count;
  }
}

final class CompanionProbeLimitException implements Exception {
  const CompanionProbeLimitException();

  @override
  String toString() => tr(
    '无法在抽样限额内完成核验（最多 8 MiB、文件的 25%、64 次读取）。'
    '已停止，不会下载整本。请保留原关联，仍可继续编辑书库资料。',
  );
}

/// Only the raw Range-capable source is wrapped. Never place a read-ahead cache
/// underneath this guard: cached readers may fetch bytes outside this budget.
/// Ownership is transferred to this object; close is idempotent.
final class BoundedCompanionSource
    implements CancellableRandomAccessDataSource {
  BoundedCompanionSource(this._inner, this.budget, this.cancellation);

  final RandomAccessDataSource _inner;
  final CompanionProbeBudget budget;
  final CancellationToken cancellation;
  bool _closed = false;

  @override
  String get identifier => _inner.identifier;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _check();
    return budget.fileSize;
  }

  void _check() {
    cancellation.throwIfCancelled();
    if (_closed) throw StateError(tr('核验来源已关闭。'));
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
    _check();
    cancellation?.throwIfCancelled();
    budget.reserve(offset, maxLength);
    if (maxLength == 0) return Uint8List(0);
    final bytes = _inner is CancellableRandomAccessDataSource
        ? await (_inner).readCancellable(
            offset,
            maxLength,
            cancellation: this.cancellation,
          )
        : await _inner.read(offset, maxLength);
    _check();
    cancellation?.throwIfCancelled();
    if (bytes.length > maxLength) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Verification source exceeded the requested byte range',
        retryable: false,
      );
    }
    return bytes;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _inner.close();
  }
}
