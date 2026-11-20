import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_reader/src/reader_image.dart';
import 'package:comicnotes_reader/src/reader_page_cache.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  test('evicted pages do not accumulate tracking records during a book', () {
    final scope = ReaderImageScope();
    addTearDown(scope.dispose);
    final bytes = Uint8List.fromList([1, 2, 3]);
    for (var page = 0; page < 2000; page++) {
      scope.image(bytes, width: 2048);
      scope.image(bytes, width: 280);
      expect(scope.trackedPages, 1);
      scope.evict(bytes, width: 280);
      expect(scope.trackedPages, 1);
      scope.evict(bytes);
      expect(scope.trackedPages, 0);
    }
  });

  test(
    'memory trim can register the same bytes again for final eviction',
    () async {
      final bytes = img.encodePng(img.Image(width: 24, height: 36));
      final scope = ReaderImageScope();
      addTearDown(scope.dispose);
      final provider = scope.image(bytes, width: 2048);
      final key = await provider.obtainKey(ImageConfiguration.empty);
      (await _decode(provider)).dispose();
      expect(imageCache.containsKey(key), isTrue);
      scope.clear();
      expect(imageCache.containsKey(key), isFalse);
      expect(scope.trackedPages, 0);

      (await _decode(scope.image(bytes, width: 2048))).dispose();
      expect(imageCache.containsKey(key), isTrue);
      expect(scope.trackedPages, 1);
      scope.dispose();
      expect(imageCache.containsKey(key), isFalse);
      expect(scope.trackedPages, 0);
    },
  );

  test(
    'memory trim retains an active decoder instead of decoding twice',
    () async {
      final bytes = img.encodePng(img.Image(width: 24, height: 36));
      final scope = ReaderImageScope();
      addTearDown(scope.dispose);
      final provider = scope.image(bytes, width: 2048);
      final first = provider.resolve(ImageConfiguration.empty);
      final ready = Completer<void>();
      final listener = ImageStreamListener((info, _) {
        info.dispose();
        if (!ready.isCompleted) ready.complete();
      });
      first.addListener(listener);
      try {
        await ready.future;
        scope.clear();
        final next = scope
            .image(bytes, width: 2048)
            .resolve(ImageConfiguration.empty);
        expect(next.completer, same(first.completer));
      } finally {
        first.removeListener(listener);
      }
    },
  );

  test(
    'very tall scans decode within a surface limit and preserve aspect',
    () async {
      final bytes = img.encodePng(img.Image(width: 64, height: 20000));
      final info = await _decode(readerImageProvider(bytes, width: 2048));
      try {
        expect(info.image.height, lessThanOrEqualTo(8192));
        expect(
          info.image.width / info.image.height,
          closeTo(64 / 20000, 1 / info.image.height),
        );
        expect(
          info.image.width * info.image.height,
          lessThanOrEqualTo(12 * 1024 * 1024),
        );
      } finally {
        info.dispose();
      }
    },
  );

  for (final tall in [true, false]) {
    test(
      'one-pixel ${tall ? 'tall' : 'wide'} page decodes without zero size',
      () async {
        final bytes = img.encodePng(
          img.Image(width: tall ? 1 : 20000, height: tall ? 20000 : 1),
        );
        final provider = readerImageProvider(bytes, width: 2048);
        final info = await _decode(provider);
        try {
          expect([
            info.image.width,
            info.image.height,
          ], tall ? [1, provider.height] : [provider.width, 1]);
        } finally {
          info.dispose();
        }
      },
    );
  }

  test(
    'reader fit keeps the ordinary ResizeImage key and dimensions',
    () async {
      final bytes = img.encodePng(img.Image(width: 97, height: 131));
      final provider = readerImageProvider(bytes, width: 64);
      final ordinary = ResizeImage(
        MemoryImage(bytes),
        width: provider.width,
        height: provider.height,
        policy: ResizeImagePolicy.fit,
      );
      final key = await provider.obtainKey(ImageConfiguration.empty);
      expect(await ordinary.obtainKey(ImageConfiguration.empty), key);
      final first = await _decode(provider);
      imageCache.evict(key);
      final second = await _decode(ordinary);
      try {
        expect(
          [first.image.width, first.image.height],
          [second.image.width, second.image.height],
        );
      } finally {
        first.dispose();
        second.dispose();
      }
    },
  );

  test(
    'landscape iPad fits a portrait page to the physical viewport',
    () async {
      final bytes = img.encodePng(img.Image(width: 1200, height: 1800));
      final recipe = readerViewportDecode(
        const Size(1080, 810),
        devicePixelRatio: 2,
        fit: BoxFit.contain,
      );
      final provider = readerViewportImageProvider(bytes, recipe);
      final info = await _decode(provider);
      try {
        expect([info.image.width, info.image.height], [1066, 1600]);
        expect(info.image.width * info.image.height, lessThan(1080 * 1620));
      } finally {
        info.dispose();
      }
      final rotated = await _decode(
        readerViewportImageProvider(
          bytes,
          readerViewportDecode(
            const Size(720, 500),
            devicePixelRatio: 2,
            fit: BoxFit.fitWidth,
            rotated: true,
            cropWidth: .75,
          ),
        ),
      );
      try {
        // The full source is at native resolution once its 90° crop fits.
        expect([rotated.image.width, rotated.image.height], [1200, 1800]);
      } finally {
        rotated.dispose();
      }
    },
  );

  test(
    'large square scans are bounded without stretching small images',
    () async {
      final bytes = img.encodePng(img.Image(width: 4096, height: 4096));
      final info = await _decode(readerImageProvider(bytes, width: 4096));
      try {
        expect(info.image.width, info.image.height);
        expect(
          info.image.width * info.image.height,
          lessThanOrEqualTo(12 * 1024 * 1024),
        );
      } finally {
        info.dispose();
      }
      final small = img.encodePng(img.Image(width: 24, height: 36));
      final smallInfo = await _decode(readerImageProvider(small, width: 4096));
      try {
        expect([smallInfo.image.width, smallInfo.image.height], [24, 36]);
      } finally {
        smallInfo.dispose();
      }
    },
  );

  test(
    'detail decodes account for the height budget of portrait pages',
    () async {
      final bytes = img.encodePng(img.Image(width: 2400, height: 4000));
      final base = readerImageProvider(bytes, width: 4096);
      final coarse = await _decode(base);
      try {
        expect(coarse.image.width, lessThan(2400));
        final width = readerDetailDecodeWidth(
          3800,
          image: coarse.image,
          current: base,
        );
        expect(width, isNotNull);
        final provider = readerImageProvider(bytes, width: width!);
        final detailed = await _decode(provider);
        try {
          expect([detailed.image.width, detailed.image.height], [2400, 4000]);
          expect(
            readerDetailDecodeWidth(
              6000,
              image: detailed.image,
              current: provider,
            ),
            isNull,
          );
        } finally {
          detailed.dispose();
        }
      } finally {
        coarse.dispose();
      }
    },
  );

  test(
    'releasing a preview keeps the full page variant and allows later reuse',
    () async {
      final bytes = img.encodePng(img.Image(width: 24, height: 36));
      final scope = ReaderImageScope();
      addTearDown(scope.dispose);
      final page = scope.image(bytes, width: 2048);
      final preview = scope.image(bytes, width: 280);
      (await _decode(page)).dispose();
      (await _decode(preview)).dispose();
      final pageKey = await page.obtainKey(ImageConfiguration.empty);
      final previewKey = await preview.obtainKey(ImageConfiguration.empty);
      scope.evict(bytes, width: 280);
      expect(imageCache.containsKey(previewKey), isFalse);
      expect(imageCache.containsKey(pageKey), isTrue);
      (await _decode(scope.image(bytes, width: 280))).dispose();
      expect(imageCache.containsKey(previewKey), isTrue);
      scope.dispose();
      expect(imageCache.containsKey(previewKey), isFalse);
      expect(imageCache.containsKey(pageKey), isFalse);
    },
  );

  test(
    'page eviction and reader close release its decoded variants only',
    () async {
      final pages = [
        img.encodePng(img.Image(width: 24, height: 36)),
        img.encodePng(img.Image(width: 30, height: 45)),
      ];
      final unrelated = readerImageProvider(
        img.encodePng(img.Image(width: 8, height: 12)),
        width: 64,
      );
      (await _decode(unrelated)).dispose();
      final unrelatedKey = await unrelated.obtainKey(ImageConfiguration.empty);
      final scope = ReaderImageScope();
      final bytes = ReaderPageCache(
        readPage: (page) async => pages[page],
        pageCount: 2,
        maxPages: 1,
        onEvicted: scope.evict,
      );
      addTearDown(() {
        bytes.dispose();
        scope.dispose();
      });
      final first = await bytes.get(0);
      final firstProvider = scope.image(first, width: 1024);
      final resizedProvider = scope.image(first, width: 2048);
      (await _decode(firstProvider)).dispose();
      (await _decode(resizedProvider)).dispose();
      final firstKey = await firstProvider.obtainKey(ImageConfiguration.empty);
      final resizedKey = await resizedProvider.obtainKey(
        ImageConfiguration.empty,
      );
      expect(imageCache.containsKey(firstKey), isTrue);
      expect(imageCache.containsKey(resizedKey), isTrue);

      final second = await bytes.get(1);
      expect(imageCache.containsKey(firstKey), isFalse);
      expect(imageCache.containsKey(resizedKey), isFalse);
      expect(imageCache.containsKey(unrelatedKey), isTrue);
      final lastProvider = scope.image(second, width: 1024);
      (await _decode(lastProvider)).dispose();
      final lastKey = await lastProvider.obtainKey(ImageConfiguration.empty);
      expect(imageCache.containsKey(lastKey), isTrue);
      bytes.dispose();
      scope.dispose();
      expect(imageCache.containsKey(lastKey), isFalse);
      expect(imageCache.containsKey(unrelatedKey), isTrue);
    },
  );
}

Future<ImageInfo> _decode(ImageProvider provider) async {
  final result = Completer<ImageInfo>();
  final stream = provider.resolve(ImageConfiguration.empty);
  final listener = ImageStreamListener(
    (info, _) => result.complete(info),
    onError: (Object error, StackTrace? stack) =>
        result.completeError(error, stack),
  );
  stream.addListener(listener);
  try {
    return await result.future;
  } finally {
    stream.removeListener(listener);
  }
}
