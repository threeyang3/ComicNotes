import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/publisher_source.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/web_chapter_images.dart';

const _url = 'https://example.org';
final _cancelled = throwsA(
  isA<SourceException>().having(
    (e) => e.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

class _Origins extends HttpOverrides {
  _Origins(this.ports);
  final Map<String, int> ports;
  late HttpClient client;
  final opened = <String>[];
  WebComicHttp open({bool website = true}) {
    final http = HttpOverrides.runWithHttpOverrides(
      website
          ? WebComicHttp.websiteImages
          : () => WebComicHttp(imageOnly: true),
      this,
    );
    addTearDown(http.close);
    return http;
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    client = super.createHttpClient(context);
    return _Mirror(client, ports, opened);
  }
}

// Forward the actual connection settings, not just the request URLs.
class _Mirror extends Fake implements HttpClient {
  _Mirror(this._client, this._ports, this._opened);
  final HttpClient _client;
  final Map<String, int> _ports;
  final List<String> _opened;

  @override
  set connectionTimeout(Duration? timeout) =>
      _client.connectionTimeout = timeout;
  @override
  set idleTimeout(Duration timeout) => _client.idleTimeout = timeout;
  @override
  set maxConnectionsPerHost(int? maximum) =>
      _client.maxConnectionsPerHost = maximum;
  @override
  set userAgent(String? agent) => _client.userAgent = agent;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    _opened.add(url.path);
    return _client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: _ports[url.host]!),
    );
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
}

// Shorten the one HTTP deadline under test without changing the socket
// timeout, keep-alive periods, or the deadlines of neighbouring requests.
Future<WebComicResponse> _shortDeadline(WebComicHttp http, String path) {
  return runZoned(
    () => http.read('$_url/$path', limit: 2),
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, delay, callback) => parent.createTimer(
        zone,
        delay == WebComicHttp.requestTimeout
            ? const Duration(milliseconds: 250)
            : delay,
        callback,
      ),
    ),
  );
}

void main() {
  late HttpServer server;
  late WebComicHttp http;
  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    http = HttpOverrides.runWithHttpOverrides(
      WebComicHttp.new,
      ChapterImageFixture(server.port, host: 'example.org'),
    );
    addTearDown(http.close);
  });

  test(
    'imports, covers and page requests reject invalid HTTPS addresses',
    () async {
      for (final address in [
        'http://example.org',
        'https:missing-host',
        'https://user@example.org',
        '$_url/${'a' * 8192}',
      ]) {
        expect(parseWebSourceUri(address), isNull);
        await expectLater(http.read(address, limit: 1), throwsFormatException);
      }
      expect(parseWebSourceUri('$_url/作品'), Uri.parse('$_url/作品'));
    },
  );

  test(
    'page loads discard error bodies but source APIs can read them',
    () async {
      final images = HttpOverrides.runWithHttpOverrides(
        () => WebComicHttp(imageOnly: true),
        ChapterImageFixture(server.port, host: 'example.org'),
      );
      addTearDown(images.close);
      server.listen((request) async {
        request.response.statusCode = 503;
        request.response.headers.set(HttpHeaders.retryAfterHeader, '30');
        request.response.headers.set(HttpHeaders.setCookieHeader, 'private=1');
        request.response.contentLength = 5;
        request.response.write('later');
        await request.response.close();
      });
      final result = await images.read(_url, limit: 1);
      expect(result.status, 503);
      expect(result.bytes, isEmpty);
      expect(result.headers, {HttpHeaders.retryAfterHeader: '30'});
      expect(utf8.decode((await http.read(_url, limit: 5)).bytes), 'later');
    },
  );

  test(
    'website pages keep idle sockets between turns within a single reader',
    () async {
      final old = _Origins({'example.org': server.port});
      final reader = _Origins({'example.org': server.port});
      final usual = old.open(website: false);
      final images = reader.open();
      expect(old.client.idleTimeout, const Duration(seconds: 10));
      expect(reader.client.idleTimeout, const Duration(seconds: 45));
      expect(reader.client.maxConnectionsPerHost, 2);
      final ports = <String, List<int>>{};
      server.idleTimeout = const Duration(seconds: 90);
      server.listen((r) async {
        (ports[r.uri.path] ??= []).add(r.connectionInfo!.remotePort);
        r.response.write('ok');
        await r.response.close();
      });
      Future<void> turn() async {
        await usual.read('$_url/ordinary', limit: 2);
        await images.read('$_url/website', limit: 2);
      }

      await turn();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await turn();
      expect(ports['/website']!.toSet(), hasLength(1));
      expect(ports['/ordinary']!.toSet(), hasLength(1));
      expect(ports['/website']!.first, isNot(ports['/ordinary']!.first));
      // Opt in to testing a real reading pause without delaying normal CI.
      if (const bool.fromEnvironment('MANJIAN_TEST_READING_PAUSE')) {
        await Future<void>.delayed(const Duration(seconds: 12));
        await turn();
        expect(ports['/website']!.toSet(), hasLength(1));
        expect(ports['/ordinary']!.toSet(), hasLength(2));
      }
    },
  );

  test(
    'a busy host leaves others usable and skips cancelled pages before openUrl',
    () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => other.close(force: true));
      final local = _Origins({
        'example.org': server.port,
        'b.invalid': other.port,
      });
      final images = local.open();
      final firstTwo = Completer<void>();
      final resume = Completer<void>();
      addTearDown(() {
        if (!resume.isCompleted) resume.complete();
      });
      final seen = <String>[];
      final ports = <int>{};
      server.listen((r) async {
        seen.add(r.uri.path);
        ports.add(r.connectionInfo!.remotePort);
        if (seen.length == 2) firstTwo.complete();
        await resume.future;
        r.response.write('ok');
        await r.response.close();
      });
      other.listen((r) async {
        r.response.write('ok');
        await r.response.close();
      });
      final token = CancellationController();
      final pages = [
        for (var i = 0; i < 6; i++)
          images.read(
            '$_url/$i',
            limit: 2,
            cancellation: i == 2 ? token.token : null,
          ),
      ];
      final cancelled = expectLater(pages[2], _cancelled);
      await firstTwo.future;
      expect(local.opened, ['/0', '/1']);
      final available = await images
          .read('https://b.invalid/next', limit: 2)
          .timeout(const Duration(seconds: 2));
      expect(available.status, 200);
      token.cancel();
      await cancelled.timeout(const Duration(seconds: 2));
      resume.complete();
      await Future.wait([
        for (var i = 0; i < 6; i++)
          if (i != 2) pages[i],
      ]);
      expect(local.opened, ['/0', '/1', '/next', '/3', '/4', '/5']);
      expect(seen, unorderedEquals(['/0', '/1', '/3', '/4', '/5']));
      expect(ports, hasLength(2));
    },
  );

  test(
    'website pool admits six transfers and skips a blocked host on release',
    () async {
      final servers = {'a.invalid': server};
      for (final host in ['b.invalid', 'c.invalid', 'd.invalid']) {
        final peer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => peer.close(force: true));
        servers[host] = peer;
      }
      final local = _Origins(
        servers.map((host, peer) => MapEntry(host, peer.port)),
      );
      final images = local.open();
      final full = Completer<void>();
      final held = <String, HttpResponse>{};
      for (final peer in servers.values) {
        peer.listen((r) async {
          if (r.uri.path.endsWith('next')) {
            await r.response.close();
          } else {
            held[r.uri.path] = r.response;
            if (held.length == 6) full.complete();
          }
        });
      }
      final transfers = [
        for (final host in ['a', 'b', 'c'])
          for (final i in [0, 1])
            images.read('https://$host.invalid/$host$i', limit: 1),
      ];
      await full.future;
      final queued = images.read('https://a.invalid/a-next', limit: 1);
      final available = images.read('https://d.invalid/d-next', limit: 1);
      expect(local.opened, hasLength(6));
      await held.remove('/b0')!.close();
      expect((await available.timeout(const Duration(seconds: 2))).status, 200);
      expect(local.opened.last, '/d-next');
      for (final response in held.values) {
        await response.close();
      }
      await Future.wait([...transfers, queued]);
      expect(local.opened.last, '/a-next');
    },
  );

  test(
    'streaming image deadlines release capacity without repeating a GET',
    () async {
      final local = _Origins({'example.org': server.port});
      final images = local.open();
      final token = CancellationController();
      final firstTwo = Completer<void>();
      final seen = <String>[];
      server.listen((r) async {
        seen.add(r.uri.path);
        if (r.uri.path == '/next') {
          r.response.write('ok');
          await r.response.close();
          return;
        }
        r.response.contentLength = 2;
        r.response.write('x');
        await r.response.flush();
        if (seen.length == 2 && !firstTwo.isCompleted) firstTwo.complete();
      });
      final held = expectLater(
        images.read('$_url/held', limit: 2, cancellation: token.token),
        _cancelled,
      );
      final slow = expectLater(
        _shortDeadline(images, 'slow'),
        throwsA(isA<TimeoutException>()),
      );
      await firstTwo.future;
      final next = images.read('$_url/next', limit: 2);
      await slow;
      expect((await next.timeout(const Duration(seconds: 2))).status, 200);
      token.cancel();
      await held;
      expect(local.opened, ['/held', '/slow', '/next']);
      expect(seen, unorderedEquals(local.opened));
    },
  );

  test(
    'website queue is bounded and close stops active and waiting requests',
    () async {
      final local = _Origins({'example.org': server.port});
      final images = local.open();
      final active = Completer<void>();
      var count = 0;
      server.listen((r) async {
        r.response.contentLength = 2;
        r.response.write('x');
        await r.response.flush();
        if (++count == 2) active.complete();
      });
      var closing = false;
      Future<void> queued(int i) async {
        await expectLater(images.read('$_url/$i', limit: 2), throwsStateError);
        expect(closing, isTrue, reason: 'Page $i was rejected early');
      }

      final pending = [queued(0), queued(1)];
      await active.future;
      await expectLater(
        _shortDeadline(images, 'expired'),
        throwsA(isA<TimeoutException>()),
      );
      pending.addAll([for (var i = 2; i < 8; i++) queued(i)]);
      await expectLater(
        images.read('$_url/overflow', limit: 2),
        throwsStateError,
      );
      closing = true;
      images.close();
      await Future.wait(pending).timeout(const Duration(seconds: 2));
      await expectLater(
        images.read('$_url/closed', limit: 2),
        throwsStateError,
      );
      expect(local.opened, ['/0', '/1']);
      expect(count, 2);
    },
  );

  for (final twi4 in [false, true]) {
    final host = twi4 ? 'sai-zen-sen.jp' : 'www.comic-essay.com';
    test(
      '$host keeps slow HTML and a late first image on the same connection',
      () async {
        // Scale the first-image idle threshold down. Every response is slower
        // than that threshold but well within the ordinary request deadline.
        final client = HttpOverrides.runWithHttpOverrides(
          () => WebComicHttp(
            imageOnly: true,
            imageIdleTimeout: const Duration(milliseconds: 150),
          ),
          ChapterImageFixture(server.port, host: host),
        );
        final source = twi4
            ? PublisherSource.twi4('site', 'Twi4', http: client)
            : PublisherSource.comicEssay('site', 'Essay', http: client);
        addTearDown(source.close);
        final chapter = twi4 ? '/comics/twi4/book/1.html' : '/read/book/1.html';
        final image = twi4 ? '/comics/twi4/book/1.png' : '/archives/1.png';
        final markup = twi4
            ? '<article class="comic"><div class="section-body"><img src="$image"></div></article>'
            : '<div class="episode-comic__image"><img src="$image"></div>';
        final pixels = img.encodePng(img.Image(width: 12, height: 16));
        final paths = <String>[];
        final ports = <int>[];
        server.listen((request) async {
          paths.add(request.uri.path);
          ports.add(request.connectionInfo!.remotePort);
          await Future<void>.delayed(const Duration(milliseconds: 260));
          if (request.uri.path == chapter) {
            request.response.write(markup);
          } else {
            request.response.add(pixels);
          }
          await request.response.close();
        });
        final doc = await WebComicDocument.openSourceChapter(
          source,
          'book',
          '1',
        );
        addTearDown(doc.close);
        expect(await doc.readPage(0), orderedEquals(pixels));
        expect(paths, [chapter, image]);
        expect(
          ports[1],
          ports.first,
          reason: 'The first image reuses the chapter socket.',
        );
      },
    );
  }

  test(
    'a stalled first body is retried once and the next body gets the remaining budget',
    () async {
      final images = HttpOverrides.runWithHttpOverrides(
        () => WebComicHttp(
          imageOnly: true,
          imageIdleTimeout: const Duration(milliseconds: 150),
        ),
        ChapterImageFixture(server.port, host: 'example.org'),
      );
      addTearDown(images.close);
      final pixels = img.encodePng(img.Image(width: 12, height: 16));
      var calls = 0;
      server.listen((request) async {
        final attempt = ++calls;
        request.response.contentLength = pixels.length;
        request.response.add(pixels.sublist(0, 4));
        await request.response.flush();
        if (attempt == 1) return;
        await Future<void>.delayed(const Duration(milliseconds: 260));
        request.response.add(pixels.sublist(4));
        await request.response.close();
      });
      final doc = WebComicDocument.website('website:test', 'comic', 'episode', [
        '$_url/opening.png',
      ], chapterHttp: images);
      addTearDown(doc.close);
      expect(await doc.readPage(0), orderedEquals(pixels));
      expect(calls, 2);
    },
  );

  test(
    'stalled image bodies time out without closing the shared client',
    () async {
      final images = HttpOverrides.runWithHttpOverrides(
        () => WebComicHttp(imageIdleTimeout: const Duration(milliseconds: 250)),
        ChapterImageFixture(server.port, host: 'example.org'),
      );
      addTearDown(images.close);
      server.listen((request) async {
        if (request.uri.path == '/silent') {
          request.response.contentLength = 3;
          request.response.write('a');
          await request.response.flush();
          return;
        }
        request.response.write('ok');
        await request.response.close();
      });
      await expectLater(
        images.read('$_url/silent', limit: 3, firstImageAttempt: true),
        throwsA(isA<TimeoutException>()),
      );
      expect((await images.read(_url, limit: 2)).bytes, utf8.encode('ok'));
    },
  );

  test(
    'a slow image that keeps progressing may outlive its idle timeout',
    () async {
      final images = HttpOverrides.runWithHttpOverrides(
        () => WebComicHttp(
          imageOnly: true,
          imageIdleTimeout: const Duration(milliseconds: 600),
        ),
        ChapterImageFixture(server.port, host: 'example.org'),
      );
      addTearDown(images.close);
      server.listen((request) async {
        request.response.bufferOutput = false;
        request.response.contentLength = 4;
        for (var i = 0; i < 4; i++) {
          if (i > 0) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
          request.response.add([i]);
          await request.response.flush();
        }
        await request.response.close();
      });
      expect(
        (await images.read(_url, limit: 4, firstImageAttempt: true)).bytes,
        [0, 1, 2, 3],
      );
    },
  );

  test(
    'cancellation after headers releases a streaming body immediately',
    () async {
      final received = Completer<void>();
      server.listen((request) async {
        if (request.uri.path == '/partial') {
          request.response.contentLength = 4;
          request.response.write('a');
          await request.response.flush();
          received.complete();
          return;
        }
        request.response.write('ok');
        await request.response.close();
      });
      final controller = CancellationController();
      final pending = expectLater(
        http.read('$_url/partial', limit: 4, cancellation: controller.token),
        _cancelled,
      );
      await received.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.cancel();
      await pending.timeout(const Duration(seconds: 2));
      expect((await http.read(_url, limit: 2)).bytes, utf8.encode('ok'));
    },
  );

  test(
    'cancel an oversized chunked transfer without waiting for its end',
    () async {
      server.listen((request) async {
        request.response.bufferOutput = false;
        request.response.headers.chunkedTransferEncoding = true;
        request.response.write('toolong');
        await request.response.flush();
        // Flush the terminator of the first chunk but leave the stream open.
        request.response.write('more');
        await request.response.flush();
      });
      await expectLater(
        http.read(_url, limit: 4).timeout(const Duration(seconds: 2)),
        throwsFormatException,
      );
    },
  );

  test('a redirect may not downgrade to plain HTTP', () async {
    var requests = 0;
    server.listen((req) async {
      requests++;
      await req.response.redirect(Uri.parse('http://example.org/other'));
    });
    await expectLater(http.read(_url, limit: 1), throwsFormatException);
    expect(requests, 1);
  });

  test(
    'cancellation before and during a request leaves the client usable',
    () async {
      final paths = <String>[];
      final started = Completer<void>();
      server.listen((req) async {
        paths.add(req.uri.path);
        if (req.uri.path == '/pending') {
          started.complete();
          return;
        }
        req.response.write('ok');
        await req.response.close();
      });
      final cancelled = CancellationController()..cancel();
      await expectLater(
        http.read('$_url/skip', limit: 2, cancellation: cancelled.token),
        _cancelled,
      );
      final pending = CancellationController();
      final done = expectLater(
        http.read('$_url/pending', limit: 2, cancellation: pending.token),
        _cancelled,
      );
      await started.future;
      pending.cancel();
      await done;
      final result = await http.read('$_url/done', limit: 2);
      expect(utf8.decode(result.bytes), 'ok');
      expect(paths, ['/pending', '/done']);
    },
  );

  test('redirect cycles stop before re-fetching the same URL', () async {
    final paths = <String>[];
    server.listen((req) async {
      final path = req.uri.path;
      paths.add(path);
      await req.response.redirect(
        Uri.parse(path == '/a' ? '/b' : '/a#fragment'),
      );
    });
    await expectLater(http.read('$_url/a', limit: 16), throwsFormatException);
    expect(paths, ['/a', '/b']);
  });

  test(
    'a 303 may change a POST to GET at the same address without forwarding headers or data',
    () async {
      final methods = <String>[];
      server.listen((req) async {
        methods.add(req.method);
        final body = await utf8.decoder.bind(req).join();
        if (req.method == 'POST') {
          expect(body, 'request');
          await req.response.redirect(
            Uri.parse('/same'),
            status: HttpStatus.seeOther,
          );
          return;
        }
        expect(body, isEmpty);
        expect(req.headers.value('referer'), isNull);
        req.response.headers.add('set-cookie', 'session=test');
        req.response.write('ok');
        await req.response.close();
      });
      final result = await http.read(
        '$_url/same',
        limit: 2,
        method: 'POST',
        headers: {'Referer': 'https://example.org/private'},
        data: 'request',
      );
      expect(methods, ['POST', 'GET']);
      expect(result.headers, isNot(contains('set-cookie')));
      expect(utf8.decode(result.bytes), 'ok');
    },
  );

  test(
    'streamed and declared bodies are bounded, including after a failure',
    () async {
      server.listen((req) async {
        if (req.uri.path == '/declared') req.response.contentLength = 6;
        req.response.write('123456');
        await req.response.close();
      });
      for (final path in ['/stream', '/declared']) {
        await expectLater(
          http.read('$_url$path', limit: 5),
          throwsFormatException,
        );
        expect(
          (await http.read('$_url$path', limit: 6)).bytes,
          utf8.encode('123456'),
        );
      }
    },
  );
}
