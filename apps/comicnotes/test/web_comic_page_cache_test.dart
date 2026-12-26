import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicPageUnavailable;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'support/web_chapter_images.dart';

class _Manifest extends Fake implements WebSourceSession {
  final urls = List.generate(
    1000,
    (i) => 'https://example.org/book/$i.jpg?token=test',
  );

  @override
  Map get metadata => {'key': 'site'};

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    expect(method, 'chapter');
    return urls;
  }
}

class _WeakTransport extends Fake implements WebComicHttp {
  _WeakTransport(this.failure, {this.responseHeaders = const {}});
  final Object failure;
  final Map<String, String> responseHeaders;
  final pixels = img.encodePng(img.Image(width: 12, height: 16));
  final addresses = <String>[];
  final firstAttempts = <bool>[];

  @override
  Future<WebComicResponse> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
    bool firstImageAttempt = false,
  }) async {
    cancellation?.throwIfCancelled();
    expectSync(method, 'GET');
    addresses.add(address);
    firstAttempts.add(firstImageAttempt);
    if (addresses.length == 1) {
      if (failure case final int status) {
        return (status: status, bytes: pixels, headers: responseHeaders);
      }
      throw failure;
    }
    return (status: 200, bytes: pixels, headers: const <String, String>{});
  }
}

void main() {
  testWidgets(
    'a stalled website index cannot hold the opening image for 180 ms',
    (tester) async {
      final lease = Completer<void Function()>();
      final root = Directory.systemTemp.createTempSync('manjian-web-index-');
      addTearDown(() => root.deleteSync(recursive: true));
      final cache = PersistentRangeCache(root, acquire: () => lease.future);
      final http = _WeakTransport(200);
      final doc = WebComicDocument.website(
        'website:test',
        'comic',
        'episode',
        ['https://example.org/page'],
        chapterHttp: http,
        pageCache: cache,
      );
      try {
        final loading = doc.readPage(0);
        await tester.pump(const Duration(milliseconds: 32));
        expect(http.addresses, isEmpty);
        await tester.pump(const Duration(milliseconds: 32));
        expect(http.addresses, hasLength(1));
        expect(await loading, orderedEquals(http.pixels));
        // Cleanup can finish or fail after the online pixels are visible.
        lease.completeError(StateError('cleanup in progress'));
        await tester.pump();
        expect(await doc.readPage(0), orderedEquals(http.pixels));
        expect(http.addresses, hasLength(1));
      } finally {
        doc.close();
      }
    },
  );

  test(
    'transient failures retry just the shared GET, not discovery or the whole chapter',
    () async {
      for (final failure in <Object>[
        const SocketException('Connection reset by peer'),
        const HttpException('Connection closed while receiving data'),
        TimeoutException('stalled'),
        408,
        500,
        502,
        503,
        504,
      ]) {
        final http = _WeakTransport(failure);
        var resolutions = 0;
        final doc = WebComicDocument.website(
          'website:test',
          'comic',
          'episode',
          ['https://example.org/start.png'],
          chapterHttp: http,
          publishedCount: 2,
          resolve: (_, _) async {
            resolutions++;
            return 'https://example.org/page.png';
          },
        );
        try {
          final pair = await Future.wait([doc.readPage(1), doc.readPage(1)]);
          expect(pair.first, orderedEquals(http.pixels));
          expect(pair.last, same(pair.first));
          expect(resolutions, 1);
          expect(http.firstAttempts, [true, false]);
          expect(
            http.addresses,
            List.filled(2, 'https://example.org/page.png'),
          );
        } finally {
          doc.close();
        }
      }
    },
  );

  test(
    'access denials, rate limits and server-directed waits never retry',
    () async {
      for (final failure in <Object>[
        400,
        401,
        403,
        404,
        429,
        503,
        const SocketException(
          'Denied',
          osError: OSError('Permission denied', 13),
        ),
        const HandshakeException('Bad certificate'),
        const FormatException('Unsupported image'),
      ]) {
        final http = _WeakTransport(
          failure,
          responseHeaders: failure == 503
              ? {HttpHeaders.retryAfterHeader: '15'}
              : {},
        );
        final doc = WebComicDocument.website(
          'website:test',
          'comic',
          'episode',
          ['https://example.org/1'],
          chapterHttp: http,
        );
        try {
          await expectLater(
            doc.readPage(0),
            throwsA(isA<ComicPageUnavailable>()),
          );
          expect(http.addresses, hasLength(1), reason: '$failure');
        } finally {
          doc.close();
        }
      }
    },
  );

  test(
    'cancelling a pending retry frees the page for foreground work',
    () async {
      final http = _WeakTransport(502);
      final doc = WebComicDocument.website('website:test', 'comic', 'episode', [
        'https://example.org/slow',
        'https://example.org/current',
      ], chapterHttp: http);
      addTearDown(doc.close);
      final owner = CancellationController();
      final loading = expectLater(
        doc.cancellablePageRead(0, owner.token),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(await doc.readPage(1), http.pixels);
      owner.cancel();
      await loading;
      await Future<void>.delayed(const Duration(milliseconds: 275));
      expect(http.addresses, [
        'https://example.org/slow',
        'https://example.org/current',
      ]);
    },
  );

  test(
    'long manifests retain progress, page IDs and exporting order',
    () async {
      final session = _Manifest();
      final original = WebComicDocument(session, 'work', 'part', session.urls);
      addTearDown(original.close);
      final chapter = await WebComicDocument.openSourceChapter(
        session,
        'work',
        'part',
      );
      addTearDown(chapter.close);
      expect(chapter.fingerprint, original.fingerprint);
      final resumed = chapter.pageAt(850);
      expect(resumed.id, original.pageAt(850).id);
      expect(chapter.pages[850], same(resumed));
      expect(chapter.documentPages[850].id, resumed.id);
      expect(() => chapter.pageAt(1000), throwsRangeError);
    },
  );

  for (final cancel in [false, true]) {
    test(
      cancel
          ? 'stopping the reader detaches from a stalled cache lease'
          : 'a stalled cache lease cannot block the first page',
      () async {
        final root = await Directory.systemTemp.createTemp('manjian-page-');
        addTearDown(() => root.delete(recursive: true));
        final started = Completer<void>();
        final gate = Completer<void>();
        final released = Completer<void>();
        final cache = PersistentRangeCache(
          root,
          acquire: () async {
            started.complete();
            await gate.future;
            return () => released.complete();
          },
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final pixels = img.encodePng(img.Image(width: 12, height: 16));
        var requests = 0;
        server.listen((request) async {
          requests++;
          request.response.add(pixels);
          await request.response.close();
        });
        await HttpOverrides.runWithHttpOverrides(() async {
          final doc = WebComicDocument.website(
            'website:test',
            'comic',
            'episode',
            ['https://test.mangafunb.fun/page'],
            pageCache: cache,
          );
          try {
            final pending = doc.readPage(0).timeout(const Duration(seconds: 3));
            await started.future;
            if (cancel) {
              doc.stopPendingReads();
              await expectLater(pending, throwsStateError);
              expect(requests, 0);
            } else {
              expect(await pending, orderedEquals(pixels));
              expect(requests, 1);
            }
          } finally {
            doc.close();
            gate.complete();
            await released.future;
          }
        }, ChapterImageFixture(server.port));
      },
    );
  }

  test(
    'a delayed local hit can replace an already started network read',
    () async {
      final root = await Directory.systemTemp.createTemp('manjian-page-');
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pixels = img.encodePng(img.Image(width: 12, height: 16));
      final stalled = Completer<void>();
      var requests = 0;
      server.listen((request) async {
        if (++requests == 2) {
          stalled.complete();
          return;
        }
        request.response.add(pixels);
        await request.response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        for (final slow in [false, true]) {
          final released = Completer<void>();
          final cache = PersistentRangeCache(
            root,
            acquire: () async {
              if (slow) await stalled.future;
              return () => released.complete();
            },
          );
          final doc = WebComicDocument.website(
            'website:test',
            'comic',
            'episode',
            ['https://test.mangafunb.fun/page'],
            pageCache: cache,
          );
          try {
            final read = doc.readPage(0).timeout(const Duration(seconds: 4));
            expect(await read, orderedEquals(pixels));
          } finally {
            doc.close();
            if (slow && !stalled.isCompleted) stalled.complete();
            await released.future;
          }
        }
        expect(requests, 2);
      }, ChapterImageFixture(server.port));
    },
  );

  test(
    'a truncated HTTP body is retried once and only complete pixels are cached',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'manjian-truncated-page-',
      );
      addTearDown(() => root.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pixels = img.encodePng(img.Image(width: 24, height: 48));
      var requests = 0;
      server.listen((req) async {
        if (++requests == 1) {
          final socket = await req.response.detachSocket(writeHeaders: false);
          try {
            socket.write(
              'HTTP/1.1 200 OK\r\nContent-Length: ${pixels.length}\r\nConnection: close\r\n\r\n',
            );
            socket.add(pixels.sublist(0, pixels.length ~/ 2));
            await socket.flush();
          } finally {
            socket.destroy();
          }
          return;
        }
        req.response.add(pixels);
        await req.response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        for (var visit = 0; visit < 2; visit++) {
          final drained = Completer<void>();
          final cache = PersistentRangeCache(
            root,
            acquire: () async =>
                () => drained.complete(),
          );
          final doc = WebComicDocument.website(
            'website:test',
            'comic',
            'episode',
            ['https://test.mangafunb.fun/1.png'],
            pageCache: cache,
          );
          try {
            expect(await doc.readPage(0), orderedEquals(pixels));
            expect(requests, 2);
          } finally {
            doc.close();
            await drained.future;
          }
        }
      }, ChapterImageFixture(server.port));
    },
  );

  test('a cancelled caller does not stop a shared page download', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pixels = img.encodePng(img.Image(width: 12, height: 16));
    final started = Completer<HttpResponse>();
    var requests = 0;
    server.listen((request) {
      requests++;
      started.complete(request.response);
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      final doc = WebComicDocument.website('website:test', 'comic', 'episode', [
        'https://test.mangafunb.fun/page',
      ]);
      addTearDown(doc.close);
      final controller = CancellationController();
      final stopped = expectLater(
        doc.cancellablePageRead(0, controller.token),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      final another = doc.readPage(0);
      final response = await started.future;
      controller.cancel();
      await stopped;
      response.add(pixels);
      await response.close();
      expect(await another, orderedEquals(pixels));
      expect(requests, 1);
    }, ChapterImageFixture(server.port));
  });

  test('a failed website image can be retried on the same document', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pixels = img.encodePng(img.Image(width: 12, height: 16));
    var requests = 0;
    server.listen((req) {
      if (++requests <= 2) {
        req.response.statusCode = 503;
      } else if (requests == 3) {
        req.response.write('<html>Unavailable</html>');
      } else {
        req.response.add(pixels);
      }
      unawaited(req.response.close());
    });
    await HttpOverrides.runWithHttpOverrides(() async {
      final doc = WebComicDocument.website('website:test', 'comic', 'episode', [
        'https://test.mangafunb.fun/page',
      ]);
      addTearDown(doc.close);
      await expectLater(
        doc.readPage(0),
        throwsA(
          isA<ComicPageUnavailable>().having(
            (e) => e.message,
            'reason',
            contains('HTTP 503'),
          ),
        ),
      );
      expect(requests, 2);
      await expectLater(doc.readPage(0), throwsA(isA<ComicPageUnavailable>()));
      expect(requests, 3);
      expect(await doc.readPage(0), orderedEquals(pixels));
      expect(await doc.readPage(0), orderedEquals(pixels));
      expect(requests, 4);
    }, ChapterImageFixture(server.port));
  });

  test(
    'closing and reopening reads cached original pixels; a changed URL refetches',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'manjian-web-page-cache-',
      );
      addTearDown(() => root.delete(recursive: true));
      final directory = Directory('${root.path}/pages');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pixels = img.encodePng(img.Image(width: 32, height: 48));
      var requests = 0;
      server.listen((r) {
        requests++;
        r.response.add(pixels);
        unawaited(r.response.close());
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        Future<void> visit(String path) async {
          final drained = Completer<void>();
          final cache = PersistentRangeCache(
            directory,
            acquire: () async =>
                () => drained.complete(),
          );
          final doc = WebComicDocument.website(
            'website:test',
            'comic',
            'episode',
            ['https://test.mangafunb.fun/$path'],
            pageCache: cache,
          );
          try {
            final both = await Future.wait([doc.readPage(0), doc.readPage(0)]);
            expect(both.first, orderedEquals(pixels));
            expect(both.last, same(both.first));
          } finally {
            doc.close();
          }
          await drained.future;
        }

        await visit('1.png');
        expect(requests, 1);
        await visit('1.png');
        expect(requests, 1);
        await visit('1.png?v=2');
        expect(requests, 2);
      }, ChapterImageFixture(server.port));
    },
  );
}
