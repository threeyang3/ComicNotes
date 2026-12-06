import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'support/web_chapter_images.dart';

void main() {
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
