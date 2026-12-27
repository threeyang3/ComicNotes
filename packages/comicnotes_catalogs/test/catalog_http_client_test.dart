import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

typedef Handler = FutureOr<void> Function(HttpRequest request);

Future<HttpServer> serve(Handler handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    try {
      await handler(request);
    } on SocketException {
      // Expected when a bounded client rejects a body before it is sent.
    } on HttpException {
      // Expected when cancellation closes a response midstream.
    }
  });
  return server;
}

Uri address(HttpServer server, [String path = '/catalog']) =>
    Uri.parse('http://127.0.0.1:${server.port}$path');

CatalogHttpClient client(
  HttpServer server, {
  CatalogAuthorizationProvider? authorization,
  Duration timeout = const Duration(seconds: 2),
}) {
  final http = CatalogHttpClient(
    connection: CatalogConnection(
      id: 'fixture',
      name: 'Fixture',
      uri: address(server),
      accountScope: 'fixture-account',
      allowInsecureHttp: true,
    ),
    authorizationProvider: authorization,
    timeout: timeout,
    totalTimeout: const Duration(seconds: 4),
  );
  addTearDown(http.dispose);
  return http;
}

Matcher failsWith(CatalogErrorKind kind) => throwsA(
  isA<CatalogException>().having((error) => error.kind, 'kind', kind),
);

String feed([String content = '']) =>
    '<feed xmlns="$atomNamespace"><title>目录</title>$content</feed>';

void main() {
  test(
    'same-origin redirect retains auth and uses final response URL as base',
    () async {
      final observed = <String>[];
      final server = await serve((request) async {
        observed.add(request.headers.value('authorization') ?? 'none');
        if (request.uri.path == '/catalog') {
          request.response.statusCode = 302;
          request.response.headers.set('location', '/subpath/opds/root');
        } else {
          request.response.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          request.response.write(
            feed('''<entry><id>one</id><title>漫画</title>
          <link rel="http://opds-spec.org/image" href="cover.png"/></entry>'''),
          );
        }
        await request.response.close();
      });
      final http = client(
        server,
        authorization: () => 'Basic Zml4dHVyZTpwYXNz',
      );
      final catalog = OpdsCatalogClient(http);
      final result = await catalog.browse();
      expect(observed, ['Basic Zml4dHVyZTpwYXNz', 'Basic Zml4dHVyZTpwYXNz']);
      expect(result.uri.path, '/subpath/opds/root');
      expect(result.entries.single.imageUri!.path, '/subpath/opds/cover.png');
    },
  );

  test(
    'redirect to another origin is never requested and cannot receive auth',
    () async {
      var foreignRequests = 0;
      final foreign = await serve((request) async {
        foreignRequests++;
        await request.response.close();
      });
      final server = await serve((request) async {
        request.response.statusCode = 302;
        request.response.headers.set('location', address(foreign).toString());
        await request.response.close();
      });
      final http = client(server, authorization: () => 'Basic private');
      await expectLater(
        http.get(address(server)),
        failsWith(CatalogErrorKind.unsafeUrl),
      );
      expect(foreignRequests, 0);
    },
  );

  test(
    'insecure HTTP requires connection opt-in; URL credentials are rejected',
    () {
      expect(
        () => CatalogHttpClient(
          connection: CatalogConnection(
            id: 'a',
            name: 'a',
            uri: Uri.parse('http://127.0.0.1:8080/opds'),
            accountScope: 'a',
          ),
        ),
        throwsA(isA<CatalogException>()),
      );
      expect(
        () => CatalogHttpClient(
          connection: CatalogConnection(
            id: 'a',
            name: 'a',
            uri: Uri.parse('https://user:password@example.org/opds'),
            accountScope: 'a',
          ),
        ),
        throwsA(isA<CatalogException>()),
      );
    },
  );

  test(
    '401 response has no automatic credential retry and redacts URL and body',
    () async {
      var requests = 0;
      final server = await serve((request) async {
        requests++;
        request.response.statusCode = 401;
        request.response.write('private-server-content password=secret');
        await request.response.close();
      });
      final http = client(server);
      try {
        await http.get(address(server, '/catalog?token=private-token'));
        fail('Expected authentication error');
      } on CatalogException catch (error) {
        expect(error.kind, CatalogErrorKind.unauthorized);
        expect(error.toString(), isNot(contains('private-token')));
        expect(error.toString(), isNot(contains('secret')));
      }
      expect(requests, 1);
    },
  );

  test('429 respects Retry-After without retrying or polling', () async {
    var requests = 0;
    final server = await serve((request) async {
      requests++;
      request.response.statusCode = 429;
      request.response.headers.set('retry-after', '30');
      await request.response.close();
    });
    final http = client(server);
    await expectLater(
      http.get(address(server)),
      failsWith(CatalogErrorKind.rateLimited),
    );
    await expectLater(
      http.get(address(server)),
      failsWith(CatalogErrorKind.rateLimited),
    );
    expect(requests, 1);
  });

  test(
    'Range ignored as 200 is rejected before a large body is consumed',
    () async {
      final server = await serve((request) async {
        request.response.contentLength = 64 * 1024 * 1024;
        request.response.add([0]);
        await request.response.flush();
        // No remaining body is sent. Correct rejection must not wait for it.
      });
      final http = client(server);
      await expectLater(
        http.get(
          address(server),
          headers: {'Range': 'bytes=0-0'},
          maxBytes: 1,
          expectedStatus: 206,
        ),
        failsWith(CatalogErrorKind.invalidResponse),
      );
    },
  );

  test('decompressed response budget blocks a compact gzip bomb', () async {
    final server = await serve((request) async {
      request.response.headers.set('content-encoding', 'gzip');
      final bytes = gzip.encode(List.filled(8192, 65));
      request.response.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
    await expectLater(
      client(server).get(address(server), maxBytes: 256),
      failsWith(CatalogErrorKind.invalidResponse),
    );
  });

  test('header validation runs before receiving a body', () async {
    final server = await serve((request) async {
      request.response.statusCode = 206;
      request.response.headers.set('content-range', 'bytes 10-11/100');
      request.response.contentLength = 2;
      request.response.add([0]);
      await request.response.flush();
    });
    await expectLater(
      client(server).get(
        address(server),
        expectedStatus: 206,
        maxBytes: 2,
        validateHeaders: (headers) {
          expect(headers['content-range'], 'bytes 10-11/100');
          throw const SourceException(
            kind: SourceErrorKind.integrity,
            message: 'wrong range',
            retryable: false,
          );
        },
      ),
      throwsA(
        isA<SourceException>().having(
          (e) => e.kind,
          'kind',
          SourceErrorKind.integrity,
        ),
      ),
    );
  });

  test('cancelling a waiting request aborts without a late response', () async {
    final received = Completer<void>();
    final server = await serve((request) {
      received.complete();
    });
    final http = client(server);
    final controller = CancellationController();
    final pending = http.get(address(server), cancellation: controller.token);
    final expected = expectLater(
      pending,
      failsWith(CatalogErrorKind.cancelled),
    );
    await received.future.timeout(const Duration(seconds: 1));
    controller.cancel();
    await expected;
  });

  test(
    'a synchronous cancellation on progress stops before the next chunk',
    () async {
      final server = await serve((request) async {
        request.response.write('body');
        await request.response.close();
      });
      final http = client(server);
      final controller = CancellationController();
      final progress = <int>[];
      await expectLater(
        http.get(
          address(server),
          cancellation: controller.token,
          onProgress: (n) {
            progress.add(n);
            controller.cancel();
          },
        ),
        failsWith(CatalogErrorKind.cancelled),
      );
      expect(progress, [0]);
    },
  );

  test('timeouts and transport disposal close pending waits', () async {
    final received = Completer<void>();
    final server = await serve((request) {
      if (!received.isCompleted) received.complete();
    });
    final http = client(server, timeout: const Duration(milliseconds: 100));
    await expectLater(
      http.get(address(server)),
      failsWith(CatalogErrorKind.timeout),
    );
    http.dispose();
    await expectLater(
      http.get(address(server)),
      failsWith(CatalogErrorKind.cancelled),
    );
  });

  test(
    'stream download applies fixed revision headers and enforces actual size',
    () async {
      String? condition;
      final server = await serve((request) async {
        condition = request.headers.value('if-match');
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      final http = client(server);
      final bytes = await http
          .streamDownload(
            address(server),
            maxBytes: 3,
            expectedLength: 3,
            headers: {'If-Match': '"r1"'},
          )
          .expand((b) => b)
          .toList();
      expect(bytes, [1, 2, 3]);
      expect(condition, '"r1"');
      await expectLater(
        http.streamDownload(address(server), maxBytes: 2).drain<void>(),
        failsWith(CatalogErrorKind.invalidResponse),
      );
    },
  );

  test(
    'catalog search, details, navigation and UTF-8 execute real HTTP',
    () async {
      final requested = <Uri>[];
      final server = await serve((request) async {
        requested.add(request.uri);
        request.response.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        switch (request.uri.path) {
          case '/catalog':
            request.response.write(
              feed(
                '''
            <link rel="search" href="/opds/search.xml" type="application/opensearchdescription+xml"/>
            <entry><id>one</id><title>漫画</title><link rel="alternate" href="/opds/detail"
              type="application/atom+xml;type=entry;profile=opds-catalog"/></entry>''',
              ),
            );
          case '/opds/search.xml':
            request.response.write(
              '''<OpenSearchDescription xmlns="$openSearchNamespace">
            <Url type="application/atom+xml" template="lookup?q={searchTerms}"/>
            </OpenSearchDescription>''',
            );
          case '/opds/lookup':
            request.response.write(
              feed('<entry><id>search-result</id><title>搜索结果</title></entry>'),
            );
          case '/opds/detail':
            request.response.write(
              '<entry xmlns="$atomNamespace"><id>one</id><title>漫画</title><summary>完整信息</summary></entry>',
            );
          default:
            request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final catalog = OpdsCatalogClient(client(server));
      final root = await catalog.browse();
      final result = await catalog.search(root, '海贼 王&?');
      expect(result.entries.single.id, 'search-result');
      expect(requested.last.queryParameters['q'], '海贼 王&?');
      expect((await catalog.details(root.entries.single)).summary, '完整信息');
      expect(requested, hasLength(4));
      expect(requested.any((uri) => uri.path.endsWith('.cbz')), isFalse);
    },
  );

  test(
    'JSON OPDS2 and HTML sign-in pages report real capability boundaries',
    () async {
      final server = await serve((request) async {
        request.response.headers.contentType = request.uri.path == '/json'
            ? ContentType.json
            : ContentType.html;
        request.response.write(
          request.uri.path == '/json'
              ? jsonEncode({'metadata': {}})
              : '<html>login</html>',
        );
        await request.response.close();
      });
      final catalog = OpdsCatalogClient(client(server));
      await expectLater(
        catalog.browse(uri: address(server, '/json')),
        failsWith(CatalogErrorKind.unsupported),
      );
      await expectLater(
        catalog.browse(uri: address(server, '/html')),
        failsWith(CatalogErrorKind.invalidResponse),
      );
    },
  );
}
