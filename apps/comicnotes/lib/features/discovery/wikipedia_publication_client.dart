import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';

const _wikiHost = 'zh.wikipedia.org';
const _linkError = WikipediaPublicationException('请输入中文维基百科的条目链接。');
const _responseError = WikipediaPublicationException('维基百科返回的条目资料无法识别。');

class WikipediaPublicationException implements Exception {
  const WikipediaPublicationException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum PublicationSource {
  wikipedia('中文维基百科'),
  moegirl('萌娘百科');

  const PublicationSource(this.label);

  final String label;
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

  Uri get uri => _uri ?? _articleUri(title);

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
    HttpClient Function()? createHttpClient,
    DateTime Function()? now,
  }) : _createHttpClient = createHttpClient ?? HttpClient.new,
       _now = now ?? DateTime.now;

  final HttpClient Function() _createHttpClient;
  final DateTime Function() _now;
  final _pending = <(Uri, CancellationToken?), Future<WikipediaPage>>{};
  Future<void> _queue = Future.value();
  DateTime? _retryAfter;

  /// Converts a pasted article link into an HTTPS original, without a request.
  static Uri articleUri(String link) => _articleUri(_articleTitle(link));

  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async {
    if ((link == null) == (pageId == null)) {
      throw ArgumentError('Provide either a Wikipedia link or a page ID.');
    }
    if (pageId != null && pageId <= 0) throw _linkError;
    cancellation?.throwIfCancelled();
    final uri = Uri.https(_wikiHost, '/w/api.php', {
      'action': 'parse',
      if (link != null) 'page': _articleTitle(link) else 'pageid': '$pageId',
      'redirects': '1',
      'prop': 'text|revid',
      'format': 'json',
      'formatversion': '2',
    });
    // Different tokens represent independently cancellable user actions.
    final key = (uri, cancellation);
    final pending = _pending.putIfAbsent(key, () {
      final request = _queue
          .then((_) => _fetch(uri, cancellation))
          .whenComplete(() {
            _pending.remove(key);
          });
      _queue = request.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      return request;
    });
    return cancellation == null ? pending : cancellation.wait(pending);
  }

  Future<WikipediaPage> _fetch(Uri uri, CancellationToken? cancellation) async {
    cancellation?.throwIfCancelled();
    if (_retryAfter case final retryAfter? when _now().isBefore(retryAfter)) {
      throw const WikipediaPublicationException('维基百科请求受限，请稍后重试。');
    }
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = _read(client, uri).timeout(const Duration(seconds: 20));
      return await (cancellation == null
          ? request
          : cancellation.wait(request));
    } on TimeoutException {
      throw const WikipediaPublicationException('维基百科请求超时，请检查网络后重试。');
    } on SocketException {
      throw const WikipediaPublicationException('无法连接维基百科，请检查网络后重试。');
    } on HandshakeException {
      throw const WikipediaPublicationException('无法建立到维基百科的安全连接。');
    } on HttpException {
      throw const WikipediaPublicationException('维基百科网络请求失败，请稍后重试。');
    } finally {
      client.close(force: true);
    }
  }

  Future<WikipediaPage> _read(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(
      HttpHeaders.userAgentHeader,
      'Manjian/0.1.0 (https://github.com/threeyang3) WikipediaPublication/1.0',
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
          '维基百科暂不可用（HTTP ${response.statusCode}）。',
        );
    }

    const maxBytes = 2 * 1024 * 1024;
    const tooLarge = WikipediaPublicationException('维基百科资料超过大小限制。');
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
      throw _responseError;
    }
    if (decoded case {'error': {'code': 'ratelimited' || 'maxlag'}}) {
      _limit(retryAfter);
    }
    if (decoded case {'error': {'code': 'missingtitle' || 'nosuchpageid'}}) {
      throw const WikipediaPublicationException('维基百科找不到这个条目，请核对链接。');
    }
    if (decoded is Map && decoded.containsKey('error')) throw _responseError;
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
        identity: WikipediaPageIdentity(pageId: pageId, title: title),
        revision: revision,
        html: html,
      );
    }
    throw _responseError;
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
    throw const WikipediaPublicationException('维基百科请求受限，请稍后重试。');
  }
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

String _articleTitle(String link) {
  try {
    final uri = Uri.parse(link.trim());
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        (uri.host != _wikiHost && uri.host != 'zh.m.wikipedia.org') ||
        uri.authority.contains('@') ||
        uri.hasPort) {
      throw _linkError;
    }
    final query = uri.queryParametersAll;
    if (const {'oldid', 'diff', 'curid'}.any(query.containsKey) ||
        (query['action'] != null &&
            (query['action']!.length != 1 ||
                query['action']!.single != 'view'))) {
      throw _linkError;
    }
    final segments = uri.pathSegments;
    final String? title;
    if (uri.path == '/w/index.php') {
      title = query['title']?.singleOrNull;
    } else if (segments.length >= 2 &&
        _articlePaths.contains(segments.first) &&
        !query.containsKey('title')) {
      title = segments.skip(1).join('/');
    } else {
      throw _linkError;
    }
    if (title != null && _validTitle(title)) return title;
  } on FormatException {
    // Invalid percent encoding or URI syntax.
  }
  throw _linkError;
}

Uri _articleUri(String title) =>
    Uri.https(_wikiHost, '/wiki/${title.replaceAll(' ', '_')}');

final _invalidTitle = RegExp(r'[\x00-\x1f\x7f#<>\[\]{}|\\]');
final _specialTitle = RegExp(
  r'^(?:special|特殊|特別|特别)\s*:',
  caseSensitive: false,
);

bool _validTitle(String title) {
  final normalized = title.replaceAll('_', ' ').trim();
  return normalized.isNotEmpty &&
      !_invalidTitle.hasMatch(title) &&
      !title.split('/').any(const {'.', '..'}.contains) &&
      !_specialTitle.hasMatch(normalized);
}
