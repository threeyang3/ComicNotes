import 'dart:async';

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
