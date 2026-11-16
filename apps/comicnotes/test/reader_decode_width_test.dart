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
      'reader reuses prepared image and resize widths (split=$split)',
      (tester) async {
        cache.clear();
        cache.clearLiveImages();
        cache.loads.clear();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1000, 720);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final document = _OnePageDocument(bytes);
        final preferences = ReaderPreferences(splitWide: split);
        final prepared = await tester.runAsync(
          () => prepareVolumeFirstScreen(
            document,
            page: 0,
            preferences: preferences,
            decodeWidth: readerPageDecodeWidth(1000),
            cancellation: CancellationController().token,
          ),
        );
        final initialKey = await readerImageProvider(
          bytes,
          width: 2048,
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
          tester.view.physicalSize = Size(width, 720);
          await tester.pump();
        }
        expect(cache.loads, [initialKey]);
        expect(document.reads, 1);

        tester.view.physicalSize = const Size(1030, 720);
        await tester.pump();
        await tester.pump();
        final largerKey = await readerImageProvider(
          bytes,
          width: 2112,
        ).obtainKey(ImageConfiguration.empty);
        expect(cache.loads, [initialKey, largerKey]);
        expect(document.reads, 1);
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
    final document = _OnePageDocument(bytes);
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
    expect(base.width, 1600);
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
    expect(tester.renderObject<RenderImage>(image).image!.width, 1600);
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

class _OnePageDocument extends ComicDocument {
  _OnePageDocument(this.bytes);

  final Uint8List bytes;
  int reads = 0;

  @override
  DocumentId get id => const DocumentId('decode-width-fixture');

  @override
  String get fingerprint => id.value;

  @override
  late final pages = [
    ComicPage(
      id: const PageId('page-0'),
      index: 0,
      name: '0.png',
      size: bytes.length,
      locator: SourcePageLocator(
        entryName: '0.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: bytes.length,
        crc32: 0,
      ),
    ),
  ];

  @override
  List<DocumentPage> get documentPages => [
    DocumentPage(
      id: pages.single.id,
      pageIndex: 0,
      sourceName: pages.single.name,
      locator: pages.single.locator,
    ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    reads++;
    return bytes;
  }

  @override
  void close() {}
}
