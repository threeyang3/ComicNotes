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
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;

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
    implements BaiduHttpTransport, BaiduUploadHttpTransport {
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

  /// One deadline for the entire operation, including every redirect.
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
    cancellation?.throwIfCancelled();
    if (_disposed) throw StateError('HTTP transport is disposed');
    final operation = _HttpOperation();
    _active.add(operation);
    final timer = Timer(
      totalTimeout,
      () => operation.stop(TimeoutException('HTTP total deadline')),
    );
    final remove = cancellation?.onCancel(
      () => operation.stop(
        const SourceException(
          kind: SourceErrorKind.cancelled,
          message: 'Operation cancelled',
          retryable: false,
        ),
      ),
    );
    var dispatched = false;
    try {
      var current = uri;
      for (var redirect = 0; ; redirect++) {
        if (upload == null) {
          policy.check(current, cdn: range);
        } else {
          policy.checkUpload(current, slice: upload.slice);
        }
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
          request.headers.set(
            HttpHeaders.contentTypeHeader,
            upload.contentType,
          );
          request.contentLength = upload.body.fold(
            0,
            (length, bytes) => length + bytes.length,
          );
          dispatched = true;
          for (final bytes in upload.body) {
            request.add(bytes);
          }
        }
        // Dart sends a GET when closing the request. Keep the flag set across
        // redirects because a previous request may have reached a server.
        dispatched = true;
        final response = await operation.wait(
          request.close().then((response) {
            if (operation.ended) _discard(response);
            return response;
          }),
          timeout,
        );
        if (response.statusCode >= 300 && response.statusCode < 400) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          // Redirect bodies are never consumed: cancel the subscription and
          // abort this request, so even an endless body has a zero-byte budget.
          _discard(response);
          request.abort();
          operation.request = null;
          if (!range || location == null || redirect == 5) {
            throw const SourceException(
              kind: SourceErrorKind.protocol,
              message: 'Invalid or excessive HTTP redirects',
              retryable: false,
            );
          }
          current = current.resolve(location);
          continue;
        }
        final responseHeaders = <String, String>{};
        response.headers.forEach((name, values) {
          responseHeaders[name.toLowerCase()] = values.join(', ');
        });
        if (range && response.statusCode != 206) {
          _discard(response);
          request.abort();
          if (response.statusCode == 200) {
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
        final iterator = StreamIterator<List<int>>(response);
        operation.iterator = iterator;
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
        return BaiduHttpResponse(
          statusCode: response.statusCode,
          headers: responseHeaders,
          body: builder.takeBytes(),
        );
      }
    } catch (error) {
      final failure = BaiduErrorMapper.fromException(error, 'HTTP request');
      if (!dispatched &&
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
      timer.cancel();
      remove?.call();
      operation.cleanup();
      _active.remove(operation);
    }
  }
}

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
  _HttpOperation() {
    // A stop can occur between waits; always install an error observer.
    unawaited(_stopped.future.catchError((Object _) {}));
  }
  final Completer<void> _stopped = Completer<void>();
  HttpClientRequest? request;
  StreamIterator<List<int>>? iterator;
  bool ended = false;

  Future<T> wait<T>(Future<T> future, Duration timeout) async {
    final timer = Timer(
      timeout,
      () => stop(TimeoutException('HTTP idle deadline')),
    );
    try {
      return await Future.any([
        future,
        _stopped.future.then<T>((_) => throw StateError('Unreachable')),
      ]);
    } finally {
      timer.cancel();
    }
  }

  void stop(Object error) {
    if (ended) return;
    _stopped.completeError(error);
    cleanup();
  }

  void cleanup() {
    ended = true;
    try {
      request?.abort();
    } catch (_) {}
    final current = iterator;
    iterator = null;
    if (current != null) {
      unawaited(current.cancel().catchError((Object _) {}));
    }
  }
}
