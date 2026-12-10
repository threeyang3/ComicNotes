part of '../comicnotes_source_115.dart';

const _downloadUserAgent = 'Manjian/1.0 (115 Open Platform)';
const _redirectCodes = {301, 302, 303, 307, 308};

bool _secureUri(Uri uri) =>
    uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty;

SourceException _networkError(Object error) => switch (error) {
  SourceException() => error,
  TimeoutException() => _timeout,
  HandshakeException() => _unavailable,
  SocketException() || HttpException() => _offline,
  _ => _protocol,
};

final class _Pan115Http {
  _Pan115Http({HttpClient? client, required this.timeout})
    : _client = client ?? HttpClient(),
      _ownsClient = client == null {
    if (_ownsClient) _client.autoUncompress = false;
  }

  final HttpClient _client;
  final bool _ownsClient;
  final Duration timeout;

  void close() {
    if (_ownsClient) _client.close(force: true);
  }

  Future<_Pan115Response> _open(
    Uri uri,
    CancellationToken cancellation, {
    required Map<String, String> headers,
    Map<String, String>? form,
    Future<void> Function()? beforeDispatch,
  }) async {
    if (!_secureUri(uri)) throw _protocol;
    cancellation.throwIfCancelled();
    HttpClientRequest? request;
    var abandoned = false;
    final remove = cancellation.onCancel(() => request?.abort());
    try {
      await cancellation.wait(
        _client
            .openUrl(form == null ? 'GET' : 'POST', uri)
            .then((opened) {
              request = opened;
              if (abandoned) opened.abort();
            })
            .timeout(timeout),
      );
      final active = request!;
      active.followRedirects = false;
      headers.forEach(active.headers.set);
      if (form != null) {
        final encoded = utf8.encode(Uri(queryParameters: form).query);
        active.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        active.contentLength = encoded.length;
        if (beforeDispatch != null) {
          await beforeDispatch();
          cancellation.throwIfCancelled();
        }
        active.add(encoded);
      }
      final response = await cancellation.wait(active.close().timeout(timeout));
      return _Pan115Response(response, cancellation, timeout);
    } catch (error) {
      abandoned = true;
      request?.abort();
      cancellation.throwIfCancelled();
      if (error is AccountException) rethrow;
      throw _networkError(error);
    } finally {
      remove();
    }
  }

  Future<Map<String, Object?>> json(
    Uri uri,
    CancellationToken cancellation, {
    String? accessToken,
    Map<String, String>? form,
    bool refreshing = false,
    Future<void> Function()? beforeDispatch,
  }) async {
    final response = await _open(
      uri,
      cancellation,
      headers: {
        HttpHeaders.acceptHeader: 'application/json',
        HttpHeaders.acceptEncodingHeader: 'identity',
        if (accessToken != null)
          HttpHeaders.authorizationHeader: 'Bearer $accessToken',
        if (uri.path == '/open/ufile/downurl')
          HttpHeaders.userAgentHeader: _downloadUserAgent,
      },
      form: form,
      beforeDispatch: beforeDispatch,
    );
    try {
      // Refresh errors can carry a provider code even on an HTTP error.
      if (response.status != 200 && !refreshing) {
        throw _apiHttpError(response.status);
      }
      final bytes = BytesBuilder(copy: false);
      while (await response.moveNext()) {
        if (response.bytes.length > 8 * 1024 * 1024 - bytes.length) {
          throw _protocol;
        }
        bytes.add(response.bytes);
      }
      final Object? data;
      try {
        data = jsonDecode(utf8.decode(bytes.takeBytes()));
      } on FormatException {
        throw response.status == 200
            ? _protocolWith(tr('返回内容无法解析'))
            : _apiHttpError(response.status);
      }
      if (data is! Map<String, Object?>) throw _protocol;
      if (response.status != 200 && _providerCode(data) == null) {
        throw _apiHttpError(response.status);
      }
      return data;
    } on SourceException catch (error) {
      if (refreshing &&
          response.status == 200 &&
          error.kind != SourceErrorKind.cancelled) {
        // A successful status may mean that the provider already rotated the
        // pair. An unreadable response cannot prove the old token is usable.
        throw const AccountException(AccountProblem.repairRequired);
      }
      rethrow;
    } finally {
      await response.close();
    }
  }

  Future<_Pan115Response> content(
    Uri uri,
    CancellationToken cancellation, {
    String? range,
  }) async {
    var target = uri;
    for (var redirects = 0; ; redirects++) {
      final response = await _open(
        target,
        cancellation,
        headers: {
          HttpHeaders.acceptEncodingHeader: 'identity',
          HttpHeaders.userAgentHeader: _downloadUserAgent,
          if (range != null) HttpHeaders.rangeHeader: range,
        },
      );
      if (!_redirectCodes.contains(response.status)) return response;
      try {
        final location = response.header(HttpHeaders.locationHeader);
        if (location == null || redirects == 5) throw _protocol;
        try {
          target = target.resolve(location);
        } on FormatException {
          throw _protocol;
        }
      } finally {
        await response.close();
      }
    }
  }
}

final class _Pan115Response {
  _Pan115Response(
    HttpClientResponse response,
    this._cancellation,
    this._timeout,
  ) : _iterator = StreamIterator(response),
      _response = response {
    _removeCancellation = _cancellation.onCancel(() => unawaited(close()));
  }

  final HttpClientResponse _response;
  final StreamIterator<List<int>> _iterator;
  final CancellationToken _cancellation;
  final Duration _timeout;
  void Function()? _removeCancellation;
  Future<void>? _closing;
  bool _started = false;

  int get status => _response.statusCode;
  List<int> get bytes => _iterator.current;

  String? header(String key) {
    final values = _response.headers[key];
    if (values == null || values.isEmpty) return null;
    if (values.length != 1) throw _protocol;
    return values.single;
  }

  Future<bool> moveNext() async {
    _cancellation.throwIfCancelled();
    try {
      _started = true;
      return await _cancellation.wait(_iterator.moveNext().timeout(_timeout));
    } catch (error) {
      _cancellation.throwIfCancelled();
      throw _networkError(error);
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _removeCancellation?.call();
    // A rejected response may not have been listened to yet.
    try {
      if (_started) {
        await _iterator.cancel();
      } else {
        await _response.listen(null, onError: (Object _) {}).cancel();
      }
    } catch (_) {
      // Stream cleanup must not replace a classified read error.
    }
  }
}

SourceException _apiHttpError(int status) => switch (status) {
  401 => _unauthorized,
  403 => _forbidden,
  408 => _timeout,
  429 || >= 500 => _unavailable,
  >= 100 && <= 599 => _protocolWith('HTTP $status'),
  _ => _protocol,
};
