import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

const _title = '漫畫_標題';
const _contents =
    '<h2>出版信息</h2><table><tbody><tr><td>1</td></tr></tbody></table>';

void main() {
  test('searches main-namespace titles and keeps official articles', () async {
    final requests = <Uri>[];
    const query = '跳跃和乐福鞋 + 漫画';
    final article = Uri.https('mzh.moegirl.org.cn', '/跳跃和乐福鞋');
    final client = await _client(requests, (request) {
      expect(
        request.headers.value(HttpHeaders.acceptHeader),
        'application/json',
      );
      request.response.write(
        jsonEncode([
          query,
          ['跳跃和乐福鞋', '重复条目', '外站链接', '特殊页面', '另一部作品'],
          [' 漫画 ', '', '', '', ''],
          [
            article.toString(),
            article.replace(fragment: '出版信息').toString(),
            'https://mzh.moegirl.org.cn.example.org/外站',
            'https://mzh.moegirl.org.cn/Special:Random',
            'https://zh.moegirl.org.cn/另一部作品',
          ],
        ]),
      );
    });

    final results = await client.search('  $query ');
    expect(results.map((entry) => entry.title), ['跳跃和乐福鞋', '另一部作品']);
    expect(results.map((entry) => entry.description), ['漫画', null]);
    expect(results.first.uri, article);
    expect(
      results.every((entry) => entry.source == PublicationSource.moegirl),
      isTrue,
    );
    expect(
      requests.single,
      Uri.https(article.host, '/api.php', {
        'action': 'opensearch',
        'search': query,
        'namespace': '0',
        'limit': '8',
        'format': 'json',
      }),
    );
    expect(await client.search(' '), isEmpty);
    expect(requests, hasLength(1));
  });

  test('search rate limits apply to article requests too', () async {
    var time = DateTime.utc(2026, 11, 17);
    final requests = <Uri>[];
    final client = await _client(requests, (request) {
      if (requests.length == 1) {
        request.response.headers.set(HttpHeaders.retryAfterHeader, '9');
        request.response.write('{"error":{"code":"ratelimited"}}');
      } else {
        request.response.write('["漫画",[],[],[]]');
      }
    }, now: () => time);

    await expectLater(client.search('漫画'), throwsA(_error('请求受限')));
    await expectLater(
      client.fetch(link: 'https://mzh.moegirl.org.cn/$_title'),
      throwsA(_error('请求受限')),
    );
    expect(requests, hasLength(1));
    time = time.add(const Duration(seconds: 9));
    expect(await client.search('漫画'), isEmpty);
    expect(requests, hasLength(2));
  });

  test('a cancelled queued search never contacts the provider', () async {
    final requests = <Uri>[];
    final started = Completer<void>();
    final unblock = Completer<void>();
    addTearDown(() {
      if (!unblock.isCompleted) unblock.complete();
    });
    final client = await _client(requests, (request) async {
      if (request.uri.queryParameters['search'] == '第一部作品') {
        started.complete();
        await unblock.future;
      }
      request.response.write('["漫画",[],[],[]]');
    });

    final first = client.search('第一部作品');
    await started.future;
    final shared = client.search('第一部作品');
    final controller = CancellationController();
    final second = client.search('取消的作品', cancellation: controller.token);
    final cancelled = expectLater(
      second,
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
    controller.cancel();
    await cancelled;
    unblock.complete();
    expect(await first, isEmpty);
    expect(await shared, isEmpty);
    expect(await client.search('下一部作品'), isEmpty);
    expect(requests.map((uri) => uri.queryParameters['search']), [
      '第一部作品',
      '下一部作品',
    ]);
  });

  test('retries a stalled candidate body on the other official host', () async {
    final requests = <Uri>[];
    final mobile = Uri.https('mzh.moegirl.org.cn', '/$_title');
    final desktop = mobile.replace(host: 'zh.moegirl.org.cn');
    final disconnected = Completer<void>();
    final client = await _client(requests, (request) async {
      if (request.uri.queryParameters['action'] == 'opensearch') {
        request.response.write(
          jsonEncode([
            _title,
            [_title],
            [],
            [mobile.toString()],
          ]),
        );
      } else if (requests.last == mobile) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        addTearDown(socket.destroy);
        void closed() {
          if (!disconnected.isCompleted) disconnected.complete();
          socket.destroy();
        }

        socket.listen((_) {}, onDone: closed, onError: (Object _) => closed());
        socket.write(
          'HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n'
          'Content-Length: 1024\r\n\r\n<html>',
        );
        await socket.flush();
      } else if (request.uri.path == '/api.php') {
        _writeInfo(request.response, revision: 10);
      } else {
        _writeArticle(request.response);
      }
    });

    final candidate = (await client.search(_title)).single;
    final page = await client.fetch(link: candidate.uri.toString());

    await disconnected.future.timeout(const Duration(seconds: 2));
    expect(page.identity.uri, desktop);
    expect(page.identity.pageId, 42);
    expect(page.revision, 10);
    expect(page.html, _contents);
    expect(requests.skip(1).take(2), [mobile, desktop]);
    expect(requests, hasLength(4));
    expect(requests.last.host, desktop.host);
    expect(requests.last.queryParameters['prop'], 'info');
  });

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
    final requests = <Uri>[];
    final client = await _client(requests, (request) {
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
    expect(requests.map((uri) => uri.host), [
      'zh.moegirl.org.cn',
      'zh.moegirl.org.cn',
    ]);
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
  FutureOr<void> Function(HttpRequest) handle, {
  DateTime Function()? now,
}) async {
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
    now: now,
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
