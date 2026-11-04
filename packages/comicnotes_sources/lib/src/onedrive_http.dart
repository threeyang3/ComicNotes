import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cancellation.dart';
import 'source_exception.dart';

final class OneDriveResponse {
  const OneDriveResponse(this.status, this.headers, this.bytes);

  final int status;
  final Map<String, String> headers;
  final Uint8List bytes;

  Map<String, Object?> jsonObject() {
    try {
      final value = jsonDecode(utf8.decode(bytes));
      if (value is Map<String, Object?>) return value;
    } on FormatException {
      // Avoid putting response data into diagnostics.
    }
    throw oneDriveProtocol('Invalid OneDrive response');
  }
}

SourceException oneDriveProtocol(String message) => SourceException(
  kind: SourceErrorKind.protocol,
  message: message,
  retryable: false,
);

SourceException oneDriveStatus(int status) => switch (status) {
  401 => const SourceException(
    kind: SourceErrorKind.unauthorized,
    message: 'OneDrive authorization expired',
    retryable: false,
  ),
  403 => const SourceException(
    kind: SourceErrorKind.forbidden,
    message: 'OneDrive access denied',
    retryable: false,
  ),
  404 => const SourceException(
    kind: SourceErrorKind.notFound,
    message: 'OneDrive item not found',
    retryable: false,
  ),
  408 || 504 => const SourceException(
    kind: SourceErrorKind.timeout,
    message: 'OneDrive request timed out',
    retryable: true,
  ),
  429 || >= 500 => const SourceException(
    kind: SourceErrorKind.unavailable,
    message: 'OneDrive is temporarily unavailable',
    retryable: true,
  ),
  _ => oneDriveProtocol('Unexpected OneDrive HTTP status'),
};

final class OneDriveHttp {
  OneDriveHttp({int? loopbackPort})
    : graphOrigin = loopbackPort == null
          ? Uri.https('graph.microsoft.com')
          : Uri.http('127.0.0.1:$loopbackPort'),
      identityOrigin = loopbackPort == null
          ? Uri.https('login.microsoftonline.com')
          : Uri.http('127.0.0.1:$loopbackPort');

  final Uri graphOrigin;
  final Uri identityOrigin;
  final _client = HttpClient()..autoUncompress = false;
  bool _closed = false;

  bool sameOrigin(Uri uri, Uri origin) =>
      uri.scheme == origin.scheme &&
      uri.host == origin.host &&
      uri.port == origin.port &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  void dispose() {
    _closed = true;
    _client.close(force: true);
  }

  Future<OneDriveResponse> request(
    Uri uri, {
    Map<String, String> headers = const {},
    Map<String, String>? form,
    Set<int> readStatuses = const {200},
    int maxBytes = 4 * 1024 * 1024,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (_closed) throw StateError('OneDrive connection is closed');
    final lifetime = CancellationController();
    final unregister = cancellation?.onCancel(lifetime.cancel);
    var timedOut = false;
    final timeout = Timer(const Duration(seconds: 45), () {
      timedOut = true;
      lifetime.cancel();
    });
    HttpClientRequest? request;
    HttpClientResponse? response;
    StreamIterator<List<int>>? iterator;
    var readToEnd = false;
    try {
      final pendingRequest = await lifetime.token.wait<HttpClientRequest>(
        _client.openUrl(form == null ? 'GET' : 'POST', uri).then((pending) {
          if (lifetime.token.isCancelled) pending.abort();
          return pending;
        }),
      );
      request = pendingRequest;
      lifetime.token.throwIfCancelled();
      pendingRequest.followRedirects = false;
      pendingRequest.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      headers.forEach(pendingRequest.headers.set);
      if (form != null) {
        pendingRequest.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
          charset: 'utf-8',
        );
        pendingRequest.write(Uri(queryParameters: form).query);
      }
      final openedResponse = await lifetime.token.wait<HttpClientResponse>(
        pendingRequest.close().then((opened) {
          if (lifetime.token.isCancelled) {
            unawaited(opened.listen(null).cancel());
          } else {
            response = opened;
          }
          return opened;
        }),
      );
      lifetime.token.throwIfCancelled();
      final responseHeaders = <String, String>{};
      openedResponse.headers.forEach((key, values) {
        responseHeaders[key] = values.join(', ');
      });
      final body = BytesBuilder(copy: false);
      if (readStatuses.contains(openedResponse.statusCode)) {
        if (openedResponse.contentLength > maxBytes) {
          throw oneDriveProtocol('OneDrive response exceeds byte limit');
        }
        iterator = StreamIterator(openedResponse);
        while (await lifetime.token.wait(iterator.moveNext())) {
          final chunk = iterator.current;
          if (chunk.length > maxBytes - body.length) {
            throw oneDriveProtocol('OneDrive response exceeds byte limit');
          }
          body.add(chunk);
        }
        readToEnd = true;
      }
      return OneDriveResponse(
        openedResponse.statusCode,
        responseHeaders,
        body.takeBytes(),
      );
    } on SourceException {
      if (timedOut) throw oneDriveStatus(408);
      rethrow;
    } on SocketException {
      cancellation?.throwIfCancelled();
      throw const SourceException(
        kind: SourceErrorKind.offline,
        message: 'OneDrive network connection failed',
        retryable: true,
      );
    } on HandshakeException {
      throw oneDriveProtocol('OneDrive secure connection failed');
    } on HttpException {
      cancellation?.throwIfCancelled();
      throw oneDriveProtocol('Incomplete OneDrive HTTP response');
    } finally {
      timeout.cancel();
      unregister?.call();
      if (iterator != null) {
        unawaited(iterator.cancel());
      } else {
        final discarded = response;
        if (discarded != null) unawaited(discarded.listen(null).cancel());
      }
      if (!readToEnd) request?.abort();
    }
  }

  Future<OneDriveResponse> graphGet(
    Uri uri,
    String accessToken, {
    Set<int> readStatuses = const {200},
    CancellationToken? cancellation,
  }) {
    if (!sameOrigin(uri, graphOrigin)) {
      throw oneDriveProtocol('Untrusted Microsoft Graph destination');
    }
    return request(
      uri,
      headers: {
        HttpHeaders.acceptHeader: 'application/json',
        HttpHeaders.authorizationHeader: 'Bearer $accessToken',
      },
      readStatuses: readStatuses,
      cancellation: cancellation,
    );
  }
}
