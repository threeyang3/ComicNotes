import 'dart:typed_data';

import 'package:comicnotes/features/reader/reader_volume_preparation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderImage;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  final cache = _DecodeCountingBinding().imageCache as _DecodeCountingCache;
  final bytes = img.encodePng(img.Image(width: 1400, height: 1000));

  for (final split in [false, true]) {
    testWidgets(
      'reader reuses the preparation decode across nearby viewport widths (split=$split)',
      (tester) async {
        cache.clear();
        cache.clearLiveImages();
        cache.loads.clear();
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(2000, 1440);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final document = _ImageDocument([bytes]);
        final preferences = ReaderPreferences(splitWide: split);
        final prepared = await tester.runAsync(
          () => prepareVolumeFirstScreen(
            document,
            page: 0,
            preferences: preferences,
            viewport: const Size(1000, 720),
            devicePixelRatio: 2,
            cancellation: CancellationController().token,
          ),
        );
        final initialKey = await readerViewportImageProvider(
          bytes,
          readerViewportDecode(
            const Size(1000, 720),
            devicePixelRatio: 2,
            fit: BoxFit.contain,
            splitWide: split,
          ),
        ).obtainKey(ImageConfiguration.empty);
        expect(cache.loads, [initialKey]);

        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: PreparedVolumeDocument(document, prepared!),
              preferences: preferences,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('画面'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('整页预览…'));
        await tester.tap(find.text('整页预览…'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('关闭整页预览'));
        await tester.pumpAndSettle();

        for (var width = 1001.0; width <= 1006; width++) {
          tester.view.physicalSize = Size(width * 2, 1440);
          await tester.pump();
        }
        expect(cache.loads, [initialKey]);
        expect(document.reads, 1);

        tester.view.physicalSize = const Size(2060, 1440);
        await tester.pump();
        await tester.pump();
        final largerKey = await readerViewportImageProvider(
          bytes,
          readerViewportDecode(
            const Size(1030, 720),
            devicePixelRatio: 2,
            fit: BoxFit.contain,
            splitWide: split,
          ),
        ).obtainKey(ImageConfiguration.empty);
        expect(cache.loads, [initialKey, largerKey]);
        expect(document.reads, 1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final spread in [false, true]) {
    testWidgets(
      'only the next reading step is decoded and adopted (spread=$spread)',
      (tester) async {
        cache.clear();
        cache.clearLiveImages();
        cache.loads.clear();
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(2160, 1620);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final document = _ImageDocument([
          for (var page = 0; page < 6; page++)
            img.encodePng(img.Image(width: 120, height: 180)),
        ]);
        final count = spread ? 2 : 1;
        final target = readerViewportDecode(
          Size(1080 / count, 810),
          devicePixelRatio: 2,
          fit: BoxFit.contain,
        );
        Future<Object> key(int page) => readerViewportImageProvider(
          document.images[page],
          target,
        ).obtainKey(ImageConfiguration.empty);
        final nextKeys = [
          for (var page = count; page < count * 2; page++) await key(page),
        ];
        final later = await key(count * 2);
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: document,
              preferences: ReaderPreferences(
                coverAlone: false,
                doublePage: spread,
                turnEffect: 'none',
              ),
            ),
          ),
        );
        await tester.pump();
        final visible = tester.elementList(find.byType(Image)).toList();
        await tester.runAsync(() async {
          for (final element in visible) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pump();
        expect(cache.loads, hasLength(count));
        expect(document.readPages, containsAll([count, count * 2]));
        await tester.pump(const Duration(milliseconds: 241));
        for (
          var attempt = 0;
          attempt < 60 &&
              nextKeys.any((key) => !cache.statusForKey(key).keepAlive);
          attempt++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(
          nextKeys.every((key) => cache.statusForKey(key).keepAlive),
          isTrue,
        );
        expect(cache.loads, hasLength(count * 2));
        expect(cache.containsKey(later), isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump();
        expect(cache.loads, hasLength(count * 2));
        final shown = tester.widgetList<Image>(find.byType(Image));
        final shownKeys = [
          for (final image in shown)
            await image.image.obtainKey(ImageConfiguration.empty),
        ];
        expect(shownKeys, containsAll(nextKeys));
        for (var page = 0; page < count * 2; page++) {
          expect(
            document.readPages.where((read) => read == page),
            hasLength(1),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('settled zoom sharpens the visible page without rereading it', (
    tester,
  ) async {
    cache.clear();
    cache.clearLiveImages();
    cache.loads.clear();
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(1600, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final bytes = img.encodePng(img.Image(width: 2400, height: 2200));
    final document = _ImageDocument([bytes]);
    final pages = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(document: document, onPageChanged: pages.add),
      ),
    );
    await tester.pump();
    final image = find.byWidgetPredicate((widget) {
      if (widget is! Image || widget.image is! ResizeImage) return false;
      final source = (widget.image as ResizeImage).imageProvider;
      return source is MemoryImage && identical(source.bytes, bytes);
    });
    final original = tester.widget<Image>(image).image;
    final context = tester.element(image);
    await tester.runAsync(() => precacheImage(original, context));
    await tester.pump();
    final base = tester.renderObject<RenderImage>(image).image!;
    expect(base.width, 1256);
    expect(base.height, 1152);
    final demand = find.byType(InteractiveViewer);

    for (var step = 0; step < 4; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.equal);
      await tester.pump(const Duration(milliseconds: 25));
      expect(tester.renderObject<RenderImage>(image).image!.width, base.width);
    }
    expect(
      tester
          .widget<InteractiveViewer>(demand)
          .transformationController!
          .value
          .getMaxScaleOnAxis(),
      closeTo(2.4414, .001),
    );
    expect(cache.loads, hasLength(1));
    await tester.pump(const Duration(milliseconds: 170));
    expect(cache.loads, hasLength(2));
    final detailKey = cache.loads.last;

    for (var attempt = 0; attempt < 100; attempt++) {
      final shown = tester.renderObject<RenderImage>(image).image;
      expect(shown, isNotNull);
      if (shown!.width == 2400) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(tester.renderObject<RenderImage>(image).image!.width, 2400);
    expect(document.reads, 1);
    expect(pages, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    expect(tester.renderObject<RenderImage>(image).image!.width, base.width);
    expect(cache.containsKey(detailKey), isFalse);
    expect(document.reads, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _DecodeCountingBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  ImageCache createImageCache() => _DecodeCountingCache();
}

class _DecodeCountingCache extends ImageCache {
  final loads = <Object>[];

  @override
  ImageStreamCompleter? putIfAbsent(
    Object key,
    ImageStreamCompleter Function() loader, {
    ImageErrorListener? onError,
  }) {
    return super.putIfAbsent(key, () {
      loads.add(key);
      return loader();
    }, onError: onError);
  }
}

class _ImageDocument extends ComicDocument {
  _ImageDocument(this.images);

  final List<Uint8List> images;
  final readPages = <int>[];
  int get reads => readPages.length;

  @override
  DocumentId get id => const DocumentId('decode-width-fixture');

  @override
  String get fingerprint => id.value;

  @override
  late final pages = [
    for (final (index, bytes) in images.indexed)
      ComicPage(
        id: PageId('page-$index'),
        index: index,
        name: '$index.png',
        size: bytes.length,
        locator: SourcePageLocator(
          entryName: '$index.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: bytes.length,
          crc32: 0,
        ),
      ),
  ];

  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    return images[index];
  }

  @override
  void close() {}
}
