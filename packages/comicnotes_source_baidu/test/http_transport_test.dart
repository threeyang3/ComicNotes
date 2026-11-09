import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:test/test.dart';
import 'http_server_helpers.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

Matcher kind(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((e) => e.kind, 'kind', kind));

void main() {
  late HttpServer server;
  late HttpBaiduHttpTransport transport;
  late Uri uri;
  final requests = <HttpRequest>[];
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    uri = Uri.parse('http://127.0.0.1:${server.port}/');
    requests.clear();
    transport = HttpBaiduHttpTransport(
      policy: BaiduRequestPolicy.loopback(server.port),
      timeout: const Duration(milliseconds: 300),
      bodyIdleTimeout: const Duration(milliseconds: 300),
      totalTimeout: const Duration(seconds: 3),
      maxJsonBytes: 64,
    );
  });
  tearDown(() async {
    transport.dispose();
    for (final request in requests) {
      try {
        await request.response.close();
      } catch (_) {}
    }
    await server.close(force: true);
  });
  void serve(FutureOr<void> Function(HttpRequest) handler) {
    server.listen((request) async {
      requests.add(request);
      await runServerHandler(() => handler(request));
    });
  }

  Future<BaiduHttpResponse> range({CancellationToken? cancellation}) =>
      transport.getRange(
        uri,
        headers: {'Range': 'bytes=0-7'},
        maxBytes: 9,
        cancellation: cancellation,
      );

  test('header stall times out and disconnects underlying socket', () async {
    final disconnected = Completer<void>();
    serve((r) async {
      final socket = await r.response.detachSocket(writeHeaders: false);
      socket.listen(
        (_) {},
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
          socket.destroy();
        },
        onError: (Object _) {},
      );
      addTearDown(socket.destroy);
    });
    await expectLater(range(), kind(SourceErrorKind.timeout));
    await disconnected.future.timeout(const Duration(seconds: 3));
  });

  for (final partial in [false, true]) {
    test(
      'body ${partial ? 'partial' : 'first chunk'} stall times out',
      () async {
        serve((r) async {
          r.response.statusCode = 206;
          r.response.contentLength = 8;
          if (partial) r.response.add([1, 2]);
          await r.response.flush();
        });
        await expectLater(range(), kind(SourceErrorKind.timeout));
      },
    );
  }

  for (final stage in ['headers', 'first body', 'partial body']) {
    test('cancel while waiting for $stage is immediate', () async {
      final ready = Completer<void>();
      serve((r) async {
        if (stage != 'headers') {
          r.response.statusCode = 206;
          r.response.contentLength = 8;
          if (stage == 'partial body') r.response.add([1]);
          await r.response.flush();
        }
        ready.complete();
      });
      final controller = CancellationController();
      final result = range(cancellation: controller.token);
      final assertion = expectLater(result, kind(SourceErrorKind.cancelled));
      await ready.future;
      controller.cancel();
      await assertion;
    });
  }

  test(
    'endless large redirect body is discarded and Range/UA survive',
    () async {
      serve((r) async {
        if (r.uri.path == '/') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/final');
          r.response.add(List.filled(128 * 1024, 1));
          await r.response.flush(); // deliberately never close
        } else {
          expect(r.headers.value('range'), 'bytes=0-7');
          expect(r.headers.value('user-agent'), 'pan.baidu.com');
          r.response.statusCode = 206;
          r.response.add(List.filled(8, 1));
          await r.response.close();
        }
      });
      final result = await transport.getRange(
        uri,
        headers: {'Range': 'bytes=0-7', 'User-Agent': 'pan.baidu.com'},
        maxBytes: 9,
      );
      expect(result.body.length, 8);
      expect(requests.length, 2);
    },
  );

  test(
    'total deadline spans redirects and continuously arriving chunks',
    () async {
      transport.dispose();
      transport = HttpBaiduHttpTransport(
        policy: BaiduRequestPolicy.loopback(server.port),
        timeout: const Duration(seconds: 3),
        bodyIdleTimeout: const Duration(seconds: 3),
        totalTimeout: const Duration(milliseconds: 350),
      );
      serve((r) async {
        if (r.uri.path == '/') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/final');
          await r.response.close();
        } else {
          r.response.statusCode = 206;
          final timer = Timer.periodic(const Duration(milliseconds: 40), (_) {
            r.response.add([1]);
            unawaited(r.response.flush().catchError((Object _) {}));
          });
          addTearDown(timer.cancel);
        }
      });
      await expectLater(
        transport.getRange(uri, headers: {}, maxBytes: 10000),
        kind(SourceErrorKind.timeout),
      );
    },
  );

  test('redirect loop has a finite hop budget', () async {
    serve((r) async {
      r.response.statusCode = 302;
      r.response.headers.set('location', '/');
      await r.response.close();
    });
    await expectLater(range(), kind(SourceErrorKind.protocol));
    expect(requests.length, 6);
  });

  test(
    'Range ignored is rejected at headers without awaiting huge body',
    () async {
      serve((r) async {
        r.response.contentLength = 1024 * 1024 * 1024;
        r.response.add([1]);
        await r.response.flush();
      });
      await expectLater(range(), kind(SourceErrorKind.rangeUnsupported));
    },
  );

  test('JSON body over independent cap fails', () async {
    serve((r) async {
      r.response.add(List.filled(65, 32));
      await r.response.close();
    });
    await expectLater(transport.getJson(uri), kind(SourceErrorKind.protocol));
  });

  test('Range body over cap fails without truncation', () async {
    serve((r) async {
      r.response.statusCode = 206;
      r.response.add(List.filled(10, 1));
      await r.response.close();
    });
    await expectLater(range(), kind(SourceErrorKind.protocol));
  });

  test('external client remains usable after transport disposal', () async {
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final external = HttpBaiduHttpTransport(
      policy: BaiduRequestPolicy.loopback(server.port),
      client: client,
    );
    external.dispose();
    serve((r) => r.response.close());
    final response = await (await client.getUrl(uri)).close();
    await response.drain<void>();
    expect(response.statusCode, 200);
  });

  test(
    'dispose aborts active owned requests and refuses new requests',
    () async {
      final ready = Completer<void>();
      serve((r) {
        ready.complete();
      });
      final result = range();
      final assertion = expectLater(result, kind(SourceErrorKind.cancelled));
      await ready.future;
      transport.dispose();
      await assertion;
      await expectLater(range(), throwsStateError);
    },
  );

  test(
    'datasource and adapter close leave injected shared HTTP transport usable',
    () async {
      transport.dispose();
      transport = HttpBaiduHttpTransport(
        policy: BaiduRequestPolicy.loopback(server.port),
      );
      serve((r) async {
        if (r.uri.path.contains('multimedia')) {
          r.response.write(
            jsonEncode({
              'errno': 0,
              'list': [
                {
                  'fs_id': 1,
                  'size': 8,
                  'dlink': uri.resolve('/bytes').toString(),
                },
              ],
            }),
          );
        } else {
          r.response.statusCode = 206;
          r.response.headers.set('content-range', 'bytes 0-7/8');
          r.response.add(List.filled(8, 1));
        }
        await r.response.close();
      });
      final credentials = StaticBaiduCredentialProvider('synthetic');
      final source = BaiduNetdiskStorageSource(
        credentials: credentials,
        transport: transport,
        api: BaiduApiClient(
          credentials: credentials,
          transport: transport,
          apiBase: uri,
        ),
      );
      final first = await source.openRandomAccess(BaiduLocator.file('1'));
      final second = await source.openRandomAccess(BaiduLocator.file('1'));
      await first.close();
      source.dispose(); // An injected transport belongs to its caller.
      expect(await second.read(0, 8), List.filled(8, 1));
      await second.close();
    },
  );

  test(
    'owned client closes once and injected client is never closed',
    () async {
      final owned = SpyClient(HttpClient());
      final external = SpyClient(HttpClient());
      addTearDown(() => external.delegate.close(force: true));
      final created = HttpOverrides.runZoned(
        () => HttpBaiduHttpTransport(
          policy: BaiduRequestPolicy.loopback(server.port),
        ),
        createHttpClient: (_) => owned,
      );
      created.dispose();
      created.dispose();
      expect(owned.closes, 1);
      HttpBaiduHttpTransport(
        policy: BaiduRequestPolicy.loopback(server.port),
        client: external,
      ).dispose();
      expect(external.closes, 0);
    },
  );

  test(
    'cancel redirected stalled body disconnects without another server chunk',
    () async {
      final ready = Completer<void>();
      final disconnected = Completer<void>();
      serve((r) async {
        if (r.uri.path == '/') {
          r.response.statusCode = 302;
          r.response.headers.set('location', '/final');
          await r.response.close();
        } else {
          final socket = await r.response.detachSocket(writeHeaders: false);
          addTearDown(socket.destroy);
          socket.write(
            'HTTP/1.1 206 Partial Content\r\nContent-Length: 8\r\n\r\n',
          );
          await socket.flush();
          socket.listen(
            (_) {},
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
              socket.destroy();
            },
            onError: (Object _) {
              if (!disconnected.isCompleted) disconnected.complete();
              socket.destroy();
            },
          );
          ready.complete();
        }
      });
      final controller = CancellationController();
      final assertion = expectLater(
        range(cancellation: controller.token),
        kind(SourceErrorKind.cancelled),
      );
      await ready.future;
      controller.cancel();
      await assertion;
      await disconnected.future.timeout(const Duration(seconds: 3));
    },
  );

  group('Baidu offline download', () {
    late BaiduNetdiskStorageSource source;
    final locator = BaiduLocator.file('1');
    const payload = [1, 2, 3, 4, 5, 6, 7, 8];

    setUp(() {
      transport.dispose();
      transport = HttpBaiduHttpTransport(
        policy: BaiduRequestPolicy.loopback(server.port),
        timeout: const Duration(seconds: 3),
        bodyIdleTimeout: const Duration(seconds: 3),
      );
      final credentials = StaticBaiduCredentialProvider('synthetic');
      source = BaiduNetdiskStorageSource(
        credentials: credentials,
        transport: transport,
        api: BaiduApiClient(
          credentials: credentials,
          transport: transport,
          apiBase: uri,
        ),
      );
      addTearDown(source.dispose);
    });

    void serveDownload(
      FutureOr<void> Function(HttpRequest) handler, {
      String Function(int lookup)? linkPath,
    }) {
      var lookups = 0;
      serve((request) async {
        if (request.uri.path.endsWith('/multimedia')) {
          expect(request.uri.queryParameters['dlink'], '1');
          final path = linkPath?.call(++lookups) ?? '/download';
          request.response.write(
            jsonEncode({
              'errno': 0,
              'list': [
                {
                  'fs_id': 1,
                  'size': payload.length,
                  'dlink': uri.resolve(path).toString(),
                },
              ],
            }),
          );
          await request.response.close();
          return;
        }
        await handler(request);
      });
    }

    test(
      'streams the whole file through a redirect and keeps Range reads',
      () async {
        final finishDownload = Completer<void>();
        addTearDown(() {
          if (!finishDownload.isCompleted) finishDownload.complete();
        });
        serveDownload((request) async {
          final response = request.response;
          expect(
            request.headers.value(HttpHeaders.userAgentHeader),
            'pan.baidu.com',
          );
          final range = request.headers.value(HttpHeaders.rangeHeader);
          if (range != null) {
            expect(request.uri.path, '/download');
            expect(range, 'bytes=2-3');
            response.statusCode = HttpStatus.partialContent;
            response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 2-3/8');
            response.add(payload.sublist(2, 4));
          } else if (request.uri.path == '/download') {
            expect(request.uri.queryParameters['access_token'], 'synthetic');
            response.statusCode = HttpStatus.found;
            response.headers.set(
              HttpHeaders.locationHeader,
              '/redirected?sig=cdn',
            );
          } else {
            expect(request.uri.path, '/redirected');
            expect(request.uri.queryParameters, {'sig': 'cdn'});
            response.contentLength = payload.length;
            response.bufferOutput = false;
            response.add(payload.sublist(0, 3));
            await response.flush();
            await finishDownload.future;
            response.add(payload.sublist(3));
          }
          await response.close();
        });

        expect(source.capabilities.download, isTrue);
        final received = <int>[];
        final stream = StreamIterator(source.openDownload(locator));
        addTearDown(stream.cancel);
        expect(await stream.moveNext(), isTrue);
        received.addAll(stream.current);
        expect(received, isNotEmpty);
        expect(received.length, lessThan(payload.length));
        finishDownload.complete();
        while (await stream.moveNext()) {
          received.addAll(stream.current);
        }
        expect(received, payload);
        expect(requests.map((r) => r.uri.path), [
          '/rest/2.0/xpan/multimedia',
          '/download',
          '/redirected',
        ]);

        final reader = await source.openRandomAccess(locator);
        addTearDown(reader.close);
        expect(await reader.read(2, 2), [3, 4]);
        expect(
          requests.last.headers.value(HttpHeaders.rangeHeader),
          'bytes=2-3',
        );
      },
    );

    for (final bytes in [7, 9]) {
      test(
        'rejects a chunked response of $bytes bytes for an 8-byte file',
        () async {
          serveDownload((request) async {
            request.response.headers.chunkedTransferEncoding = true;
            request.response.add(List.filled(bytes, 1));
            await request.response.close();
          });
          final delivered = <int>[];
          await expectLater(
            source.openDownload(locator).forEach(delivered.addAll),
            kind(SourceErrorKind.integrity),
          );
          expect(delivered.length, lessThanOrEqualTo(payload.length));
        },
      );
    }

    test(
      'refreshes an expired download link before emitting any bytes',
      () async {
        serveDownload((request) async {
          if (request.uri.path == '/download-1') {
            request.response.statusCode = HttpStatus.forbidden;
            request.response.write('rejected');
          } else {
            expect(request.uri.path, '/download-2');
            request.response.add(payload);
          }
          await request.response.close();
        }, linkPath: (lookup) => '/download-$lookup');

        final received = <int>[];
        await source.openDownload(locator).forEach(received.addAll);
        expect(received, payload);
        expect(requests.map((r) => r.uri.path), [
          '/rest/2.0/xpan/multimedia',
          '/download-1',
          '/rest/2.0/xpan/multimedia',
          '/download-2',
        ]);
      },
    );

    test('refuses to follow a redirect outside the Baidu policy', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      var otherRequests = 0;
      other.listen((request) async {
        otherRequests++;
        await request.response.close();
      });
      serveDownload((request) async {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${other.port}/other',
        );
        await request.response.close();
      });

      await expectLater(
        source.openDownload(locator).drain<void>(),
        kind(SourceErrorKind.protocol),
      );
      expect(otherRequests, 0);
    });

    test(
      'cancelling a stalled transfer closes the underlying socket',
      () async {
        final disconnected = Completer<void>();
        serveDownload((request) async {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          addTearDown(socket.destroy);
          socket.write('HTTP/1.1 200 OK\r\nContent-Length: 8\r\n\r\n');
          socket.add(payload.sublist(0, 3));
          await socket.flush();
          socket.listen(
            (_) {},
            onDone: () {
              if (!disconnected.isCompleted) disconnected.complete();
            },
            onError: (Object _) {
              if (!disconnected.isCompleted) disconnected.complete();
            },
          );
        });
        final controller = CancellationController();
        final stream = StreamIterator(
          source.openDownload(locator, cancellation: controller.token),
        );
        addTearDown(stream.cancel);
        expect(await stream.moveNext(), isTrue);
        expect(stream.current, isNotEmpty);
        controller.cancel();
        await expectLater(stream.moveNext(), kind(SourceErrorKind.cancelled));
        await disconnected.future.timeout(const Duration(seconds: 3));
      },
    );
  });

  test('late request creation is aborted after timeout', () async {
    final socketReady = Completer<ConnectionTask<Socket>>();
    final client = HttpClient()
      ..connectionFactory = (uri, proxy, port) => socketReady.future;
    addTearDown(() => client.close(force: true));
    transport.dispose();
    transport = HttpBaiduHttpTransport(
      policy: BaiduRequestPolicy.loopback(server.port),
      client: client,
      timeout: const Duration(milliseconds: 100),
    );
    final disconnected = Completer<void>();
    final rawServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => rawServer.close());
    rawServer.listen((socket) {
      addTearDown(socket.destroy);
      socket.listen(
        (_) {},
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
          socket.destroy();
        },
      );
    });
    await expectLater(range(), kind(SourceErrorKind.timeout));
    socketReady.complete(
      await Socket.startConnect('127.0.0.1', rawServer.port),
    );
    await disconnected.future.timeout(const Duration(seconds: 3));
  });
}

class SpyClient implements HttpClient {
  SpyClient(this.delegate);
  final HttpClient delegate;
  int closes = 0;
  @override
  Future<HttpClientRequest> getUrl(Uri url) => delegate.getUrl(url);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      delegate.openUrl(method, url);
  @override
  void close({bool force = false}) {
    closes++;
    delegate.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
