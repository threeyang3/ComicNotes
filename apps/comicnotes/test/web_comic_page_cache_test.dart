import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicPageUnavailable;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'support/web_chapter_images.dart';

void main() {
  test('a failed website image can be retried on the same document', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final pixels = img.encodePng(img.Image(width: 12, height: 16));
    var requests = 0;
    server.listen((req) {
      if (++requests == 1) {
        req.response.statusCode = 503;
      } else if (requests == 2) {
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
      await expectLater(doc.readPage(0), throwsA(isA<ComicPageUnavailable>()));
      expect(await doc.readPage(0), orderedEquals(pixels));
      expect(await doc.readPage(0), orderedEquals(pixels));
      expect(requests, 3);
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
