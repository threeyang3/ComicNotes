import 'dart:typed_data';

import 'package:comicnotes/features/reader/reader_volume_preparation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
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
        final initialKey = await ResizeImage(
          MemoryImage(bytes),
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
        await tester.tap(find.byTooltip('分享'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('仅放大查看'));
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
        final largerKey = await ResizeImage(
          MemoryImage(bytes),
          width: 2112,
        ).obtainKey(ImageConfiguration.empty);
        expect(cache.loads, [initialKey, largerKey]);
        expect(document.reads, 1);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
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
