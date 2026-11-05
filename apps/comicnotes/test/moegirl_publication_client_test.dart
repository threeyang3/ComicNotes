import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:flutter_test/flutter_test.dart';

const _title = '漫畫_標題';
const _contents =
    '<h2>出版信息</h2><table><tbody><tr><td>1</td></tr></tbody></table>';

void main() {
  test(
    'checks identity once and keeps the revision attached to the HTML',
    () async {
      final requests = <Uri>[];
      final client = await _client(requests, (request) {
        if (request.uri.path == '/api.php') {
          _writeInfo(request.response, revision: 9);
        } else {
          _writeArticle(request.response);
        }
      });
      final article = Uri.https('mzh.moegirl.org.cn', '/$_title');
      final page = await client.fetch(
        link: article.replace(fragment: '出版信息').toString(),
      );
      expect(page.identity.pageId, 42);
      expect(page.identity.title, '漫畫 標題');
      expect(page.identity.source, PublicationSource.moegirl);
      expect(page.identity.uri, article);
      expect(page.revision, 10);
      expect(page.html, _contents);

      await client.fetch(previous: page.identity);
      expect(requests, [
        article,
        Uri.https(article.host, '/api.php', {
          'action': 'query',
          'prop': 'info',
          'titles': '漫畫 標題',
          'redirects': '1',
          'format': 'json',
          'formatversion': '2',
        }),
        article,
      ]);
    },
  );

  test('rejects older HTML when info knows a newer revision', () async {
    final client = await _client([], (request) {
      if (request.uri.path == '/api.php') {
        _writeInfo(request.response, revision: 11);
      } else {
        _writeArticle(request.response);
      }
    });
    await expectLater(
      client.fetch(link: 'https://zh.moegirl.org.cn/$_title'),
      throwsA(_error('旧修订')),
    );
  });

  test('rejects challenge-only HTML and HTTP 200 API errors', () async {
    final requests = <Uri>[];
    final client = await _client(requests, (request) {
      switch (request.uri.path) {
        case '/api.php':
          request.response.write(
            '{"error":{"code":"action-notallowed","info":"Unauthorized API call"}}',
          );
        case '/Challenge':
          request.response.write(
            '<noscript>This site requires JavaScript enabled</noscript>',
          );
        default:
          _writeArticle(request.response);
      }
    });
    await expectLater(
      client.fetch(link: 'https://zh.moegirl.org.cn/Challenge'),
      throwsA(_error('条目正文')),
    );
    await expectLater(
      client.fetch(link: 'https://zh.moegirl.org.cn/$_title'),
      throwsA(_error('条目身份')),
    );
    expect(requests.map((uri) => Uri.decodeComponent(uri.path)), [
      '/Challenge',
      '/$_title',
      '/api.php',
    ]);
  });

  test(
    'verifies a same-host redirect and rejects off-host redirects',
    () async {
      final requests = <Uri>[];
      final client = await _client(requests, (request) {
        switch (request.uri.path) {
          case '/Alias':
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              Uri(path: '/$_title').toString(),
            );
          case '/External':
            request.response.statusCode = HttpStatus.found;
            request.response.headers.set(
              HttpHeaders.locationHeader,
              'https://example.org/Article',
            );
          case '/api.php':
            expect(request.uri.queryParameters['titles'], 'Alias');
            _writeInfo(request.response, revision: 10);
          default:
            _writeArticle(request.response);
        }
      });
      final page = await client.fetch(link: 'https://zh.moegirl.org.cn/Alias');
      expect(page.identity.uri, Uri.https('zh.moegirl.org.cn', '/$_title'));
      await expectLater(
        client.fetch(link: 'https://zh.moegirl.org.cn/External'),
        throwsA(_error('条目身份')),
      );
      expect(requests.map((uri) => Uri.decodeComponent(uri.path)), [
        '/Alias',
        '/$_title',
        '/api.php',
        '/External',
      ]);
    },
  );
}

Matcher _error(String text) => isA<WikipediaPublicationException>().having(
  (error) => error.message,
  'message',
  contains(text),
);

void _writeArticle(HttpResponse response) {
  final config = jsonEncode({
    'wgNamespaceNumber': 0,
    'wgIsArticle': true,
    'wgPageName': _title,
    'wgArticleId': 42,
    'wgRevisionId': 10,
    'wgCurRevisionId': 20,
  });
  response.write('''
<html><head><script>RLCONF=$config;\nRLSTATE={};</script></head>
<body><noscript>This site requires JavaScript enabled</noscript>
<div id="mw-content-text"><div class="mw-parser-output">$_contents</div></div>
</body></html>''');
}

void _writeInfo(HttpResponse response, {required int revision}) {
  response.write(
    jsonEncode({
      'query': {
        'pages': [
          {'pageid': 42, 'ns': 0, 'lastrevid': revision},
        ],
      },
    }),
  );
}

Future<MoegirlPublicationClient> _client(
  List<Uri> requests,
  FutureOr<void> Function(HttpRequest) handle,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    expect(request.method, 'GET');
    expect(
      request.headers.value(HttpHeaders.userAgentHeader),
      contains('https://github.com/threeyang3'),
    );
    await handle(request);
    await request.response.close();
  });
  return MoegirlPublicationClient(
    createHttpClient: () => _LoopbackClient(server.port, requests),
  );
}

class _LoopbackClient implements HttpClient {
  _LoopbackClient(this.port, this.requests);

  final int port;
  final List<Uri> requests;
  final _client = HttpClient();

  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    requests.add(url);
    return _client.getUrl(
      Uri.http('127.0.0.1:$port', url.path, url.queryParameters),
    );
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
