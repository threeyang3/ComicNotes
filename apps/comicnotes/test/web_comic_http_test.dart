import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_chapter_images.dart';

const _url = 'https://example.org';
final _cancelled = throwsA(
  isA<SourceException>().having(
    (e) => e.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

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
