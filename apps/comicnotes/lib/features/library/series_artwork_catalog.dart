import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'series_artwork_title_variants.dart';

enum SeriesArtworkProvider {
  kitsu('Kitsu'),
  anilist('AniList');

  const SeriesArtworkProvider(this.label);

  final String label;
}

/// A user-selected reference image, never a replacement for library metadata.
final class SeriesArtworkCandidate {
  const SeriesArtworkCandidate({
    required this.id,
    required this.title,
    this.secondaryTitle,
    required this.pageUri,
    required this.thumbnailUri,
    required this.imageUri,
    this.source = SeriesArtworkProvider.kitsu,
    this.width,
    this.height,
  });

  final String id;
  final String title;
  final String? secondaryTitle;
  final Uri pageUri;
  final Uri thumbnailUri;
  final Uri imageUri;
  final SeriesArtworkProvider source;
  final int? width;
  final int? height;
  String get provider => source.label;
}

typedef SeriesArtworkSearchResult = ({
  List<SeriesArtworkCandidate> candidates,
  bool foundManga,
  Map<SeriesArtworkProvider, SeriesArtworkException> failedSources,
});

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
  SeriesArtworkRequest post(
    Uri uri, {
    required Map<String, String> headers,
    required Uint8List body,
  });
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

/// Demand-driven access to public manga artwork. Construction is inert.
/// Callers invoke [search] only after an explicit search action.
///
/// APIs: https://hummingbird-me.github.io/api-docs/ and
/// https://docs.anilist.co/
/// Kitsu and AniList have separate terms for API use. Retain source
/// attribution and consult the terms before redistributing images.
/// https://github.com/hummingbird-me/kitsu-web/blob/the-future/markdown/terms.md
/// https://anilist.co/terms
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
  static const _maxSearchTitles = 5;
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
  Future<List<SeriesArtworkCandidate>> search(
    String query, {
    SeriesArtworkProvider provider = SeriesArtworkProvider.kitsu,
  }) async {
    _checkOpen();
    cancel();
    final generation = _generation;
    final normalized = _normalizeQuery(query);
    if (normalized.isEmpty) return const [];
    _validateQuery(normalized);
    return (await _lookup(normalized, provider, generation)).candidates;
  }

  /// Tries the entered title before other spellings. Each attempt uses the
  /// available sources in order, stopping as soon as there are selectable images.
  Future<SeriesArtworkSearchResult> searchWithFallback(
    String query, {
    SeriesArtworkProvider? provider,
    List<String> aliases = const [],
  }) async {
    _checkOpen();
    cancel();
    final generation = _generation;
    final normalized = _normalizeQuery(query);
    _validateQuery(normalized);
    final providers = provider == null
        ? SeriesArtworkProvider.values
        : [provider];
    final failedSources = <SeriesArtworkProvider, SeriesArtworkException>{};
    var foundManga = false;
    var candidates = const <SeriesArtworkCandidate>[];

    if (normalized.isNotEmpty) {
      await for (final title in _searchTitles(normalized, aliases)) {
        for (final source in providers) {
          _checkGeneration(generation);
          if (failedSources.containsKey(source)) continue;
          try {
            final lookup = await _lookup(title, source, generation);
            foundManga = foundManga || lookup.foundManga;
            candidates = lookup.candidates;
            if (candidates.isNotEmpty) break;
          } on SeriesArtworkException catch (error) {
            _checkGeneration(generation);
            failedSources[source] = error;
          }
        }
        if (candidates.isNotEmpty || failedSources.length == providers.length) {
          break;
        }
      }
    }
    return (
      candidates: candidates,
      foundManga: foundManga,
      failedSources:
          Map<SeriesArtworkProvider, SeriesArtworkException>.unmodifiable(
            failedSources,
          ),
    );
  }

  static String _normalizeQuery(String query) =>
      query.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _validQuery(String title) =>
      title.length <= maxQueryLength &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(title);

  static void _validateQuery(String title) {
    if (!_validQuery(title)) {
      throw SeriesArtworkException(
        kind: SeriesArtworkErrorKind.invalidQuery,
        message: tr('请输入不超过 200 个字符的作品名称'),
      );
    }
  }

  static Stream<String> _searchTitles(
    String title,
    List<String> aliases,
  ) async* {
    yield title;
    final localNames = aliases
        .map(_normalizeQuery)
        .where(
          (alias) => alias.isNotEmpty && alias != title && _validQuery(alias),
        );
    final preferredName = localNames.firstOrNull;
    final seen = {title, ?preferredName};
    if (preferredName != null) yield preferredName;

    final remaining = <String>[
      ...await seriesArtworkTitleVariants(title),
      ...localNames.take(_maxSearchTitles),
    ];
    for (final alternate in remaining) {
      if (_validQuery(alternate) && seen.add(alternate)) yield alternate;
      if (seen.length == _maxSearchTitles) break;
    }
  }

  void _checkGeneration(int generation) {
    if (_disposed || generation != _generation) throw _cancelled;
  }

  Future<({List<SeriesArtworkCandidate> candidates, bool foundManga})> _lookup(
    String title,
    SeriesArtworkProvider provider,
    int generation,
  ) async {
    final bytes = switch (provider) {
      SeriesArtworkProvider.kitsu => await _read(
        Uri.https('kitsu.app', '/api/edge/manga', {
          'filter[text]': title,
          'page[limit]': '$maxCandidates',
          'fields[manga]': 'slug,canonicalTitle,titles,subtype,coverImage',
        }),
        maxBytes: maxSearchBytes,
        accept: 'application/vnd.api+json',
        allowed: _isKitsuApiUri,
        provider: provider,
        isImage: false,
      ),
      SeriesArtworkProvider.anilist => await _read(
        Uri.https('graphql.anilist.co', '/'),
        maxBytes: maxSearchBytes,
        accept: 'application/json, application/graphql-response+json',
        allowed: _isAniListApiUri,
        provider: provider,
        isImage: false,
        postBody: utf8.encode(
          jsonEncode({
            'query': _aniListQuery,
            'variables': {'search': title, 'limit': maxCandidates},
          }),
        ),
      ),
    };
    _checkGeneration(generation);
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      final items = _searchItems(decoded, provider);
      final parseCandidate = switch (provider) {
        SeriesArtworkProvider.kitsu => _parseKitsuCandidate,
        SeriesArtworkProvider.anilist => _parseAniListCandidate,
      };
      final candidates = <SeriesArtworkCandidate>[];
      final ids = <String>{};
      for (final item in items.take(maxCandidates)) {
        final candidate = parseCandidate(item);
        if (candidate != null && ids.add(candidate.id)) {
          candidates.add(candidate);
        }
      }
      return (
        candidates: List<SeriesArtworkCandidate>.unmodifiable(candidates),
        foundManga: items.any((item) => item is Map<String, dynamic>),
      );
    } on FormatException {
      throw _invalid(
        trf('{provider} 返回的作品资料无法读取', {'provider': provider.label}),
      );
    }
  }

  /// Only artwork URLs for the same source and manga are accepted.
  /// The caller freezes the first frame and validates pixels before displaying
  /// or importing it; GIF/WebP artwork must not animate in the background.
  Future<Uint8List> download(
    SeriesArtworkCandidate candidate, {
    bool thumbnail = false,
  }) async {
    _checkOpen();
    final uri = thumbnail ? candidate.thumbnailUri : candidate.imageUri;
    final allowed = switch (candidate.source) {
      SeriesArtworkProvider.kitsu => (Uri value) => _isKitsuImageUri(
        value,
        candidate.id,
        thumbnail,
      ),
      SeriesArtworkProvider.anilist => (Uri value) => _isAniListImageUri(
        value,
        candidate.id,
      ),
    };
    return _read(
      uri,
      maxBytes: thumbnail ? maxThumbnailBytes : maxImageBytes,
      accept: 'image/jpeg, image/png, image/webp, image/gif',
      allowed: allowed,
      provider: candidate.source,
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
    required SeriesArtworkProvider provider,
    required bool isImage,
    Uint8List? postBody,
  }) async {
    _checkOpen();
    if (!allowed(uri)) throw _unsafeUrl;
    final remaining = _notBefore[uri.host]?.difference(_now());
    if (remaining != null && remaining > Duration.zero) {
      throw SeriesArtworkException(
        kind: SeriesArtworkErrorKind.rateLimited,
        message: trf('{provider} 暂时限制请求，请稍后重试', {'provider': provider.label}),
        statusCode: 429,
        retryAfter: remaining,
      );
    }
    if (_active.length >= _maxConcurrentRequests) {
      throw SeriesArtworkException(
        kind: SeriesArtworkErrorKind.unavailable,
        message: tr('正在读取背景图片，请稍后重试'),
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
        final headers = {
          HttpHeaders.acceptHeader: accept,
          HttpHeaders.userAgentHeader: 'ComicNotes/Artwork',
          if (postBody != null)
            HttpHeaders.contentTypeHeader: 'application/json',
        };
        final request = operation.request = postBody == null
            ? _transport.get(current, headers: headers)
            : _transport.post(current, headers: headers, body: postBody);
        final response = await operation.wait(request.response);
        operation.response = response;
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers[HttpHeaders.locationHeader];
          operation.discardResponse();
          request.abort();
          operation.request = null;
          if (postBody != null) throw _unsafeUrl;
          if (location == null || redirects >= _maxRedirects) {
            throw _invalid(tr('背景来源的跳转无效或次数过多'));
          }
          try {
            current = current.resolve(location);
          } on FormatException {
            throw _unsafeUrl;
          }
          continue;
        }
        _requireStatus(response, current.host, provider);
        final type = response.headers[HttpHeaders.contentTypeHeader]
            ?.split(';')
            .first
            .trim()
            .toLowerCase();
        final accepted = isImage
            ? const {'image/jpeg', 'image/png', 'image/webp', 'image/gif'}
            : postBody == null
            ? const {'application/vnd.api+json', 'application/json'}
            : const {'application/json', 'application/graphql-response+json'};
        if (!accepted.contains(type)) {
          throw _invalid(
            isImage
                ? tr('来源返回的不是受支持的图片')
                : trf('{provider} 返回的不是作品资料', {'provider': provider.label}),
          );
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
        if (bytes.isEmpty) throw _invalid(tr('背景来源返回了空内容'));
        return bytes.takeBytes();
      }
    } catch (error) {
      operation.abort();
      throw operation.error ?? _mapError(error, provider);
    } finally {
      deadline.cancel();
      operation.finish();
      _active.remove(operation);
    }
  }

  void _requireStatus(
    SeriesArtworkResponse response,
    String host,
    SeriesArtworkProvider provider,
  ) {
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
        message: trf('{provider} 暂时限制请求，请稍后重试', {'provider': provider.label}),
        statusCode: status,
        retryAfter: delay,
      );
    }
    throw SeriesArtworkException(
      kind: SeriesArtworkErrorKind.unavailable,
      message: status == 404 || status == 410
          ? tr('来源中的背景图片已不可用，请重新搜索')
          : trf('{provider} 暂时无法提供背景，请稍后重试', {'provider': provider.label}),
      statusCode: status,
    );
  }
}

const _aniListQuery = r'''
query SeriesArtwork($search: String!, $limit: Int!) {
  Page(page: 1, perPage: $limit) {
    media(search: $search, type: MANGA) {
      id
      title { romaji english native }
      bannerImage
    }
  }
}
''';

List<dynamic> _searchItems(Object? decoded, SeriesArtworkProvider provider) {
  if (decoded is! Map<String, dynamic>) throw const FormatException();
  final data = decoded['data'];
  if (provider == SeriesArtworkProvider.kitsu && data is List) return data;
  if (provider == SeriesArtworkProvider.anilist &&
      data is Map<String, dynamic> &&
      decoded['errors'] == null) {
    final page = data['Page'];
    if (page is Map<String, dynamic> && page['media'] is List) {
      return page['media'] as List;
    }
  }
  throw const FormatException();
}

SeriesArtworkCandidate? _parseAniListCandidate(Object? value) {
  if (value is! Map<String, dynamic>) return null;
  final id = value['id'];
  final banner = value['bannerImage'];
  final titles = value['title'];
  if (id is! int ||
      id <= 0 ||
      banner is! String ||
      titles is! Map<String, dynamic>) {
    return null;
  }
  final image = Uri.tryParse(banner);
  final key = id.toString();
  if (image == null || !_isAniListImageUri(image, key)) return null;

  final romanized = _title(titles['romaji']);
  final english = _title(titles['english']);
  final native = _title(titles['native']);
  final title = romanized ?? english ?? native;
  if (title == null) return null;
  final secondary = [
    native,
    english,
  ].whereType<String>().where((value) => value != title).firstOrNull;
  return SeriesArtworkCandidate(
    id: key,
    title: title,
    secondaryTitle: secondary,
    pageUri: Uri.https('anilist.co', '/manga/$key'),
    thumbnailUri: image,
    imageUri: image,
    source: SeriesArtworkProvider.anilist,
  );
}

SeriesArtworkCandidate? _parseKitsuCandidate(Object? value) {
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
  final tiny = _kitsuImageUri(cover['tiny'], id, true);
  final small = _kitsuImageUri(cover['small'], id, false);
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
final _aniListImageNamePattern = RegExp(
  r'^([1-9][0-9]{0,19})(?:-[a-zA-Z0-9_-]+)?\.(?:jpe?g|png|webp|gif)$',
);

bool _safeOrigin(Uri uri, String host) =>
    uri.scheme == 'https' &&
    uri.host == host &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    !uri.authority.contains('@') &&
    !uri.hasFragment &&
    uri.toString().length <= 4096;

bool _isKitsuApiUri(Uri uri) =>
    _safeOrigin(uri, 'kitsu.app') && uri.path == '/api/edge/manga';

bool _isAniListApiUri(Uri uri) =>
    _safeOrigin(uri, 'graphql.anilist.co') && uri.path == '/' && !uri.hasQuery;

bool _isAniListImageUri(Uri uri, String id) {
  if (!_safeOrigin(uri, 's4.anilist.co') ||
      uri.hasQuery ||
      uri.toString().length > 1024) {
    return false;
  }
  final parts = uri.pathSegments;
  return parts.length == 6 &&
      parts[0] == 'file' &&
      parts[1] == 'anilistcdn' &&
      parts[2] == 'media' &&
      parts[3] == 'manga' &&
      parts[4] == 'banner' &&
      _aniListImageNamePattern.firstMatch(parts[5])?.group(1) == id;
}

bool _isKitsuImageUri(Uri uri, String id, bool thumbnail) {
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

Uri? _kitsuImageUri(Object? value, String id, bool thumbnail) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  return uri != null && _isKitsuImageUri(uri, id, thumbnail) ? uri : null;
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

Object _mapError(Object error, SeriesArtworkProvider provider) {
  if (error is SeriesArtworkException) return error;
  if (error is TimeoutException) return _timedOut;
  if (error is SocketException || error is HandshakeException) {
    return SeriesArtworkException(
      kind: SeriesArtworkErrorKind.offline,
      message: trf('无法连接 {provider}，请检查网络后重试', {'provider': provider.label}),
    );
  }
  return _invalid(tr('背景来源的响应无法读取'));
}

SeriesArtworkException get _cancelled => SeriesArtworkException(
  kind: SeriesArtworkErrorKind.cancelled,
  message: tr('背景请求已取消'),
);
SeriesArtworkException get _timedOut => SeriesArtworkException(
  kind: SeriesArtworkErrorKind.timeout,
  message: tr('背景请求超时，请稍后重试'),
);
SeriesArtworkException get _unsafeUrl => SeriesArtworkException(
  kind: SeriesArtworkErrorKind.unsafeUrl,
  message: tr('背景来源地址或跳转不受支持'),
);
SeriesArtworkException get _tooLarge => SeriesArtworkException(
  kind: SeriesArtworkErrorKind.tooLarge,
  message: tr('来源返回的内容过大，请选择其他背景'),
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

  HttpClient get _httpClient => _client ??= (HttpClient()
    ..connectionTimeout = timeout
    ..idleTimeout = const Duration(seconds: 15)
    ..maxConnectionsPerHost = 3);

  @override
  SeriesArtworkRequest get(Uri uri, {required Map<String, String> headers}) =>
      _HttpArtworkRequest(_httpClient, uri, headers);

  @override
  SeriesArtworkRequest post(
    Uri uri, {
    required Map<String, String> headers,
    required Uint8List body,
  }) => _HttpArtworkRequest(_httpClient, uri, headers, body: body);

  @override
  void dispose() => _client?.close(force: true);
}

final class _HttpArtworkRequest implements SeriesArtworkRequest {
  _HttpArtworkRequest(
    HttpClient client,
    Uri uri,
    Map<String, String> headers, {
    Uint8List? body,
  }) {
    response = _open(client, uri, headers, body);
  }

  @override
  late final Future<SeriesArtworkResponse> response;
  HttpClientRequest? _request;
  bool _aborted = false;

  Future<SeriesArtworkResponse> _open(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
    Uint8List? body,
  ) async {
    final request = _request = await (body == null
        ? client.getUrl(uri)
        : client.postUrl(uri));
    if (_aborted) {
      request.abort();
      throw _cancelled;
    }
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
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
