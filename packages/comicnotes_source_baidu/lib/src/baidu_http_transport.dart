import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_error_mapper.dart';
import 'baidu_request_policy.dart';

final class BaiduHttpResponse {
  const BaiduHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
    this.resolvedUri,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;
  final Uri? resolvedUri;

  String? header(String name) => headers[name.toLowerCase()];
}

abstract interface class BaiduHttpTransport {
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers,
    CancellationToken? cancellation,
  });

  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  });
}

abstract interface class BaiduDownloadHttpTransport {
  Stream<List<int>> streamDownload(
    Uri uri, {
    required int expectedLength,
    CancellationToken? cancellation,
  });
}

abstract interface class BaiduUploadHttpTransport {
  Future<BaiduHttpResponse> postUploadJson(
    Uri uri, {
    required String contentType,
    required List<List<int>> body,
    required bool slice,
    CancellationToken? cancellation,
  });
}

typedef _UploadBody = ({String contentType, List<List<int>> body, bool slice});

enum _RequestFailure { notSent }

bool baiduRequestWasNotSent(SourceException error) =>
    error.cause == _RequestFailure.notSent;

/// Owns only clients it creates. Dispose at adapter lifetime, never per document.
final class HttpBaiduHttpTransport
    implements
        BaiduHttpTransport,
        BaiduDownloadHttpTransport,
        BaiduUploadHttpTransport {
  HttpBaiduHttpTransport({
    HttpClient? client,
    this.policy = const BaiduRequestPolicy(),
    this.timeout = const Duration(seconds: 60),
    this.bodyIdleTimeout = const Duration(seconds: 30),
    this.totalTimeout = const Duration(minutes: 2),
    this.maxJsonBytes = 4 * 1024 * 1024,
  }) : _client = client ?? HttpClient(),
       _ownsClient = client == null {
    if (timeout <= Duration.zero ||
        bodyIdleTimeout <= Duration.zero ||
        totalTimeout <= Duration.zero ||
        maxJsonBytes <= 0) {
      throw ArgumentError('HTTP limits must be positive');
    }
  }

  final BaiduRequestPolicy policy;
  final HttpClient _client;
  final bool _ownsClient;

  /// Per connection and response-header wait; does not reset total budget.
  final Duration timeout;

  /// Maximum silence between body chunks (including the first).
  final Duration bodyIdleTimeout;

  /// One deadline for buffered operations, or until a download's final header.
  final Duration totalTimeout;
  final int maxJsonBytes;
  final Set<_HttpOperation> _active = {};
  bool _disposed = false;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final operation in _active.toList()) {
      operation.stop(
        const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'HTTP transport disposed',
          retryable: false,
        ),
      );
    }
    if (_ownsClient) _client.close(force: true);
  }

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) => _request(uri, headers, maxJsonBytes, false, cancellation);

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    return _request(uri, headers, maxBytes, true, cancellation);
  }

  @override
  Stream<List<int>> streamDownload(
    Uri uri, {
    required int expectedLength,
    CancellationToken? cancellation,
  }) async* {
    if (expectedLength < 0) {
      throw ArgumentError.value(expectedLength, 'expectedLength');
    }
    final operation = _begin(cancellation);
    final deadline = _deadline(operation);
    final unregister = _registerCancellation(operation, cancellation);
    try {
      final response = await _openResponse(
        uri,
        const {'User-Agent': 'pan.baidu.com', 'Accept-Encoding': 'identity'},
        operation,
        cdn: true,
      );
      deadline.cancel();
      if (response.statusCode != HttpStatus.ok) {
        _discard(response);
        if (response.statusCode == HttpStatus.partialContent) {
          throw const SourceException(
            kind: SourceErrorKind.protocol,
            message: 'Baidu returned partial content for a whole-file request',
            retryable: false,
          );
        }
        throw BaiduErrorMapper.fromStatus(response.statusCode, 'download');
      }
      final encoding = response.headers.value(
        HttpHeaders.contentEncodingHeader,
      );
      if (response.headers.value(HttpHeaders.contentRangeHeader) != null ||
          encoding != null && encoding.toLowerCase() != 'identity') {
        _discard(response);
        throw const SourceException(
          kind: SourceErrorKind.protocol,
          message: 'Baidu returned an unexpected download representation',
          retryable: false,
        );
      }
      if (response.contentLength >= 0 &&
          response.contentLength != expectedLength) {
        _discard(response);
        throw _downloadLengthMismatch;
      }
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      var remaining = expectedLength;
      try {
        while (await operation.wait(iterator.moveNext(), bodyIdleTimeout)) {
          final chunk = iterator.current;
          if (chunk.length > remaining) throw _downloadLengthMismatch;
          remaining -= chunk.length;
          yield chunk;
          operation.check();
        }
      } on HttpException {
        operation.check();
        throw _downloadLengthMismatch;
      }
      if (remaining != 0) throw _downloadLengthMismatch;
    } catch (error) {
      throw BaiduErrorMapper.fromException(error, 'download');
    } finally {
      deadline.cancel();
      unregister?.call();
      operation.cleanup();
      _active.remove(operation);
    }
  }

  @override
  Future<BaiduHttpResponse> postUploadJson(
    Uri uri, {
    required String contentType,
    required List<List<int>> body,
    required bool slice,
    CancellationToken? cancellation,
  }) => _request(
    uri,
    const {'User-Agent': 'pan.baidu.com'},
    maxJsonBytes,
    false,
    cancellation,
    upload: (contentType: contentType, body: body, slice: slice),
  );

  Future<BaiduHttpResponse> _request(
    Uri uri,
    Map<String, String> headers,
    int limit,
    bool range,
    CancellationToken? cancellation, {
    _UploadBody? upload,
  }) async {
    final operation = _begin(cancellation);
    final deadline = _deadline(operation);
    final unregister = _registerCancellation(operation, cancellation);
    try {
      final response = await _openResponse(
        uri,
        headers,
        operation,
        cdn: range,
        upload: upload,
      );
      final responseHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        responseHeaders[name.toLowerCase()] = values.join(', ');
      });
      if (range && response.statusCode != HttpStatus.partialContent) {
        _discard(response);
        if (response.statusCode == HttpStatus.ok) {
          throw const SourceException(
            kind: SourceErrorKind.rangeUnsupported,
            message: 'Baidu CDN ignored the Range request',
            retryable: false,
          );
        }
        return BaiduHttpResponse(
          statusCode: response.statusCode,
          headers: responseHeaders,
          body: Uint8List(0),
        );
      }
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      final builder = BytesBuilder(copy: false);
      while (await operation.wait(iterator.moveNext(), bodyIdleTimeout)) {
        final chunk = iterator.current;
        if (chunk.length > limit - builder.length) {
          throw const SourceException(
            kind: SourceErrorKind.protocol,
            message: 'HTTP response exceeds byte limit',
            retryable: false,
          );
        }
        builder.add(chunk);
      }
      operation.completed = true;
      return BaiduHttpResponse(
        statusCode: response.statusCode,
        headers: responseHeaders,
        body: builder.takeBytes(),
        resolvedUri: operation.resolvedUri,
      );
    } catch (error) {
      final failure = BaiduErrorMapper.fromException(error, 'HTTP request');
      if (!operation.dispatched &&
          (failure.kind == SourceErrorKind.offline ||
              failure.kind == SourceErrorKind.timeout)) {
        throw SourceException(
          kind: failure.kind,
          message: failure.message,
          retryable: failure.retryable,
          cause: _RequestFailure.notSent,
        );
      }
      throw failure;
    } finally {
      deadline.cancel();
      unregister?.call();
      operation.cleanup();
      _active.remove(operation);
    }
  }

  _HttpOperation _begin(CancellationToken? cancellation) {
    cancellation?.throwIfCancelled();
    if (_disposed) throw StateError('HTTP transport is disposed');
    final operation = _HttpOperation();
    _active.add(operation);
    return operation;
  }

  Timer _deadline(_HttpOperation operation) => Timer(
    totalTimeout,
    () => operation.stop(TimeoutException('HTTP total deadline')),
  );

  void Function()? _registerCancellation(
    _HttpOperation operation,
    CancellationToken? cancellation,
  ) => cancellation?.onCancel(
    () => operation.stop(
      const SourceException(
        kind: SourceErrorKind.cancelled,
        message: 'Operation cancelled',
        retryable: false,
      ),
    ),
  );

  Future<HttpClientResponse> _openResponse(
    Uri uri,
    Map<String, String> headers,
    _HttpOperation operation, {
    required bool cdn,
    _UploadBody? upload,
  }) async {
    var current = uri;
    for (var redirects = 0; ; redirects++) {
      if (upload == null) {
        policy.check(current, cdn: cdn);
      } else {
        policy.checkUpload(current, slice: upload.slice);
      }
      operation.check();
      final method = upload == null ? 'GET' : 'POST';
      final pending = _client.openUrl(method, current).then((request) {
        if (operation.ended) request.abort();
        return request;
      });
      final request = await operation.wait(pending, timeout);
      operation.request = request;
      request.followRedirects = false;
      headers.forEach((name, value) {
        if (name.toLowerCase() != 'authorization' &&
            name.toLowerCase() != 'cookie') {
          request.headers.set(name, value);
        }
      });
      if (upload != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, upload.contentType);
        request.contentLength = upload.body.fold(
          0,
          (length, bytes) => length + bytes.length,
        );
        operation.dispatched = true;
        for (final bytes in upload.body) {
          request.add(bytes);
        }
      }
      // Dart sends a GET when closing the request. Keep the flag set across
      // redirects because a previous request may have reached a server.
      operation.dispatched = true;
      final response = await operation.wait(
        request.close().then((response) {
          if (operation.ended) _discard(response);
          return response;
        }),
        timeout,
      );
      if (response.statusCode < 300 || response.statusCode >= 400) {
        if (current != uri) operation.resolvedUri = current;
        return response;
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (response.contentLength >= 0 && response.contentLength <= 8192) {
        final drainIterator = StreamIterator<List<int>>(response);
        try {
          while (await operation.wait(drainIterator.moveNext(), timeout)) {}
        } catch (_) {
          unawaited(drainIterator.cancel().catchError((Object _) {}));
          request.abort();
          operation.check();
        }
      } else {
        // Even an endless redirect body has a zero-byte budget.
        _discard(response);
        request.abort();
      }
      operation.request = null;
      if (!cdn || location == null || redirects == 5) {
        throw const SourceException(
          kind: SourceErrorKind.protocol,
          message: 'Invalid or excessive HTTP redirects',
          retryable: false,
        );
      }
      current = current.resolve(location);
    }
  }
}

const _downloadLengthMismatch = SourceException(
  kind: SourceErrorKind.integrity,
  message: 'Baidu download length differs from file metadata',
  retryable: false,
);

void _discard(HttpClientResponse response) {
  // HttpClientResponse cancellation destroys the socket. Observe cleanup errors
  // without replacing the original timeout/cancellation/protocol error.
  unawaited(
    response
        .listen(null, onError: (Object _) {})
        .cancel()
        .catchError((Object _) {}),
  );
}

final class _HttpOperation {
  Object? _stopError;
  void Function(Object)? _onStop;
  HttpClientRequest? request;
  StreamIterator<List<int>>? iterator;
  Uri? resolvedUri;
  bool ended = false;
  bool dispatched = false;
  bool completed = false;

  void check() {
    if (_stopError case final error?) throw error;
  }

  Future<T> wait<T>(Future<T> future, Duration timeout) async {
    check();
    // Keep only the active waiter, so a long stream does not retain callbacks
    // for all previously read chunks.
    final stopped = Completer<T>();
    _onStop = stopped.completeError;
    final timer = Timer(
      timeout,
      () => stop(TimeoutException('HTTP idle deadline')),
    );
    try {
      final result = await Future.any([future, stopped.future]);
      check();
      return result;
    } finally {
      _onStop = null;
      timer.cancel();
    }
  }

  void stop(Object error) {
    if (ended) return;
    _stopError = error;
    _onStop?.call(error);
    cleanup();
  }

  void cleanup() {
    ended = true;
    if (!completed) {
      try {
        request?.abort();
      } catch (_) {}
      final current = iterator;
      iterator = null;
      if (current != null) {
        unawaited(current.cancel().catchError((Object _) {}));
      }
    } else {
      request = null;
      iterator = null;
    }
  }
}
