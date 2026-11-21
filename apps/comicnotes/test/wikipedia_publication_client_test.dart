import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'uses canonical API endpoint for article links and saved page IDs',
    () async {
      final requests = <Uri>[];
      final client = await _client((request) {
        expect(request.method, 'GET');
        expect(
          request.headers.value(HttpHeaders.userAgentHeader),
          contains('https://github.com/threeyang3'),
        );
        requests.add(request.uri);
        _writePage(request.response);
      });

      final page = await client.fetch(
        link:
            'https://zh.m.wikipedia.org/zh-tw/SPY%C3%97FAMILY%E9%96%93%E8%AB%9C#出版',
      );
      expect(page.identity.pageId, 42);
      expect(page.identity.uri.pathSegments, ['wiki', '漫畫_標題']);
      expect(page.revision, 10);
      expect(page.html, '<div>contents</div>');
      await client.fetch(
        link: 'http://zh.wikipedia.org/w/index.php?title=A%2BB',
      );
      await client.fetch(pageId: page.identity.pageId);

      expect(requests.map((uri) => uri.queryParameters), [
        {
          'action': 'parse',
          'page': 'SPY×FAMILY間諜',
          'redirects': '1',
          'prop': 'text|revid',
          'format': 'json',
          'formatversion': '2',
        },
        containsPair('page', 'A+B'),
        allOf(containsPair('pageid', '42'), isNot(contains('page'))),
      ]);
    },
  );

  test('rejects non-article addresses without opening a connection', () async {
    final client = WikipediaPublicationClient(
      createHttpClient: () => throw StateError('unexpected network request'),
    );
    for (final link in [
      'https://zh.wikipedia.org.example.com/wiki/漫畫',
      'https://name@zh.wikipedia.org/wiki/漫畫',
      'https://zh.wikipedia.org:8080/wiki/漫畫',
      'https://zh.wikipedia.org/w/api.php?action=parse',
      'https://zh.wikipedia.org/w/index.php?title=漫畫&oldid=17',
      'https://zh.wikipedia.org/w/index.php?title=漫畫%2F..%2F..%2Findex.php',
      'https://zh.wikipedia.org/wiki/漫畫?action=edit',
      'https://zh.wikipedia.org/wiki/Special:Redirect/page/42',
    ]) {
      await expectLater(
        client.fetch(link: link),
        throwsA(isA<WikipediaPublicationException>()),
      );
    }
    expect(
      WikipediaPublicationClient.articleUri(
        'http://zh.m.wikipedia.org/w/index.php?title=漫畫+標題',
      ),
      Uri.https('zh.wikipedia.org', '/wiki/漫畫_標題'),
    );
  });

  test(
    'searches for articles and returns safe titles, URLs and text',
    () async {
      final requests = <Uri>[];
      final client = await _client((request) {
        requests.add(request.uri);
        _writeSearch(request.response, [
          {
            'ns': 0,
            'pageid': 42,
            'title': '漫畫 標題 + 100%',
            'snippet':
                '<span class="searchmatch">漫畫</span> &amp; 故事 '
                '<script>alert(1)</script><style>.x{}</style>',
          },
          {'ns': 0, 'pageid': 42, 'title': '重複結果'},
          {'ns': 1, 'pageid': 43, 'title': 'Talk:漫畫'},
          {'ns': 0, 'pageid': 44, 'title': 'Special:Redirect/page/42'},
          {'ns': 0, 'pageid': 45, 'title': '漫畫/../index.php'},
          {'ns': 0, 'pageid': 46, 'title': '續集'},
        ]);
      });

      expect(await client.search('  '), isEmpty);
      expect(requests, isEmpty);
      final candidates = await client.search('  漫畫 標題 + 100%  ');
      expect(requests.single.queryParameters, {
        'action': 'query',
        'list': 'search',
        'srsearch': '漫畫 標題 + 100%',
        'srnamespace': '0',
        'srprop': 'snippet',
        'srlimit': '8',
        'format': 'json',
        'formatversion': '2',
      });
      expect(candidates.map((candidate) => candidate.title), [
        '漫畫 標題 + 100%',
        '續集',
      ]);
      final first = candidates.first;
      expect(first.source, PublicationSource.wikipedia);
      expect(first.uri.origin, 'https://zh.wikipedia.org');
      expect(first.uri.pathSegments, ['wiki', '漫畫_標題_+_100%']);
      expect(
        WikipediaPublicationClient.articleUri(first.uri.toString()),
        first.uri,
      );
      expect(first.description, '漫畫 & 故事');
      expect(candidates.last.description, isNull);
    },
  );

  test('coalesces duplicates and skips cancelled queued requests', () async {
    final requested = Completer<void>();
    final reply = Completer<void>();
    final pageIds = <String?>[];
    final client = await _client((request) async {
      final query = request.uri.queryParameters;
      final pageId = query['pageid'];
      pageIds.add(pageId ?? query['srsearch']);
      if (pageId == '42') {
        requested.complete();
        await reply.future;
      }
      if (pageId != null) {
        _writePage(request.response);
      } else {
        _writeSearch(request.response, []);
      }
    });
    final first = client.fetch(pageId: 42);
    await requested.future;
    final duplicate = client.fetch(pageId: 42);
    final cancellation = CancellationController();
    final skipped = expectLater(
      client.search('不應請求', cancellation: cancellation.token),
      throwsA(isA<SourceException>()),
    );
    final search = client.search('漫畫');
    final duplicateSearch = client.search('漫畫');
    final last = client.fetch(pageId: 44);
    cancellation.cancel();
    await skipped;
    expect(pageIds, ['42']);
    reply.complete();
    expect(await duplicate, same(await first));
    expect(await duplicateSearch, same(await search));
    await last;
    expect(pageIds, ['42', '漫畫', '44']);
  });

  test('honors Retry-After and refuses HTTP redirects', () async {
    var now = DateTime.utc(2026, 11, 4);
    var count = 0;
    final client = await _client((request) {
      count++;
      if (count == 1) {
        request.response.statusCode = HttpStatus.tooManyRequests;
        request.response.headers.set(HttpHeaders.retryAfterHeader, '20');
      } else {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '/unexpected');
      }
    }, now: () => now);
    await expectLater(client.search('漫畫'), throwsA(_error('请求受限')));
    now = now.add(const Duration(seconds: 19));
    await expectLater(client.fetch(pageId: 42), throwsA(_error('请求受限')));
    expect(count, 1);
    now = now.add(const Duration(seconds: 1));
    await expectLater(client.fetch(pageId: 42), throwsA(_error('HTTP 302')));
    expect(count, 2);
  });

  test('an API error overrides parse data even with HTTP 200', () async {
    final client = await _client((request) {
      request.response.write(
        jsonEncode({
          'error': {
            'code': 'action-notallowed',
            'info': 'Unauthorized API call',
          },
          'parse': {
            'title': '漫畫',
            'pageid': 42,
            'revid': 10,
            'text': '<div>contents</div>',
          },
        }),
      );
    });
    await expectLater(
      client.fetch(pageId: 42),
      throwsA(isA<WikipediaPublicationException>()),
    );
  });
}

Matcher _error(String text) => isA<WikipediaPublicationException>().having(
  (error) => error.message,
  'message',
  contains(text),
);

void _writePage(HttpResponse response) {
  response.write(
    jsonEncode({
      'parse': {
        'title': '漫畫 標題',
        'pageid': 42,
        'revid': 10,
        'text': '<div>contents</div>',
      },
    }),
  );
}

void _writeSearch(HttpResponse response, List<Map<String, Object?>> matches) {
  response.write(
    jsonEncode({
      'query': {'search': matches},
    }),
  );
}

Future<WikipediaPublicationClient> _client(
  FutureOr<void> Function(HttpRequest) handle, {
  DateTime Function()? now,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    await handle(request);
    await request.response.close();
  });
  return WikipediaPublicationClient(
    createHttpClient: () => _LoopbackClient(server.port),
    now: now,
  );
}

class _LoopbackClient implements HttpClient {
  _LoopbackClient(this.port);

  final int port;
  final _client = HttpClient();

  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    expect(url.origin, 'https://zh.wikipedia.org');
    expect(url.path, '/w/api.php');
    return _client.getUrl(
      Uri.http('127.0.0.1:$port', url.path, url.queryParameters),
    );
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
