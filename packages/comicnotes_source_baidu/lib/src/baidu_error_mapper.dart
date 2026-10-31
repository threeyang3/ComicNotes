import 'dart:async';
import 'dart:io';

import 'package:comicnotes_sources/comicnotes_sources.dart';

final class BaiduErrorMapper {
  const BaiduErrorMapper._();

  static SourceException fromStatus(int statusCode, String operation) {
    final kind = switch (statusCode) {
      401 => SourceErrorKind.unauthorized,
      403 => SourceErrorKind.forbidden,
      404 => SourceErrorKind.notFound,
      408 || 504 => SourceErrorKind.timeout,
      429 || >= 500 => SourceErrorKind.unavailable,
      _ => SourceErrorKind.unknown,
    };
    return SourceException(
      kind: kind,
      message: 'Baidu $operation failed with HTTP $statusCode',
      retryable:
          kind == SourceErrorKind.timeout ||
          kind == SourceErrorKind.unavailable,
    );
  }

  static SourceException fromBaiduError(
    Object? errno,
    String? message,
    String operation,
  ) {
    final code = errno is num ? errno.toInt() : int.tryParse('$errno');
    final kind = switch (code) {
      -6 || 2 || 31023 || 31024 || 31045 => SourceErrorKind.unauthorized,
      404 || 31066 => SourceErrorKind.notFound,
      120 || 31326 => SourceErrorKind.timeout,
      _ => SourceErrorKind.unavailable,
    };
    return SourceException(
      kind: kind,
      message:
          'Baidu $operation failed${code == null ? '' : ' ($code)'}'
          '${message == null || message.isEmpty ? '' : ': $message'}',
      retryable:
          kind == SourceErrorKind.timeout ||
          kind == SourceErrorKind.unavailable,
    );
  }

  static SourceException fromException(Object error, String operation) {
    if (error is SourceException) return error;
    if (error is TimeoutException) {
      return SourceException(
        kind: SourceErrorKind.timeout,
        message: 'Baidu $operation timed out',
        retryable: true,
        cause: error,
      );
    }
    if (error is SocketException) {
      return SourceException(
        kind: SourceErrorKind.offline,
        message: 'Baidu $operation could not reach the network',
        retryable: true,
        cause: error,
      );
    }
    return SourceException(
      kind: SourceErrorKind.unknown,
      message: 'Baidu $operation failed',
      retryable: false,
      cause: error,
    );
  }
}
