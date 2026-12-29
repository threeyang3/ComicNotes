import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:html/parser.dart' as html;

import 'moegirl_publication_link.dart';
import 'publication_search_candidate.dart';
import 'wikipedia_publication_client.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

WikipediaPublicationException get _badLink =>
    WikipediaPublicationException(tr('请输入萌娘百科的官方条目链接。'));
WikipediaPublicationException get _badArticle =>
    WikipediaPublicationException(tr('萌娘百科未返回可识别的条目正文。'));
WikipediaPublicationException get _badIdentity =>
    WikipediaPublicationException(tr('无法核对萌娘百科条目身份。'));
WikipediaPublicationException get _badSearch =>
    WikipediaPublicationException(tr('萌娘百科未返回可识别的搜索结果。'));
WikipediaPublicationException get _rateLimited =>
    WikipediaPublicationException(tr('萌娘百科请求受限，请稍后重试。'));
const _desktopHost = 'zh.moegirl.org.cn';
const _mobileHost = 'mzh.moegirl.org.cn';
const _redirects = {301, 302, 303, 307, 308};
final _resourceLoaderConfig = RegExp(
  r'\bRLCONF\s*=\s*(\{.*?\})\s*;\s*(?:RLSTATE\s*=|$)',
  dotAll: true,
);

/// Searches official article titles and verifies the identity of retrieved articles.
class MoegirlPublicationClient {
  MoegirlPublicationClient({
    HttpClient Function()? createHttpClient,
    DateTime Function()? now,
  }) : _createHttpClient = createHttpClient ?? HttpClient.new,
       _now = now ?? DateTime.now;

  final HttpClient Function() _createHttpClient;
  final DateTime Function() _now;
  final _pending = <(Uri, int?, CancellationToken?), Future<WikipediaPage>>{};
  final _pendingSearches =
      <
        (String, CancellationToken?),
        Future<List<PublicationSearchCandidate>>
      >{};
  Future<void> _queue = Future.value();
  DateTime? _retryAfter;

  Future<WikipediaPage> fetch({
    String? link,
    WikipediaPageIdentity? previous,
    CancellationToken? cancellation,
  }) async {
    if ((link == null) == (previous == null)) {
      throw ArgumentError('Provide a Moegirl link or a saved article.');
    }
    if (previous != null && previous.source != PublicationSource.moegirl) {
      throw _badLink;
    }
    cancellation?.throwIfCancelled();
    final article = parseMoegirlPublicationLink(
      link ?? previous!.uri.toString(),
    );
    if (article == null) throw _badLink;
    final uri = article.removeFragment();
    final alternate = uri.replace(
      host: uri.host == _mobileHost ? _desktopHost : _mobileHost,
    );
    final key = (uri, previous?.pageId, cancellation);
    final pending = _enqueue(
      key,
      _pending,
      () => _request(
        (client) => _read(client, uri, previous, cancellation),
        retry: (client) => _read(client, alternate, previous, cancellation),
        cancellation: cancellation,
        invalidResponse: _badArticle,
      ),
    );
    return cancellation == null ? pending : cancellation.wait(pending);
  }

  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final title = query.trim();
    if (title.isEmpty) return const [];
    final pending = _enqueue(
      (title, cancellation),
      _pendingSearches,
      () => _request(
        (client) => _search(client, title),
        cancellation: cancellation,
        invalidResponse: _badSearch,
      ),
    );
    return cancellation == null ? pending : cancellation.wait(pending);
  }

  Future<T> _enqueue<K, T>(
    K key,
    Map<K, Future<T>> pending,
    Future<T> Function() operation,
  ) => pending.putIfAbsent(key, () {
    final request = _queue.then((_) => operation()).whenComplete(() {
      pending.remove(key);
    });
    _queue = request.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return request;
  });

  Future<T> _request<T>(
    Future<T> Function(HttpClient client) operation, {
    required CancellationToken? cancellation,
    required WikipediaPublicationException invalidResponse,
    Future<T> Function(HttpClient client)? retry,
  }) async {
    cancellation?.throwIfCancelled();
    if (_retryAfter case final retryAfter? when _now().isBefore(retryAfter)) {
      throw _rateLimited;
    }
    try {
      try {
        return await _attempt(operation, cancellation);
      } on Exception catch (error) {
        // The two official hosts serve the same wiki. A transport failure
        // can leave one reachable while the other's article body stalls.
        if (retry == null ||
            !(error is TimeoutException ||
                error is SocketException ||
                error is HttpException)) {
          rethrow;
        }
        return await _attempt(retry, cancellation);
      }
    } on TimeoutException {
      throw WikipediaPublicationException(tr('萌娘百科请求超时，请检查网络后重试。'));
    } on SocketException {
      throw WikipediaPublicationException(tr('无法连接萌娘百科，请检查网络后重试。'));
    } on HandshakeException {
      throw WikipediaPublicationException(tr('无法建立到萌娘百科的安全连接。'));
    } on HttpException {
      throw WikipediaPublicationException(tr('萌娘百科网络请求失败，请稍后重试。'));
    } on FormatException {
      throw invalidResponse;
    }
  }

  Future<T> _attempt<T>(
    Future<T> Function(HttpClient client) operation,
    CancellationToken? cancellation,
  ) async {
    cancellation?.throwIfCancelled();
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = operation(client).timeout(const Duration(seconds: 20));
      return await (cancellation?.wait(request) ?? request);
    } finally {
      client.close(force: true);
    }
  }

  Future<List<PublicationSearchCandidate>> _search(
    HttpClient client,
    String query,
  ) async {
    // The mobile API supports OpenSearch for anonymous title lookup.
    final uri = Uri.https(_mobileHost, '/api.php', {
      'action': 'opensearch',
      'search': query,
      'namespace': '0',
      'limit': '8',
      'format': 'json',
    });
    final response = await _get(client, uri, accept: 'application/json');
    final decoded = jsonDecode(response.body!);
    if (decoded case {'error': {'code': 'ratelimited' || 'maxlag'}}) {
      _limit(response.retryAfter);
    }
    if (decoded case [
      String(),
      final List<Object?> titles,
      final List<Object?> descriptions,
      final List<Object?> links,
    ] when titles.length == links.length) {
      final results = <PublicationSearchCandidate>[];
      final seen = <Uri>{};
      for (var index = 0; index < titles.length; index++) {
        final title = titles[index];
        final link = links[index];
        if (title is! String || title.trim().isEmpty || link is! String) {
          continue;
        }
        final article = parseMoegirlPublicationLink(link)?.removeFragment();
        if (article == null || !seen.add(article)) continue;
        final description = index < descriptions.length
            ? descriptions[index]
            : null;
        results.add(
          PublicationSearchCandidate(
            source: PublicationSource.moegirl,
            title: title.trim(),
            uri: article,
            description: description is String && description.trim().isNotEmpty
                ? description.trim()
                : null,
          ),
        );
      }
      return results;
    }
    throw _badSearch;
  }

  Future<WikipediaPage> _read(
    HttpClient client,
    Uri requested,
    WikipediaPageIdentity? previous,
    CancellationToken? cancellation,
  ) async {
    var uri = requested;
    var redirected = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      cancellation?.throwIfCancelled();
      final response = await _get(
        client,
        uri,
        accept: 'text/html',
        allowRedirect: true,
      );
      if (response.location case final location?) {
        final next = uri.resolve(location).removeFragment();
        if (next.host != requested.host ||
            next == uri ||
            parseMoegirlPublicationLink(next.toString()) == null) {
          throw _badIdentity;
        }
        uri = next;
        redirected = true;
        continue;
      }
      cancellation?.throwIfCancelled();
      final page = _readArticle(response.body!, uri.host);
      if (previous == null ||
          redirected ||
          page.identity.pageId != previous.pageId ||
          page.identity.uri != requested) {
        await _verifyIdentity(client, requested, page, cancellation);
      }
      return page;
    }
    throw _badIdentity;
  }

  Future<void> _verifyIdentity(
    HttpClient client,
    Uri requested,
    WikipediaPage page,
    CancellationToken? cancellation,
  ) async {
    cancellation?.throwIfCancelled();
    final uri = Uri.https(requested.host, '/api.php', {
      'action': 'query',
      'prop': 'info',
      'titles': requested.pathSegments.single.replaceAll('_', ' '),
      'redirects': '1',
      'format': 'json',
      'formatversion': '2',
    });
    final response = await _get(client, uri, accept: 'application/json');
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body!);
    } on FormatException {
      throw _badIdentity;
    }
    if (decoded case {'error': {'code': 'ratelimited' || 'maxlag'}}) {
      _limit(response.retryAfter);
    }
    if (decoded is Map && decoded.containsKey('error')) throw _badIdentity;
    if (decoded case {
      'query': {
        'pages': [
          {'pageid': final int id, 'ns': 0, 'lastrevid': final int latest},
        ],
      },
    } when id == page.identity.pageId && latest > 0) {
      if (latest > page.revision) {
        throw WikipediaPublicationException(tr('萌娘百科正文来自旧修订，请稍后再试。'));
      }
      return;
    }
    throw _badIdentity;
  }

  Future<({String? body, String? location, String? retryAfter})> _get(
    HttpClient client,
    Uri uri, {
    required String accept,
    bool allowRedirect = false,
  }) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, accept);
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Manjian/1.0.0 (https://github.com/threeyang3) MoegirlPublication/1.0',
    );
    final response = await request.close();
    final retryAfter =
        response.headers[HttpHeaders.retryAfterHeader]?.singleOrNull;
    if (response.statusCode == 429 ||
        (response.statusCode == 503 && retryAfter != null)) {
      _limit(retryAfter);
    }
    if (allowRedirect && _redirects.contains(response.statusCode)) {
      final location =
          response.headers[HttpHeaders.locationHeader]?.singleOrNull;
      await response.listen(null).cancel();
      if (location == null || location.isEmpty) throw _badIdentity;
      return (body: null, location: location, retryAfter: retryAfter);
    }
    if (response.statusCode != 200) {
      throw WikipediaPublicationException(
        trf('萌娘百科暂不可用（HTTP {statusCode}）。', {
          'statusCode': response.statusCode,
        }),
      );
    }

    const maxBytes = 2 * 1024 * 1024;
    final tooLarge = WikipediaPublicationException(tr('萌娘百科正文超过大小限制。'));
    if (response.contentLength > maxBytes) throw tooLarge;
    final bytes = BytesBuilder(copy: false);
    final chunks = allowRedirect
        ? response.timeout(const Duration(seconds: 8))
        : response;
    await for (final chunk in chunks) {
      if (chunk.length > maxBytes - bytes.length) throw tooLarge;
      bytes.add(chunk);
    }
    return (
      body: utf8.decode(bytes.takeBytes()),
      location: null,
      retryAfter: retryAfter,
    );
  }

  Never _limit(String? value) {
    final now = _now();
    final seconds = value == null ? null : int.tryParse(value);
    var retryAfter = now.add(const Duration(minutes: 1));
    if (seconds != null && seconds >= 0) {
      retryAfter = now.add(Duration(seconds: seconds));
    } else if (value != null) {
      try {
        retryAfter = HttpDate.parse(value);
      } on HttpException {
        // Keep the default cooldown for a malformed Retry-After.
      }
    }
    _retryAfter = retryAfter;
    throw _rateLimited;
  }
}

WikipediaPage _readArticle(String body, String host) {
  final document = html.parse(body);
  final article = document.querySelector('#mw-content-text .mw-parser-output');
  if (article == null || article.text.trim().isEmpty) throw _badArticle;
  for (final script in document.head?.querySelectorAll('script') ?? const []) {
    final config = _resourceLoaderConfig.firstMatch(script.text)?.group(1);
    if (config == null) continue;
    // Read the inline JSON configuration as data; never evaluate the script.
    if (jsonDecode(config) case {
      'wgNamespaceNumber': 0,
      'wgIsArticle': true,
      'wgPageName': final String name,
      'wgArticleId': final int pageId,
      'wgRevisionId': final int revision,
    } when pageId > 0 && revision > 0) {
      final uri = Uri.https(host, '/$name');
      if (parseMoegirlPublicationLink(uri.toString()) == null) {
        throw _badIdentity;
      }
      return WikipediaPage(
        identity: WikipediaPageIdentity(
          pageId: pageId,
          title: name.replaceAll('_', ' '),
          uri: uri,
          source: PublicationSource.moegirl,
        ),
        revision: revision,
        html: article.innerHtml,
      );
    }
    throw _badIdentity;
  }
  throw _badIdentity;
}
