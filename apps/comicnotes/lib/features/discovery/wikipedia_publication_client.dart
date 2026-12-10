import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:html/parser.dart' as html;

import 'publication_search_candidate.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'publication_search_candidate.dart' show PublicationSource;

const _zhWikiHost = 'zh.wikipedia.org';
const _jaWikiHost = 'ja.wikipedia.org';
WikipediaPublicationException _linkErrorFor(PublicationSource source) =>
    WikipediaPublicationException(
      source == PublicationSource.japaneseWikipedia
          ? tr('请输入日文维基百科的条目链接。')
          : tr('请输入中文维基百科的条目链接。'),
    );
WikipediaPublicationException _responseError() =>
    WikipediaPublicationException(tr('维基百科返回的条目资料无法识别。'));

class WikipediaPublicationException implements Exception {
  const WikipediaPublicationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class WikipediaPageIdentity {
  const WikipediaPageIdentity({
    required this.pageId,
    required this.title,
    Uri? uri,
    this.source = PublicationSource.wikipedia,
  }) : _uri = uri;

  final int pageId;
  final String title;
  final PublicationSource source;
  final Uri? _uri;

  Uri get uri => _uri ?? _articleUri(title, source: source);

  bool sameArticle(WikipediaPageIdentity other) =>
      source == other.source && pageId == other.pageId;
}

class WikipediaPage {
  const WikipediaPage({
    required this.identity,
    required this.revision,
    required this.html,
  });

  final WikipediaPageIdentity identity;
  final int revision;
  final String html;
}

class WikipediaPublicationClient {
  WikipediaPublicationClient({
    PublicationSource source = PublicationSource.wikipedia,
    HttpClient Function()? createHttpClient,
    DateTime Function()? now,
  }) : assert(
         source == PublicationSource.wikipedia ||
             source == PublicationSource.japaneseWikipedia,
       ),
       _source = source,
       _createHttpClient = createHttpClient ?? HttpClient.new,
       _now = now ?? DateTime.now;

  final PublicationSource _source;
  final HttpClient Function() _createHttpClient;
  final DateTime Function() _now;
  final _pending = <(Uri, CancellationToken?), Future<WikipediaPage>>{};
  final _pendingSearches =
      <(Uri, CancellationToken?), Future<List<PublicationSearchCandidate>>>{};
  Future<void> _queue = Future.value();
  DateTime? _retryAfter;
  static const _searchLimit = 8;

  String get _host => _wikiHostFor(_source);

  /// Detects whether [link] points to Chinese or Japanese Wikipedia.
  static PublicationSource? sourceForLink(String link) {
    final uri = Uri.tryParse(link.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return null;
    }
    return switch (uri.host) {
      _jaWikiHost ||
      'ja.m.wikipedia.org' => PublicationSource.japaneseWikipedia,
      _zhWikiHost || 'zh.m.wikipedia.org' => PublicationSource.wikipedia,
      _ => null,
    };
  }

  /// Converts a pasted article link into an HTTPS original, without a request.
  static Uri articleUri(
    String link, {
    PublicationSource source = PublicationSource.wikipedia,
  }) => _articleUri(_articleTitle(link, source: source), source: source);

  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async {
    if ((link == null) == (pageId == null)) {
      throw ArgumentError('Provide either a Wikipedia link or a page ID.');
    }
    if (pageId != null && pageId <= 0) throw _linkErrorFor(_source);
    cancellation?.throwIfCancelled();
    final uri = Uri.https(_host, '/w/api.php', {
      'action': 'parse',
      if (link != null)
        'page': _articleTitle(link, source: _source)
      else
        'pageid': '$pageId',
      'redirects': '1',
      'prop': 'text|revid',
      'format': 'json',
      'formatversion': '2',
    });
    return _request(uri, cancellation, _pending, _parsePage);
  }

  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final title = query.trim();
    if (title.isEmpty) return const [];
    final uri = Uri.https(_host, '/w/api.php', {
      'action': 'query',
      'list': 'search',
      'srsearch': title,
      'srnamespace': '0',
      'srprop': 'snippet',
      'srlimit': '$_searchLimit',
      'format': 'json',
      'formatversion': '2',
    });
    return _request(uri, cancellation, _pendingSearches, _parseSearch);
  }

  Future<T> _request<T>(
    Uri uri,
    CancellationToken? cancellation,
    Map<(Uri, CancellationToken?), Future<T>> requests,
    T Function(Object?) decode,
  ) {
    // Different tokens represent independently cancellable user actions.
    final key = (uri, cancellation);
    final pending = requests.putIfAbsent(key, () {
      final request = _queue
          .then((_) => _fetch(uri, cancellation, decode))
          .whenComplete(() {
            requests.remove(key);
          });
      _queue = request.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      return request;
    });
    return cancellation == null ? pending : cancellation.wait(pending);
  }

  Future<T> _fetch<T>(
    Uri uri,
    CancellationToken? cancellation,
    T Function(Object?) decode,
  ) async {
    cancellation?.throwIfCancelled();
    if (_retryAfter case final retryAfter? when _now().isBefore(retryAfter)) {
      throw WikipediaPublicationException(tr('维基百科请求受限，请稍后重试。'));
    }
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = _read(client, uri).timeout(const Duration(seconds: 20));
      final decoded = await (cancellation == null
          ? request
          : cancellation.wait(request));
      return decode(decoded);
    } on TimeoutException {
      throw WikipediaPublicationException(tr('维基百科请求超时，请检查网络后重试。'));
    } on SocketException {
      throw WikipediaPublicationException(tr('无法连接维基百科，请检查网络后重试。'));
    } on HandshakeException {
      throw WikipediaPublicationException(tr('无法建立到维基百科的安全连接。'));
    } on HttpException {
      throw WikipediaPublicationException(tr('维基百科网络请求失败，请稍后重试。'));
    } finally {
      client.close(force: true);
    }
  }

  Future<Object?> _read(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Manjian/1.0.0 (https://github.com/threeyang3) WikipediaPublication/1.0',
    );
    final response = await request.close();
    final retryAfter =
        response.headers[HttpHeaders.retryAfterHeader]?.singleOrNull;
    switch (response.statusCode) {
      case 429:
      case 503 when retryAfter != null:
        _limit(retryAfter);
      case 200:
        break;
      default:
        throw WikipediaPublicationException(
          trf('维基百科暂不可用（HTTP {statusCode}）。', {
            'statusCode': response.statusCode,
          }),
        );
    }

    const maxBytes = 2 * 1024 * 1024;
    final tooLarge = WikipediaPublicationException(tr('维基百科资料超过大小限制。'));
    if (response.contentLength > maxBytes) throw tooLarge;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (chunk.length > maxBytes - bytes.length) throw tooLarge;
      bytes.add(chunk);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
    } on FormatException {
      throw _responseError();
    }
    if (decoded case {'error': {'code': 'ratelimited' || 'maxlag'}}) {
      _limit(retryAfter);
    }
    if (decoded case {'error': {'code': 'missingtitle' || 'nosuchpageid'}}) {
      throw WikipediaPublicationException(tr('维基百科找不到这个条目，请核对链接。'));
    }
    if (decoded is Map && decoded.containsKey('error')) throw _responseError();
    return decoded;
  }

  WikipediaPage _parsePage(Object? decoded) {
    if (decoded
        case {
          'parse': {
            'title': final String title,
            'pageid': final int pageId,
            'revid': final int revision,
            'text': final String html,
          },
        }
        when _validTitle(title) &&
            pageId > 0 &&
            revision > 0 &&
            html.isNotEmpty) {
      return WikipediaPage(
        identity: WikipediaPageIdentity(
          pageId: pageId,
          title: title,
          source: _source,
        ),
        revision: revision,
        html: html,
      );
    }
    throw _responseError();
  }

  List<PublicationSearchCandidate> _parseSearch(Object? decoded) {
    if (decoded case {'query': {'search': final List<Object?> matches}}) {
      final candidates = <PublicationSearchCandidate>[];
      final seen = <int>{};
      for (final match in matches) {
        if (candidates.length >= _searchLimit) break;
        if (match case {
          'ns': 0,
          'pageid': final int pageId,
          'title': final String title,
        } when pageId > 0 && _validTitle(title) && seen.add(pageId)) {
          final description = switch (match) {
            {'snippet': final String snippet} => _plainSnippet(snippet),
            _ => null,
          };
          candidates.add(
            PublicationSearchCandidate(
              source: _source,
              title: title,
              uri: _articleUri(title, source: _source),
              description: description,
            ),
          );
        }
      }
      return List.unmodifiable(candidates);
    }
    throw _responseError();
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
        // Use the default cooldown when Retry-After is malformed.
      }
    }
    _retryAfter = retryAfter;
    throw WikipediaPublicationException(tr('维基百科请求受限，请稍后重试。'));
  }
}

String? _plainSnippet(String snippet) {
  final fragment = html.parseFragment(snippet);
  for (final element in fragment.querySelectorAll('script, style, template')) {
    element.remove();
  }
  final text = fragment.text?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text?.isNotEmpty == true ? text : null;
}

const _articlePaths = {
  'wiki',
  'zh',
  'zh-cn',
  'zh-hk',
  'zh-hans',
  'zh-hant',
  'zh-mo',
  'zh-my',
  'zh-sg',
  'zh-tw',
};

String _wikiHostFor(PublicationSource source) =>
    source == PublicationSource.japaneseWikipedia ? _jaWikiHost : _zhWikiHost;

String _articleTitle(
  String link, {
  PublicationSource source = PublicationSource.wikipedia,
}) {
  final linkError = _linkErrorFor(source);
  final host = _wikiHostFor(source);
  final mobileHost = source == PublicationSource.japaneseWikipedia
      ? 'ja.m.wikipedia.org'
      : 'zh.m.wikipedia.org';
  final allowedPaths = source == PublicationSource.japaneseWikipedia
      ? const {'wiki'}
      : _articlePaths;
  try {
    final uri = Uri.parse(link.trim());
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        (uri.host != host && uri.host != mobileHost) ||
        uri.authority.contains('@') ||
        uri.hasPort) {
      throw linkError;
    }
    final query = uri.queryParametersAll;
    if (const {'oldid', 'diff', 'curid'}.any(query.containsKey) ||
        (query['action'] != null &&
            (query['action']!.length != 1 ||
                query['action']!.single != 'view'))) {
      throw linkError;
    }
    final segments = uri.pathSegments;
    final String? title;
    if (uri.path == '/w/index.php') {
      title = query['title']?.singleOrNull;
    } else if (segments.length >= 2 &&
        allowedPaths.contains(segments.first) &&
        !query.containsKey('title')) {
      title = segments.skip(1).join('/');
    } else {
      throw linkError;
    }
    if (title != null && _validTitle(title)) return title;
  } on FormatException {
    // Invalid percent encoding or URI syntax.
  }
  throw linkError;
}

Uri _articleUri(
  String title, {
  PublicationSource source = PublicationSource.wikipedia,
}) => Uri.https(_wikiHostFor(source), '/wiki/${title.replaceAll(' ', '_')}');

final _invalidTitle = RegExp(r'[\x00-\x1f\x7f#<>\[\]{}|\\]');
final _specialTitle = RegExp(
  r'^(?:special|特殊|特別|特别)\s*:', // l10n-ignore
  caseSensitive: false,
);

bool _validTitle(String title) {
  final normalized = title.replaceAll('_', ' ').trim();
  return normalized.isNotEmpty &&
      !_invalidTitle.hasMatch(title) &&
      !title.split('/').any(const {'.', '..'}.contains) &&
      !_specialTitle.hasMatch(normalized);
}
