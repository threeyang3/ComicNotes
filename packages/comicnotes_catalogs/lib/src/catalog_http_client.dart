import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'catalog_exception.dart';
import 'catalog_models.dart';

typedef CatalogAuthorizationProvider = FutureOr<String?> Function();

final class CatalogHttpResponse {
  const CatalogHttpResponse({
    required this.uri,
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  final Uri uri;
  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;
  String? header(String name) => headers[name.toLowerCase()];
}

/// A connection-scoped, demand-driven transport. Never retries credentials.
/// Every URL, including redirects, must stay on the explicitly configured origin.
final class CatalogHttpClient {
  CatalogHttpClient({
    required this.connection,
    this.authorizationProvider,
    this.allowTrustedBaiduRedirect = false,
    this.timeout = const Duration(seconds: 20),
    this.totalTimeout = const Duration(seconds: 60),
    this.downloadTimeout = const Duration(minutes: 15),
    this.maxRedirects = 4,
  }) {
    if (timeout <= Duration.zero ||
        totalTimeout <= Duration.zero ||
        downloadTimeout <= Duration.zero ||
        maxRedirects < 0 ||
        maxRedirects > 8) {
      throw ArgumentError('Catalog HTTP limits must be positive and bounded');
    }
    checkUri(connection.uri);
  }

  final CatalogConnection connection;
  final CatalogAuthorizationProvider? authorizationProvider;
  final bool allowTrustedBaiduRedirect;
  final Duration timeout;
  final Duration totalTimeout;
  final Duration downloadTimeout;
  final int maxRedirects;

  static final _baiduHost = RegExp(r'^[a-z0-9-]{1,32}\.baidupcs\.com$');
  static final _forbiddenBaiduQuery = RegExp(
    r'(?:access.?token|refresh.?token|authorization|cookie|password|secret|credential)',
    caseSensitive: false,
  );
  static const _baiduRedirectTtl = Duration(minutes: 5);
  final Map<Uri, ({Uri target, DateTime expires})> _baiduRedirectCache = {};

  static bool isTrustedBaiduCdnUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.toString().length > 8192 ||
        !_baiduHost.hasMatch(uri.host)) {
      return false;
    }
    for (final key in uri.queryParameters.keys) {
      if (_forbiddenBaiduQuery.hasMatch(key)) return false;
    }
    return true;
  }

  // Created on first operation, so merely listing saved connections is inert.
  HttpClient? _client;
  final Set<_CatalogOperation> _active = {};
  bool _disposed = false;
  DateTime? _notBefore;

  HttpClient get _http => _client ??= (HttpClient()
    ..maxConnectionsPerHost = 4
    ..connectionTimeout = timeout
    ..idleTimeout = const Duration(seconds: 15));

  void checkUri(Uri uri) {
    if (!const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.toString().length > 8192 ||
        uri.pathSegments.any(
          (segment) =>
              segment == '..' ||
              segment.contains('\\') ||
              segment.contains('\u0000'),
        )) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('在线书库地址不受支持'),
      );
    }
    if (uri.scheme == 'http' && !connection.allowInsecureHttp) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('此连接尚未允许明文 HTTP'),
      );
    }
    final configured = connection.uri;
    if (uri.scheme != configured.scheme ||
        uri.host != configured.host ||
        uri.port != configured.port) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('在线书库资源跳转到了另一来源，已停止请求'),
      );
    }
  }

  Future<CatalogHttpResponse> get(
    Uri uri, {
    int maxBytes = 2 * 1024 * 1024,
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
    int expectedStatus = HttpStatus.ok,
    void Function(Map<String, String>)? validateHeaders,
  }) => _buffered(
    uri,
    'GET',
    maxBytes,
    headers,
    cancellation,
    expectedStatus,
    validateHeaders,
  );

  Future<CatalogHttpResponse> head(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
    int expectedStatus = HttpStatus.ok,
    void Function(Map<String, String>)? validateHeaders,
  }) => _buffered(
    uri,
    'HEAD',
    0,
    headers,
    cancellation,
    expectedStatus,
    validateHeaders,
  );

  Future<CatalogHttpResponse> _buffered(
    Uri uri,
    String method,
    int maxBytes,
    Map<String, String> headers,
    CancellationToken? cancellation,
    int expectedStatus,
    void Function(Map<String, String>)? validateHeaders,
  ) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final operation = _begin(cancellation);
    final unregister = cancellation?.onCancel(() => operation.stop(_cancelled));
    final timer = Timer(totalTimeout, () => operation.stop(_timedOut));
    try {
      final result = await _open(uri, method, headers, operation);
      final response = result.response;
      final responseHeaders = _headers(response);
      _requireStatus(response, expectedStatus);
      validateHeaders?.call(responseHeaders);
      if (method != 'HEAD' && response.contentLength > maxBytes) {
        throw _invalid(tr('响应超过大小限制'));
      }
      final bytes = BytesBuilder(copy: false);
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      while (await operation.wait(iterator.moveNext(), timeout)) {
        final chunk = iterator.current;
        if (chunk.length > maxBytes - bytes.length) {
          throw _invalid(tr('响应超过大小限制'));
        }
        bytes.add(chunk);
      }
      operation.check();
      return CatalogHttpResponse(
        uri: result.uri,
        statusCode: response.statusCode,
        headers: Map.unmodifiable(responseHeaders),
        body: bytes.takeBytes(),
      );
    } catch (error) {
      operation.abort();
      throw _mapError(error);
    } finally {
      timer.cancel();
      unregister?.call();
      operation.finish();
      _active.remove(operation);
    }
  }

  /// A bounded whole-file stream for the existing download queue. It neither
  /// writes files nor changes library membership. Partial publication is the
  /// caller's responsibility; no chunk is yielded after cancellation.
  Stream<List<int>> streamDownload(
    Uri uri, {
    required int maxBytes,
    int? expectedLength,
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
    void Function(Map<String, String>)? validateHeaders,
  }) async* {
    if (maxBytes < 1 ||
        expectedLength != null &&
            (expectedLength < 0 || expectedLength > maxBytes)) {
      throw ArgumentError('Invalid download byte budget');
    }
    final operation = _begin(cancellation);
    final unregister = cancellation?.onCancel(() => operation.stop(_cancelled));
    final timer = Timer(downloadTimeout, () => operation.stop(_timedOut));
    var completed = false;
    try {
      final result = await _open(uri, 'GET', {
        ...headers,
        'Accept-Encoding': 'identity',
      }, operation);
      final response = result.response;
      _requireStatus(response, HttpStatus.ok);
      final responseHeaders = _headers(response);
      if (responseHeaders.containsKey('content-range'))
        throw _invalid(tr('完整下载返回了分段响应'));
      final encoding = responseHeaders['content-encoding'];
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        throw _invalid(tr('完整下载使用了不支持的传输编码'));
      }
      validateHeaders?.call(responseHeaders);
      if (response.contentLength > maxBytes ||
          expectedLength != null &&
              response.contentLength >= 0 &&
              response.contentLength != expectedLength) {
        throw _invalid(tr('完整下载大小与预期不符'));
      }
      var count = 0;
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      while (await operation.wait(iterator.moveNext(), timeout)) {
        final chunk = iterator.current;
        if (chunk.length > maxBytes - count) throw _invalid(tr('完整下载超过大小限制'));
        count += chunk.length;
        if (expectedLength != null && count > expectedLength)
          throw _invalid(tr('完整下载大小与预期不符'));
        yield chunk;
        operation.check();
      }
      if (expectedLength != null && count != expectedLength)
        throw _invalid(tr('完整下载未完成'));
      completed = true;
    } catch (error) {
      throw _mapError(error);
    } finally {
      if (!completed) operation.abort();
      timer.cancel();
      unregister?.call();
      operation.finish();
      _active.remove(operation);
    }
  }

  Future<({Uri uri, HttpClientResponse response})> _open(
    Uri uri,
    String method,
    Map<String, String> headers,
    _CatalogOperation operation,
  ) async {
    checkUri(uri);
    final now = DateTime.now();
    if (allowTrustedBaiduRedirect) {
      final cached = _baiduRedirectCache[uri];
      if (cached != null && cached.expires.isAfter(now)) {
        final direct = await _openOnce(
          cached.target,
          method,
          headers,
          operation,
          authorization: null,
          isTrustedBaidu: true,
        );
        if (!const {
          301,
          302,
          303,
          307,
          308,
          403,
          404,
          410,
        }.contains(direct.statusCode)) {
          operation.response = direct;
          return (uri: cached.target, response: direct);
        }
        _discard(direct);
        _baiduRedirectCache.remove(uri);
      }
    }

    var current = uri;
    var isTrustedBaidu = false;
    final authorization = await operation.wait(
      Future<String?>.sync(() => authorizationProvider?.call()),
      timeout,
    );
    for (var redirects = 0; ; redirects++) {
      if (isTrustedBaidu) {
        if (!allowTrustedBaiduRedirect || !isTrustedBaiduCdnUri(current)) {
          throw CatalogException(
            kind: CatalogErrorKind.unsafeUrl,
            message: tr('在线书库资源跳转到了另一来源，已停止请求'),
          );
        }
      } else {
        checkUri(current);
      }
      operation.check();
      final response = await _openOnce(
        current,
        method,
        headers,
        operation,
        authorization: isTrustedBaidu ? null : authorization,
        isTrustedBaidu: isTrustedBaidu,
      );
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        if (isTrustedBaidu &&
            (response.statusCode == HttpStatus.ok ||
                response.statusCode == HttpStatus.partialContent)) {
          if (_baiduRedirectCache.length >= 64) {
            _baiduRedirectCache.remove(_baiduRedirectCache.keys.first);
          }
          _baiduRedirectCache[uri] = (
            target: current,
            expires: DateTime.now().add(_baiduRedirectTtl),
          );
        }
        operation.response = response;
        return (uri: current, response: response);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      _discard(response);
      operation.request?.abort();
      operation.request = null;
      if (location == null || redirects >= maxRedirects)
        throw _invalid(tr('重定向无效或次数过多'));
      try {
        current = current.resolve(location);
      } on FormatException {
        throw _invalid(tr('重定向地址无效'));
      }
      isTrustedBaidu =
          allowTrustedBaiduRedirect && isTrustedBaiduCdnUri(current);
    }
  }

  Future<HttpClientResponse> _openOnce(
    Uri current,
    String method,
    Map<String, String> headers,
    _CatalogOperation operation, {
    required String? authorization,
    required bool isTrustedBaidu,
  }) async {
    final request = await operation.wait(
      _http.openUrl(method, current).then((request) {
        if (operation.ended) request.abort();
        return request;
      }),
      timeout,
    );
    operation.request = request;
    request.followRedirects = false;
    request.persistentConnection = true;
    request.headers.set(
      HttpHeaders.userAgentHeader,
      isTrustedBaidu ? 'pan.baidu.com' : 'ComicNotes/OPDS',
    );
    for (final header in headers.entries) {
      final name = header.key.toLowerCase();
      if (const {
        'authorization',
        'cookie',
        'host',
        'proxy-authorization',
      }.contains(name)) {
        throw CatalogException(
          kind: CatalogErrorKind.unsafeUrl,
          message: tr('请求包含不允许的认证或主机覆盖'),
        );
      }
      request.headers.set(header.key, header.value);
    }
    if (!isTrustedBaidu && authorization != null && authorization.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, authorization);
    }
    return operation.wait(
      request.close().then((response) {
        if (operation.ended) _discard(response);
        return response;
      }),
      timeout,
    );
  }

  _CatalogOperation _begin(CancellationToken? cancellation) {
    cancellation?.throwIfCancelled();
    if (_disposed) throw _cancelled;
    final remaining = _notBefore?.difference(DateTime.now());
    if (remaining != null && remaining > Duration.zero) {
      throw CatalogException(
        kind: CatalogErrorKind.rateLimited,
        message: tr('服务器要求暂缓请求，请稍后重试'),
        statusCode: 429,
        retryAfter: remaining,
      );
    }
    if (_active.length >= 32) {
      throw CatalogException(
        kind: CatalogErrorKind.unavailable,
        message: tr('当前在线请求过多，请稍后重试'),
      );
    }
    final operation = _CatalogOperation();
    _active.add(operation);
    return operation;
  }

  void _requireStatus(HttpClientResponse response, int expected) {
    if (response.statusCode == expected) return;
    final status = response.statusCode;
    final kind = switch (status) {
      401 => CatalogErrorKind.unauthorized,
      403 => CatalogErrorKind.forbidden,
      404 || 410 => CatalogErrorKind.notFound,
      429 => CatalogErrorKind.rateLimited,
      _ => CatalogErrorKind.invalidResponse,
    };
    final message = switch (kind) {
      CatalogErrorKind.unauthorized => tr('在线书库需要重新登录'),
      CatalogErrorKind.forbidden => tr('当前账号没有此资源的访问权限'),
      CatalogErrorKind.notFound => tr('来源中的资源已不可用，已保存记录仍会保留'),
      CatalogErrorKind.rateLimited => tr('服务器暂时限制请求，请稍后重试'),
      _ =>
        expected == HttpStatus.partialContent && status == HttpStatus.ok
            ? tr('服务器不支持分段读取，需要明确准备完整文件')
            : tr('服务器返回了不支持的响应'),
    };
    Duration? retryAfter;
    final value = response.headers.value(HttpHeaders.retryAfterHeader);
    if (value != null) {
      final seconds = int.tryParse(value);
      if (seconds != null && seconds >= 0) {
        retryAfter = Duration(seconds: seconds.clamp(0, 86400));
      } else {
        try {
          final duration = HttpDate.parse(
            value,
          ).difference(DateTime.now().toUtc());
          if (!duration.isNegative)
            retryAfter = Duration(seconds: duration.inSeconds.clamp(0, 86400));
        } on FormatException {
          /* Untrusted optional header. */
        }
      }
    }
    if (status == 429 && retryAfter != null) {
      _notBefore = DateTime.now().add(retryAfter);
    }
    throw CatalogException(
      kind: kind,
      message: message,
      statusCode: status,
      retryAfter: retryAfter,
    );
  }

  Map<String, String> _headers(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach(
      (name, values) => headers[name.toLowerCase()] = values.join(', '),
    );
    return headers;
  }

  Object _mapError(Object error) {
    if (error is CatalogException || error is SourceException) return error;
    if (error is TimeoutException) return _timedOut;
    if (error is SocketException || error is HandshakeException) {
      return CatalogException(
        kind: CatalogErrorKind.offline,
        message: tr('无法连接在线书库，请检查网络或证书'),
      );
    }
    return _invalid(tr('在线书库响应无法读取'));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final operation in _active.toList()) {
      operation.stop(_cancelled);
    }
    _client?.close(force: true);
  }
}

CatalogException get _cancelled =>
    CatalogException(kind: CatalogErrorKind.cancelled, message: tr('在线请求已取消'));
CatalogException get _timedOut =>
    CatalogException(kind: CatalogErrorKind.timeout, message: tr('在线请求超时'));
CatalogException _invalid(String message) =>
    CatalogException(kind: CatalogErrorKind.invalidResponse, message: message);

void _discard(HttpClientResponse response) {
  unawaited(
    response
        .listen(null, onError: (Object _) {})
        .cancel()
        .catchError((Object _) {}),
  );
}

final class _CatalogOperation {
  HttpClientRequest? request;
  HttpClientResponse? response;
  StreamIterator<List<int>>? iterator;
  Object? _error;
  void Function(Object)? _onStop;
  bool ended = false;
  bool _aborted = false;

  void check() {
    if (_error case final error?) throw error;
  }

  Future<T> wait<T>(Future<T> future, Duration timeout) async {
    check();
    final stopped = Completer<T>();
    _onStop = stopped.completeError;
    final timer = Timer(timeout, () => stop(_timedOut));
    try {
      final value = await Future.any([future, stopped.future]);
      check();
      return value;
    } finally {
      _onStop = null;
      timer.cancel();
    }
  }

  void stop(Object error) {
    if (ended) return;
    _error = error;
    _onStop?.call(error);
    abort();
  }

  void abort() {
    if (_aborted) return;
    _aborted = true;
    ended = true;
    try {
      request?.abort();
    } catch (_) {
      /* Keep the original failure. */
    }
    if (iterator == null && response != null) _discard(response!);
    final current = iterator;
    iterator = null;
    if (current != null) unawaited(current.cancel().catchError((Object _) {}));
  }

  void finish() {
    ended = true;
    final current = iterator;
    iterator = null;
    if (current != null) unawaited(current.cancel().catchError((Object _) {}));
  }
}
