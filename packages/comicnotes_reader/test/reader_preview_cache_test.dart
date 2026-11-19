import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:comicnotes_reader/src/reader_preview_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Future<void> _flush() => Future<void>.delayed(Duration.zero);

ui.Image _image(int width, int height) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xFF112233), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(width, height);
  picture.dispose();
  return image;
}

void main() {
  test(
    'slow previews and read-ahead leave a slot for the next visible page',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      var active = 0, peak = 0;
      final pages = ReaderPageCache(
        pageCount: 100,
        ahead: 1,
        behind: 0,
        readPage: (page) async {
          reads.add(page);
          active++;
          if (active > peak) peak = active;
          try {
            return await (pending[page] = Completer<Uint8List>()).future;
          } finally {
            active--;
          }
        },
      );
      final previews = ReaderPreviewCache(
        pages: pages,
        decode: (_) async => _image(24, 36),
      );
      addTearDown(() {
        previews.dispose();
        pages.dispose();
      });
      pages.focus([0]);
      pending[0]!.complete(Uint8List.fromList([0]));
      await _flush();
      expect(reads, [0, 1]);
      final old = previews.request(20);
      final latest = previews.request(30);
      pages.focus([50]);
      final visible = pages.request(50);
      pages.setReadAheadPaused(true);
      expect(reads, [0, 1, 20, 50]);
      expect(peak, 3);
      // Both background reads stay blocked while the actual page completes.
      pending[50]!.complete(Uint8List.fromList([50]));
      expect(await visible.future, [50]);
      visible.dispose();
      old.dispose();
      latest.dispose();
      await expectLater(old.future, throwsStateError);
      await expectLater(latest.future, throwsStateError);
      pending[1]!.complete(Uint8List.fromList([1]));
      pending[20]!.complete(Uint8List.fromList([20]));
      await _flush();
      expect(reads, [0, 1, 20, 50]);
      expect(peak, 3);
      expect(pages.cachedPages, 2); // Original and current visible pages only.
    },
  );

  test(
    'a foreground consumer promotes a queued preview and survives its release',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final pages = ReaderPageCache(
        pageCount: 100,
        ahead: 1,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      final previews = ReaderPreviewCache(
        pages: pages,
        decode: (_) async => _image(24, 36),
      );
      addTearDown(() {
        previews.dispose();
        pages.dispose();
      });
      pages.focus([0]);
      pending[0]!.complete(Uint8List.fromList([0]));
      await _flush();
      final old = previews.request(20);
      final preview = previews.request(30);
      expect(reads, [0, 1, 20]);
      final foreground = pages.request(30);
      expect(reads, [0, 1, 20, 30]);
      preview.dispose();
      await expectLater(preview.future, throwsStateError);
      pending[30]!.complete(Uint8List.fromList([30]));
      expect(await foreground.future, [30]);
      foreground.dispose();
      expect(await pages.get(30), [30]);
      old.dispose();
      await expectLater(old.future, throwsStateError);
      pending[1]!.complete(Uint8List.fromList([1]));
      pending[20]!.complete(Uint8List.fromList([20]));
      await _flush();
      expect(reads.where((page) => page == 30), [30]);
      expect(previews.cachedImages, 0);
    },
  );

  test(
    'preview hits reuse a bounded image independently of encoded pages',
    () async {
      final reads = <int>[];
      var decodes = 0;
      final pages = ReaderPageCache(
        pageCount: 100,
        maxPages: 0,
        ahead: 0,
        behind: 0,
        readPage: (page) async {
          reads.add(page);
          return Uint8List.fromList([page]);
        },
      );
      final previews = ReaderPreviewCache(
        pages: pages,
        maxImages: 3,
        maxBytes: 2 * 24 * 36 * 4,
        decode: (_) async {
          decodes++;
          return _image(24, 36);
        },
      );
      addTearDown(() {
        previews.dispose();
        pages.dispose();
      });
      for (final page in [20, 21]) {
        (await previews.request(page).future).dispose();
      }
      expect(pages.cachedPages, 0);
      expect(previews.cachedImages, 2);
      final cached = previews.cached(20)!;
      expect([cached.width, cached.height], [24, 36]);
      cached.dispose();
      (await previews.request(22).future).dispose();
      expect(previews.cachedImages, 2);
      expect(previews.cachedBytes, 2 * 24 * 36 * 4);
      expect(previews.cached(21), isNull);
      (await previews.request(20).future).dispose();
      expect(reads, [20, 21, 22]);
      expect(decodes, 3);

      final mounted = previews.cached(20)!;
      previews.clear();
      expect(previews.cachedBytes, 0);
      expect(previews.cachedImages, 0);
      expect(mounted.width, 24);
      mounted.dispose();
    },
  );

  test(
    'new target starts beside a slow old preview and skips stale decoding',
    () async {
      final reads = <int>[];
      final decoded = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final pages = ReaderPageCache(
        pageCount: 100,
        ahead: 0,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      final previews = ReaderPreviewCache(
        pages: pages,
        decode: (bytes) async {
          decoded.add(bytes.first);
          return _image(24, 36);
        },
      );
      addTearDown(() {
        previews.dispose();
        pages.dispose();
      });
      final first = previews.request(20);
      first.dispose();
      final current = previews.request(80);
      expect(reads, [20, 80]);
      await expectLater(first.future, throwsStateError);
      pending[80]!.complete(Uint8List.fromList([80]));
      (await current.future).dispose();
      pending[20]!.complete(Uint8List.fromList([20]));
      await _flush();
      expect(decoded, [80]);
      expect(previews.cached(20), isNull);
      expect(previews.cachedImages, 1);
    },
  );

  test(
    'queued previews release promptly and never displace visible priority',
    () async {
      final reads = <int>[];
      final pending = <int, Completer<Uint8List>>{};
      final pages = ReaderPageCache(
        pageCount: 100,
        maxConcurrentReads: 1,
        ahead: 0,
        behind: 0,
        readPage: (page) {
          reads.add(page);
          return (pending[page] = Completer<Uint8List>()).future;
        },
      );
      final previews = ReaderPreviewCache(
        pages: pages,
        decode: (_) async => _image(24, 36),
      );
      addTearDown(() {
        previews.dispose();
        pages.dispose();
      });
      final shared = pages.request(20);
      final old = previews.request(20);
      old.dispose();
      final skipped = previews.request(30);
      final latest = previews.request(80);
      skipped.dispose();
      pages.focus([5]);
      await _flush();
      pending[20]!.complete(Uint8List.fromList([20]));
      expect(await shared.future, [20]);
      shared.dispose();
      await _flush();
      expect(reads, [20, 5]);
      pending[5]!.complete(Uint8List.fromList([5]));
      await _flush();
      expect(reads, [20, 5, 80]);
      previews.dispose();
      await expectLater(latest.future, throwsStateError);
      pending[80]!.complete(Uint8List.fromList([80]));
      await _flush();
      expect(previews.cachedBytes, 0);
    },
  );

  test(
    'preview decoder bounds wide and tall source scans without upscaling',
    () async {
      for (final (width, height) in [
        (1200, 1800),
        (1200, 40),
        (40, 4096),
        (4, 2),
      ]) {
        final bytes = img.encodePng(img.Image(width: width, height: height));
        final image = await decodeReaderPreview(bytes);
        try {
          expect(image.width, lessThanOrEqualTo(280));
          expect(image.height, lessThanOrEqualTo(360));
          expect(image.width, lessThanOrEqualTo(width));
          expect(image.height, lessThanOrEqualTo(height));
          expect(image.width * image.height * 4, lessThanOrEqualTo(403200));
        } finally {
          image.dispose();
        }
      }
    },
  );
}
