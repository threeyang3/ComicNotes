import 'dart:async';
import 'dart:collection';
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

final _baiduFileTag = RegExp(r'^[0-9a-fA-F]{32}$');

/// The final hop is determined by the transport, never by a response header.
/// In particular, an ordinary OPDS server cannot opt into CDN-specific rules.
final class CatalogResponseHeaders extends UnmodifiableMapView<String, String> {
  CatalogResponseHeaders._(super.headers, this.fromBaiduCdn);
  final bool fromBaiduCdn;

  // Some Baidu nodes compare If-Match literally and reject HTTP quotes
  // around their unquoted tag. Keep this value distinct from a strong ETag.
  String? get bareBaiduFileTag {
    final raw = this['etag'];
    return fromBaiduCdn && raw != null && _baiduFileTag.hasMatch(raw)
        ? raw
        : null;
  }
}

/// A connection-scoped, demand-driven transport. Never retries credentials.
/// Only the built-in file endpoint may redirect to a trusted Baidu CDN.
/// All other requests are restricted to the configured origin.
final class CatalogHttpClient {
  CatalogHttpClient({
    required this.connection,
    this.authorizationProvider,
    this.allowTrustedBaiduRedirect = false,
    this.timeout = const Duration(seconds: 20),
    this.rangeStallDelay = const Duration(milliseconds: 950),
    this.rangeBackupInterval = const Duration(seconds: 10),
    this.totalTimeout = const Duration(seconds: 60),
    this.downloadTimeout = const Duration(minutes: 15),
    this.maxRedirects = 4,
  }) {
    if (timeout <= Duration.zero ||
        rangeStallDelay <= Duration.zero ||
        rangeBackupInterval <= Duration.zero ||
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
  final Duration rangeStallDelay;
  final Duration rangeBackupInterval;
  final Duration totalTimeout;
  final Duration downloadTimeout;
  final int maxRedirects;

  static const maxUriLength = 8192;
  static const _socketsPerHost = 4;
  static const _maxBackupBytes = 2 * 1024 * 1024;
  final _sinceBackup = Stopwatch();
  bool _backupActive = false;

  static final _baiduHost = RegExp(r'^[a-z0-9-]{1,32}\.baidupcs\.com$');
  static final _forbiddenBaiduQuery = RegExp(
    r'(?:access.?token|refresh.?token|authorization|cookie|password|secret|credential)',
    caseSensitive: false,
  );
  static const _baiduRedirectTtl = Duration(minutes: 5);
  final Map<Uri, ({Uri target, DateTime expires, bool screenImages})>
  _baiduRedirectCache = {};

  /// Capabilities belong to the authenticated file redirect, never to the
  /// storage node or an arbitrary OPDS feed.
  bool supportsScreenImages(Uri file) =>
      allowTrustedBaiduRedirect &&
      _baiduRedirectCache[file]?.screenImages == true;

  static bool isTrustedBaiduCdnUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.toString().length > maxUriLength ||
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
    ..maxConnectionsPerHost = _socketsPerHost
    ..connectionTimeout = timeout
    ..idleTimeout = const Duration(seconds: 15));

  void checkUri(Uri uri) {
    if (!const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.fragment.isNotEmpty ||
        uri.toString().length > maxUriLength ||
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
    void Function(CatalogResponseHeaders)? validateHeaders,
    void Function(int)? onProgress,
  }) => _buffered(
    uri,
    'GET',
    maxBytes,
    headers,
    cancellation,
    expectedStatus,
    validateHeaders,
    onProgress: onProgress,
  );

  /// A single version-pinned, bounded range. A stalled CDN connection can
  /// use one spare socket. Probes, feeds, downloads and other origins never
  /// enter the race, nor do two reads from the same client race at once.
  Future<CatalogHttpResponse> getFileRange(
    Uri uri, {
    required int offset,
    required int count,
    required String revision,
    void Function(int)? onProgress,
    required CancellationToken cancellation,
    required void Function(CatalogResponseHeaders) validateHeaders,
  }) async {
    final headers = {
      'Range': 'bytes=$offset-${offset + count - 1}',
      'If-Match': revision,
      'Accept-Encoding': 'identity',
    };
    final link = _baiduRedirectCache[uri];
    if (link == null ||
        !link.expires.isAfter(DateTime.now()) ||
        count > _maxBackupBytes ||
        rangeStallDelay >= timeout) {
      return _buffered(
        uri,
        'GET',
        count,
        headers,
        cancellation,
        206,
        validateHeaders,
        onProgress: onProgress,
      );
    }

    final stop = CancellationController();
    final detach = cancellation.onCancel(stop.cancel);
    final result = Completer<CatalogHttpResponse>();
    Timer? alarm;
    var racing = false;
    var pending = 0;
    (Object, StackTrace)? primaryFailure;

    // Only the primary can follow redirects or refresh an expired link.
    // A second socket may only request the same bytes at the pinned URL.
    late final void Function(int) progress;
    Future<void> fetch({required bool backup}) async {
      pending++;
      try {
        final response = await _buffered(
          uri,
          'GET',
          count,
          headers,
          stop.token,
          206,
          validateHeaders,
          directOnly: backup ? link.target : null,
          onProgress: backup ? onProgress : progress,
        );
        if (!result.isCompleted) result.complete(response);
      } catch (error, stack) {
        if (result.isCompleted) return;
        // Either socket can recover a transient CDN failure on the other.
        // A protocol error, version conflict, or rate limit always wins.
        final otherCanFinish =
            error is CatalogException &&
            (error.kind == CatalogErrorKind.offline ||
                error.kind == CatalogErrorKind.timeout ||
                error.kind == CatalogErrorKind.unavailable ||
                (backup && _unusableBackup(error.statusCode)));
        if (!otherCanFinish) {
          result.completeError(error, stack);
        } else if (pending == 1) {
          // An expired spare URL cannot refresh itself. Do not report it
          // as a missing file or revoked account after a transport error.
          final failure = primaryFailure ?? (error, stack);
          result.completeError(failure.$1, failure.$2);
        } else if (!backup) {
          primaryFailure = (error, stack);
        }
      } finally {
        pending--;
      }
    }

    void startBackup() {
      if (racing ||
          result.isCompleted ||
          stop.token.isCancelled ||
          _disposed ||
          _baiduRedirectCache[uri] != link ||
          !link.expires.isAfter(DateTime.now())) {
        return;
      }
      // Two pages may stall together. After one takes the spare the other
      // needs a wake-up even if no more bytes arrive to reset its timer.
      if (_sinceBackup.isRunning) {
        final remaining = rangeBackupInterval - _sinceBackup.elapsed;
        if (remaining > Duration.zero) {
          alarm = Timer(remaining, startBackup);
          return;
        }
      }
      if (_backupActive || _active.length >= _socketsPerHost) {
        // Recheck only if this read is still silent after another interval.
        alarm = Timer(rangeStallDelay, startBackup);
        return;
      }
      racing = _backupActive = true;
      _sinceBackup
        ..reset()
        ..start();
      unawaited(fetch(backup: true));
    }

    // A slow but moving stream should not compete against a second
    // transfer of the same bytes. Only sustained silence arms the spare.
    progress = (received) {
      onProgress?.call(received);
      if (racing || result.isCompleted) return;
      alarm?.cancel();
      if (received < count) alarm = Timer(rangeStallDelay, startBackup);
    };
    try {
      alarm = Timer(rangeStallDelay, startBackup);
      unawaited(fetch(backup: false));
      return await result.future.timeout(
        totalTimeout,
        onTimeout: () => throw _timedOut,
      );
    } finally {
      alarm?.cancel();
      detach();
      stop.cancel();
      if (racing) _backupActive = false;
    }
  }

  static bool _unusableBackup(int? status) =>
      const {301, 302, 303, 307, 308, 403, 404, 410}.contains(status) ||
      (status != null && status >= 500);

  Future<CatalogHttpResponse> head(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
    int expectedStatus = HttpStatus.ok,
    void Function(CatalogResponseHeaders)? validateHeaders,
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
    void Function(CatalogResponseHeaders)? validateHeaders, {
    Uri? directOnly,
    void Function(int)? onProgress,
  }) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    final operation = _begin(cancellation);
    final unregister = cancellation?.onCancel(() => operation.stop(_cancelled));
    final timer = Timer(totalTimeout, () => operation.stop(_timedOut));
    try {
      final result = directOnly == null
          ? await _open(uri, method, headers, operation)
          : (
              uri: directOnly,
              response: await _openOnce(
                directOnly,
                method,
                headers,
                operation,
                authorization: null,
                isTrustedBaidu: true,
              ),
              baidu: true,
            );
      final response = operation.response = result.response;
      final responseHeaders = _headers(response, result.baidu);
      _requireStatus(response, expectedStatus, fromBaiduCdn: result.baidu);
      validateHeaders?.call(responseHeaders);
      operation.check();
      if (method != 'HEAD' && response.contentLength > maxBytes) {
        throw _invalid(tr('响应超过大小限制'));
      }
      onProgress?.call(0);
      // A synchronous listener can cancel and discard the response before
      // the iterator starts. Do not listen to that response a second time.
      operation.check();
      final bytes = BytesBuilder(copy: false);
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      while (await operation.wait(
        iterator.moveNext(),
        timeout,
        cdn: result.baidu,
      )) {
        final chunk = iterator.current;
        if (chunk.length > maxBytes - bytes.length) {
          throw _invalid(tr('响应超过大小限制'));
        }
        bytes.add(chunk);
        if (chunk.isNotEmpty) onProgress?.call(bytes.length);
        operation.check();
      }
      operation.check();
      return CatalogHttpResponse(
        uri: result.uri,
        statusCode: response.statusCode,
        headers: responseHeaders,
        body: bytes.takeBytes(),
      );
    } catch (error) {
      operation.abort();
      // A closed spare connection is a transport failure. Keep the
      // original request and its normal error reporting intact.
      if (directOnly != null && error is HttpException) throw _offline;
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
    void Function(CatalogResponseHeaders)? validateHeaders,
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
      _requireStatus(response, HttpStatus.ok, fromBaiduCdn: result.baidu);
      final responseHeaders = _headers(response, result.baidu);
      if (responseHeaders.containsKey('content-range'))
        throw _invalid(tr('完整下载返回了分段响应'));
      final encoding = responseHeaders['content-encoding'];
      if (encoding != null && encoding.toLowerCase() != 'identity') {
        throw _invalid(tr('完整下载使用了不支持的传输编码'));
      }
      validateHeaders?.call(responseHeaders);
      operation.check();
      if (response.contentLength > maxBytes ||
          expectedLength != null &&
              response.contentLength >= 0 &&
              response.contentLength != expectedLength) {
        throw _invalid(tr('完整下载大小与预期不符'));
      }
      var count = 0;
      final iterator = operation.iterator = StreamIterator<List<int>>(response);
      while (await operation.wait(
        iterator.moveNext(),
        timeout,
        cdn: result.baidu,
      )) {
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

  Future<({Uri uri, HttpClientResponse response, bool baidu})> _open(
    Uri uri,
    String method,
    Map<String, String> headers,
    _CatalogOperation operation,
  ) async {
    checkUri(uri);
    final baiduFile =
        allowTrustedBaiduRedirect &&
        uri.scheme == 'https' &&
        uri.path == '/v1/opds/file';
    final cached = baiduFile ? _baiduRedirectCache[uri] : null;
    final cachedTarget =
        cached != null && cached.expires.isAfter(DateTime.now())
        ? cached.target
        : null;
    var onCdn = cachedTarget != null;
    var screenImages = false;
    var current = cachedTarget ?? uri;
    var refreshed = false;
    var redirects = 0;
    // A cache hit never reads credentials. Only the original trusted origin
    // can receive a session, including a bounded refresh of a stale link.
    late final authorization = operation.wait(
      Future<String?>.sync(() => authorizationProvider?.call()),
      timeout,
    );
    while (true) {
      operation.check();
      if (!onCdn) checkUri(current);
      final response = await _openOnce(
        current,
        method,
        headers,
        operation,
        authorization: onCdn ? null : await authorization,
        isTrustedBaidu: onCdn,
      );
      final status = response.statusCode;
      if (onCdn && const {403, 404, 410}.contains(status)) {
        if (_baiduRedirectCache[uri]?.target == current) {
          _baiduRedirectCache.remove(uri);
        }
        // The origin also caches signed links. Ask it once for a fresh link
        // using only the original URI, keeping the same Range and If-Match.
        if (!refreshed && uri.queryParameters['refresh'] != '1') {
          _discard(response);
          operation.request = null;
          refreshed = true;
          onCdn = false;
          current = uri.replace(
            queryParameters: {...uri.queryParametersAll, 'refresh': '1'},
          );
          continue;
        }
      }
      if (!const {301, 302, 303, 307, 308}.contains(status)) {
        if (onCdn &&
            (status == HttpStatus.ok || status == HttpStatus.partialContent) &&
            (cachedTarget != current || refreshed)) {
          _baiduRedirectCache.remove(uri);
          if (_baiduRedirectCache.length >= 64) {
            _baiduRedirectCache.remove(_baiduRedirectCache.keys.first);
          }
          _baiduRedirectCache[uri] = (
            target: current,
            expires: DateTime.now().add(_baiduRedirectTtl),
            screenImages: screenImages,
          );
        }
        operation.response = response;
        return (uri: current, response: response, baidu: onCdn);
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      final advertised =
          baiduFile &&
          !onCdn &&
          status == HttpStatus.found &&
          current.path == uri.path &&
          response.headers['x-manjian-page-widths']?.join(',') == '800,1024';
      _discard(response);
      operation.request?.abort();
      operation.request = null;
      if ((allowTrustedBaiduRedirect && uri.path == '/v1/opds/page') ||
          location == null ||
          redirects++ >= maxRedirects) {
        throw _invalid(tr('重定向无效或次数过多'));
      }
      try {
        current = current.resolve(location);
      } on FormatException {
        throw _invalid(tr('重定向地址无效'));
      }
      final nextIsCdn = baiduFile && isTrustedBaiduCdnUri(current);
      if (!onCdn) screenImages = advertised && nextIsCdn;
      if (onCdn && !nextIsCdn) {
        throw CatalogException(
          kind: CatalogErrorKind.unsafeUrl,
          message: tr('在线书库资源跳转到了另一来源，已停止请求'),
        );
      }
      onCdn = nextIsCdn;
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
      cdn: isTrustedBaidu,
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
      // The page renderer pins the same literal revision as the CDN.
      final quote =
          !isTrustedBaidu &&
          current.path != '/v1/opds/page' &&
          allowTrustedBaiduRedirect &&
          name == HttpHeaders.ifMatchHeader &&
          _baiduFileTag.hasMatch(header.value);
      request.headers.set(
        header.key,
        quote ? '"${header.value}"' : header.value,
      );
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
      cdn: isTrustedBaidu,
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

  void _requireStatus(
    HttpClientResponse response,
    int expected, {
    bool fromBaiduCdn = false,
  }) {
    if (response.statusCode == expected) return;
    final status = response.statusCode;
    final kind = switch (status) {
      401 => CatalogErrorKind.unauthorized,
      403 => CatalogErrorKind.forbidden,
      404 || 410 => CatalogErrorKind.notFound,
      429 => CatalogErrorKind.rateLimited,
      500 ||
      502 ||
      503 ||
      504 when fromBaiduCdn => CatalogErrorKind.unavailable,
      _ => CatalogErrorKind.invalidResponse,
    };
    final message = switch (kind) {
      CatalogErrorKind.unauthorized => tr('在线书库需要重新登录'),
      CatalogErrorKind.forbidden => tr('当前账号没有此资源的访问权限'),
      CatalogErrorKind.notFound => tr('来源中的资源已不可用，已保存记录仍会保留'),
      CatalogErrorKind.rateLimited => tr('服务器暂时限制请求，请稍后重试'),
      CatalogErrorKind.unavailable => tr('在线书库响应无法读取'),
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

  CatalogResponseHeaders _headers(HttpClientResponse response, bool baidu) {
    final headers = <String, String>{};
    response.headers.forEach(
      (name, values) => headers[name.toLowerCase()] = values.join(', '),
    );
    return CatalogResponseHeaders._(headers, baidu);
  }

  Object _mapError(Object error) {
    if (error is CatalogException || error is SourceException) return error;
    if (error is TimeoutException) return _timedOut;
    if (error is SocketException || error is HandshakeException)
      return _offline;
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
CatalogException get _offline => CatalogException(
  kind: CatalogErrorKind.offline,
  message: tr('无法连接在线书库，请检查网络或证书'),
);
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

  Future<T> wait<T>(
    Future<T> future,
    Duration timeout, {
    bool cdn = false,
  }) async {
    check();
    final stopped = Completer<T>();
    _onStop = stopped.completeError;
    final timer = Timer(timeout, () => stop(_timedOut));
    try {
      final value = await Future.any([future, stopped.future]);
      check();
      return value;
    } on HttpException {
      // dart:io reports a closed socket before the complete headers or
      // body as HttpException. Only convert transport failures here.
      // Status, version, and range validation run outside these waits.
      if (!cdn) rethrow;
      throw _offline;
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
