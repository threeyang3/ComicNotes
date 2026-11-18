import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// A user-selected reference image, never a replacement for library metadata.
final class SeriesArtworkCandidate {
  const SeriesArtworkCandidate({
    required this.id,
    required this.title,
    this.secondaryTitle,
    required this.pageUri,
    required this.thumbnailUri,
    required this.imageUri,
    this.width,
    this.height,
  });

  final String id;
  final String title;
  final String? secondaryTitle;
  final Uri pageUri;
  final Uri thumbnailUri;
  final Uri imageUri;
  final int? width;
  final int? height;
  String get provider => 'Kitsu';
}

enum SeriesArtworkErrorKind {
  cancelled,
  timeout,
  rateLimited,
  offline,
  unsafeUrl,
  invalidResponse,
  tooLarge,
  unavailable,
  invalidQuery,
}

final class SeriesArtworkException implements Exception {
  const SeriesArtworkException({
    required this.kind,
    required this.message,
    this.statusCode,
    this.retryAfter,
  });

  final SeriesArtworkErrorKind kind;
  final String message;
  final int? statusCode;
  final Duration? retryAfter;

  @override
  String toString() => message;
}

/// The small streaming boundary also permits deterministic, offline tests.
abstract interface class SeriesArtworkTransport {
  SeriesArtworkRequest get(Uri uri, {required Map<String, String> headers});
  void dispose();
}

abstract interface class SeriesArtworkRequest {
  Future<SeriesArtworkResponse> get response;
  void abort();
}

final class SeriesArtworkResponse {
  SeriesArtworkResponse({
    required this.statusCode,
    required this.body,
    Map<String, String> headers = const {},
    this.contentLength = -1,
  }) : headers = Map.unmodifiable({
         for (final entry in headers.entries)
           entry.key.toLowerCase(): entry.value,
       });

  final int statusCode;
  final Stream<List<int>> body;
  final Map<String, String> headers;
  final int contentLength;
}

/// Demand-driven access to Kitsu's public manga API. Construction is inert;
/// callers invoke [search] only after an explicit search action. No credentials,
/// background refresh, automatic retries, persistent cache or metadata sync.
///
/// API: https://hummingbird-me.github.io/api-docs/
/// Source: https://github.com/hummingbird-me/kitsu-server
/// Kitsu's public API and source-code licence do not establish a licence to all
/// artwork. Its repository terms refer to separate API terms upon request:
/// https://github.com/hummingbird-me/kitsu-web/blob/the-future/markdown/terms.md
/// Retain source attribution; do not bundle or bulk mirror returned images.
final class SeriesArtworkCatalog {
  SeriesArtworkCatalog({
    SeriesArtworkTransport? transport,
    this.timeout = const Duration(seconds: 15),
    DateTime Function()? now,
  }) : _transport = transport ?? _HttpArtworkTransport(timeout),
       _now = now ?? DateTime.now {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
  }

  static const maxCandidates = 12;
  static const maxSearchBytes = 512 * 1024;
  static const maxThumbnailBytes = 2 * 1024 * 1024;
  static const maxImageBytes = 8 * 1024 * 1024;
  static const maxQueryLength = 200;
  static const _maxRedirects = 3;
  static const _maxConcurrentRequests = 3;

  final Duration timeout;
  final SeriesArtworkTransport _transport;
  final DateTime Function() _now;
  final Set<_ArtworkOperation> _active = {};
  final Map<String, DateTime> _notBefore = {};
  int _generation = 0;
  bool _disposed = false;

  /// A new explicit search supersedes previous searches and thumbnail work.
  /// Merely editing a query must not call this method.
  Future<List<SeriesArtworkCandidate>> search(String query) async {
    _checkOpen();
    cancel();
    final generation = _generation;
    final normalized = query.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return const [];
    if (normalized.length > maxQueryLength ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(normalized)) {
      throw const SeriesArtworkException(
        kind: SeriesArtworkErrorKind.invalidQuery,
        message: '请输入不超过 200 个字符的作品名称',
      );
    }
    final uri = Uri.https('kitsu.app', '/api/edge/manga', {
      'filter[text]': normalized,
      'page[limit]': '$maxCandidates',
      'fields[manga]': 'slug,canonicalTitle,titles,subtype,coverImage',
    });
    final bytes = await _read(
      uri,
      maxBytes: maxSearchBytes,
      accept: 'application/vnd.api+json',
      allowed: _isApiUri,
      isImage: false,
    );
    if (_disposed || generation != _generation) throw _cancelled;
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
        throw const FormatException();
      }
      final candidates = <SeriesArtworkCandidate>[];
      final ids = <String>{};
      for (final item in (decoded['data'] as List).take(maxCandidates)) {
        final candidate = _parseCandidate(item);
        if (candidate != null && ids.add(candidate.id)) {
          candidates.add(candidate);
        }
      }
      return List.unmodifiable(candidates);
    } on FormatException {
      throw _invalid('Kitsu 返回的作品资料无法读取');
    }
  }

  /// Only the two bounded derivatives returned for this manga are accepted.
  /// The caller freezes the first frame and validates pixels before displaying
  /// or importing it; GIF/WebP artwork must not animate in the background.
  Future<Uint8List> download(
    SeriesArtworkCandidate candidate, {
    bool thumbnail = false,
  }) async {
    _checkOpen();
    final uri = thumbnail ? candidate.thumbnailUri : candidate.imageUri;
    return _read(
      uri,
      maxBytes: thumbnail ? maxThumbnailBytes : maxImageBytes,
      accept: 'image/jpeg, image/png, image/webp, image/gif',
      allowed: (value) => _isImageUri(value, candidate.id, thumbnail),
      isImage: true,
    );
  }

  void cancel() {
    _generation++;
    for (final operation in _active.toList()) {
      operation.stop(_cancelled);
    }
    _active.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancel();
    _transport.dispose();
  }

  void _checkOpen() {
    if (_disposed) throw _cancelled;
  }

  Future<Uint8List> _read(
    Uri uri, {
    required int maxBytes,
    required String accept,
    required bool Function(Uri) allowed,
    required bool isImage,
  }) async {
    _checkOpen();
    if (!allowed(uri)) throw _unsafeUrl;
    final remaining = _notBefore[uri.host]?.difference(_now());
    if (remaining != null && remaining > Duration.zero) {
      throw SeriesArtworkException(
        kind: SeriesArtworkErrorKind.rateLimited,
        message: 'Kitsu 暂时限制请求，请稍后重试',
        statusCode: 429,
        retryAfter: remaining,
      );
    }
    if (_active.length >= _maxConcurrentRequests) {
      throw const SeriesArtworkException(
        kind: SeriesArtworkErrorKind.unavailable,
        message: '正在读取背景图片，请稍后重试',
      );
    }
    final operation = _ArtworkOperation();
    _active.add(operation);
    // One deadline covers connection, every redirect, headers and body, even
    // when a server keeps trickling bytes within individual socket timeouts.
    final deadline = Timer(timeout, () => operation.stop(_timedOut));
    try {
      var current = uri;
      for (var redirects = 0; ; redirects++) {
        operation.check();
        if (!allowed(current)) throw _unsafeUrl;
        final request = operation.request = _transport.get(
          current,
          headers: {
            HttpHeaders.acceptHeader: accept,
            HttpHeaders.userAgentHeader: 'ComicNotes/Artwork',
          },
        );
        final response = await operation.wait(request.response);
        operation.response = response;
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers[HttpHeaders.locationHeader];
          operation.discardResponse();
          request.abort();
          operation.request = null;
          if (location == null || redirects >= _maxRedirects) {
            throw _invalid('背景来源的跳转无效或次数过多');
          }
          try {
            current = current.resolve(location);
          } on FormatException {
            throw _unsafeUrl;
          }
          continue;
        }
        _requireStatus(response, current.host);
        final type = response.headers[HttpHeaders.contentTypeHeader]
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final accepted = isImage
            ? const {'image/jpeg', 'image/png', 'image/webp', 'image/gif'}
            : const {'application/vnd.api+json', 'application/json'};
        if (!accepted.contains(type)) {
          throw _invalid(isImage ? '来源返回的不是受支持的图片' : 'Kitsu 返回的不是作品资料');
        }
        if (response.contentLength > maxBytes) throw _tooLarge;
        final bytes = BytesBuilder(copy: false);
        final iterator = operation.iterator = StreamIterator(response.body);
        while (await operation.wait(iterator.moveNext())) {
          final chunk = iterator.current;
          if (chunk.length > maxBytes - bytes.length) throw _tooLarge;
          bytes.add(chunk);
        }
        operation.check();
        if (bytes.isEmpty) throw _invalid('背景来源返回了空内容');
        return bytes.takeBytes();
      }
    } catch (error) {
      operation.abort();
      throw operation.error ?? _mapError(error);
    } finally {
      deadline.cancel();
      operation.finish();
      _active.remove(operation);
    }
  }

  void _requireStatus(SeriesArtworkResponse response, String host) {
    final status = response.statusCode;
    if (status == HttpStatus.ok) return;
    if (status == HttpStatus.tooManyRequests) {
      final now = _now();
      final delay = _retryAfter(
        response.headers[HttpHeaders.retryAfterHeader],
        now,
      );
      _notBefore[host] = now.add(delay);
      throw SeriesArtworkException(
        kind: SeriesArtworkErrorKind.rateLimited,
        message: 'Kitsu 暂时限制请求，请稍后重试',
        statusCode: status,
        retryAfter: delay,
      );
    }
    throw SeriesArtworkException(
      kind: SeriesArtworkErrorKind.unavailable,
      message: status == 404 || status == 410
          ? '来源中的背景图片已不可用，请重新搜索'
          : 'Kitsu 暂时无法提供背景，请稍后重试',
      statusCode: status,
    );
  }
}

SeriesArtworkCandidate? _parseCandidate(Object? value) {
  if (value is! Map<String, dynamic> || value['type'] != 'manga') return null;
  final id = value['id'];
  final attributes = value['attributes'];
  if (id is! String ||
      !_idPattern.hasMatch(id) ||
      attributes is! Map<String, dynamic>) {
    return null;
  }
  final cover = attributes['coverImage'];
  if (cover is! Map<String, dynamic>) return null;
  final tiny = _imageUri(cover['tiny'], id, true);
  final small = _imageUri(cover['small'], id, false);
  if (tiny == null || small == null) return null;
  final titles = attributes['titles'];
  final alternatives = titles is Map<String, dynamic>
      ? [
          titles['ja_jp'],
          titles['en'],
          titles['en_jp'],
          titles['en_us'],
        ].map(_title).whereType<String>().toList()
      : <String>[];
  final title =
      _title(attributes['canonicalTitle']) ?? alternatives.firstOrNull;
  if (title == null) return null;
  final secondary = alternatives.where((value) => value != title).firstOrNull;
  final slug = attributes['slug'];
  final page = Uri(
    scheme: 'https',
    host: 'kitsu.app',
    pathSegments: [
      'manga',
      if (slug is String && _slugPattern.hasMatch(slug)) slug else id,
    ],
  );
  int? width;
  int? height;
  final meta = cover['meta'];
  final dimensions = meta is Map<String, dynamic> ? meta['dimensions'] : null;
  final size = dimensions is Map<String, dynamic> ? dimensions['small'] : null;
  if (size is Map<String, dynamic>) {
    final w = size['width'];
    final h = size['height'];
    if (w is int && h is int && w > 0 && h > 0) {
      if (w <= h || w > 32768 || h > 32768 || w * h > 64 * 1024 * 1024) {
        return null;
      }
      width = w;
      height = h;
    }
  }
  return SeriesArtworkCandidate(
    id: id,
    title: title,
    secondaryTitle: secondary,
    pageUri: page,
    thumbnailUri: tiny,
    imageUri: small,
    width: width,
    height: height,
  );
}

String? _title(Object? value) {
  if (value is! String) return null;
  final title = value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
  if (title.isEmpty || title.length > 256) return null;
  return title;
}

final _idPattern = RegExp(r'^[0-9]{1,20}$');
final _slugPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,199}$');
final _imageNamePattern = RegExp(
  r'^(tiny|small)(?:[-_][a-zA-Z0-9_-]+)?\.(?:jpe?g|png|webp|gif)$',
);

bool _safeOrigin(Uri uri, String host) =>
    uri.scheme == 'https' &&
    uri.host == host &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    !uri.authority.contains('@') &&
    !uri.hasFragment &&
    uri.toString().length <= 4096;

bool _isApiUri(Uri uri) =>
    _safeOrigin(uri, 'kitsu.app') && uri.path == '/api/edge/manga';

bool _isImageUri(Uri uri, String id, bool thumbnail) {
  if (!_safeOrigin(uri, 'media.kitsu.app') ||
      !_idPattern.hasMatch(id) ||
      uri.hasQuery ||
      uri.toString().length > 1024) {
    return false;
  }
  final parts = uri.pathSegments;
  return parts.length == 4 &&
      parts[0] == 'manga' &&
      parts[1] == id &&
      parts[2] == 'cover_image' &&
      _imageNamePattern.hasMatch(parts[3]) &&
      parts[3].startsWith(thumbnail ? 'tiny' : 'small');
}

Uri? _imageUri(Object? value, String id, bool thumbnail) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri != null && _isImageUri(uri, id, thumbnail) ? uri : null;
}

Duration _retryAfter(String? value, DateTime now) {
  if (value != null && value.length <= 128) {
    final seconds = int.tryParse(value.trim());
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds.clamp(0, 300));
    }
    try {
      final delay = HttpDate.parse(value).difference(now.toUtc());
      return Duration(milliseconds: delay.inMilliseconds.clamp(0, 300000));
    } on HttpException {
      // Optional, untrusted header; use a short local cooldown instead.
    }
  }
  return const Duration(seconds: 30);
}

Object _mapError(Object error) {
  if (error is SeriesArtworkException) return error;
  if (error is TimeoutException) return _timedOut;
  if (error is SocketException || error is HandshakeException) {
    return const SeriesArtworkException(
      kind: SeriesArtworkErrorKind.offline,
      message: '无法连接 Kitsu，请检查网络后重试',
    );
  }
  return _invalid('背景来源的响应无法读取');
}

const _cancelled = SeriesArtworkException(
  kind: SeriesArtworkErrorKind.cancelled,
  message: '背景请求已取消',
);
const _timedOut = SeriesArtworkException(
  kind: SeriesArtworkErrorKind.timeout,
  message: '背景请求超时，请稍后重试',
);
const _unsafeUrl = SeriesArtworkException(
  kind: SeriesArtworkErrorKind.unsafeUrl,
  message: '背景来源地址或跳转不受支持',
);
const _tooLarge = SeriesArtworkException(
  kind: SeriesArtworkErrorKind.tooLarge,
  message: '来源返回的内容过大，请选择其他背景',
);
SeriesArtworkException _invalid(String message) => SeriesArtworkException(
  kind: SeriesArtworkErrorKind.invalidResponse,
  message: message,
);

void _discard(Stream<List<int>> body) {
  unawaited(
    body.listen(null, onError: (Object _) {}).cancel().catchError((_) {}),
  );
}

final class _ArtworkOperation {
  SeriesArtworkRequest? request;
  SeriesArtworkResponse? response;
  StreamIterator<List<int>>? iterator;
  Object? error;
  void Function(Object)? _onStop;
  bool _ended = false;

  void check() {
    if (error case final failure?) throw failure;
  }

  Future<T> wait<T>(Future<T> future) async {
    check();
    final stopped = Completer<T>();
    _onStop = stopped.completeError;
    try {
      final value = await Future.any([future, stopped.future]);
      check();
      return value;
    } finally {
      _onStop = null;
    }
  }

  void stop(Object failure) {
    if (_ended) return;
    error = failure;
    _onStop?.call(failure);
    abort();
  }

  void discardResponse() {
    final body = response;
    response = null;
    if (body != null) _discard(body.body);
  }

  void abort() {
    if (_ended) return;
    _ended = true;
    try {
      request?.abort();
    } catch (_) {
      // Keep the cancellation or source failure if transport cleanup fails.
    }
    if (iterator == null) discardResponse();
    _cancelIterator();
  }

  void finish() {
    _ended = true;
    response = null;
    request = null;
    _cancelIterator();
  }

  void _cancelIterator() {
    final current = iterator;
    iterator = null;
    if (current != null) unawaited(current.cancel().catchError((_) {}));
  }
}

final class _HttpArtworkTransport implements SeriesArtworkTransport {
  _HttpArtworkTransport(this.timeout);

  final Duration timeout;
  HttpClient? _client;

  @override
  SeriesArtworkRequest get(Uri uri, {required Map<String, String> headers}) {
    final client = _client ??= (HttpClient()
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 3);
    return _HttpArtworkRequest(client, uri, headers);
  }

  @override
  void dispose() => _client?.close(force: true);
}

final class _HttpArtworkRequest implements SeriesArtworkRequest {
  _HttpArtworkRequest(HttpClient client, Uri uri, Map<String, String> headers) {
    response = _open(client, uri, headers);
  }

  @override
  late final Future<SeriesArtworkResponse> response;
  HttpClientRequest? _request;
  bool _aborted = false;

  Future<SeriesArtworkResponse> _open(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    final request = _request = await client.getUrl(uri);
    if (_aborted) {
      request.abort();
      throw _cancelled;
    }
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close();
    if (_aborted) {
      _discard(response);
      throw _cancelled;
    }
    final responseHeaders = <String, String>{};
    response.headers.forEach(
      (name, values) => responseHeaders[name] = values.join(', '),
    );
    return SeriesArtworkResponse(
      statusCode: response.statusCode,
      headers: responseHeaders,
      body: response,
      contentLength: response.contentLength,
    );
  }

  @override
  void abort() {
    _aborted = true;
    _request?.abort();
  }
}
