import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  for (final rtl in [false, true]) {
    testWidgets(
      'rotated portrait becomes a standalone spread and ordered halves (${rtl ? 'RTL' : 'LTR'})',
      (tester) async {
        _viewport(tester);
        final document = _RotationDocument([0, 1, 2]);
        final changes = <(PageId, ReaderPageRotation?)>[];
        final captures = <NormalizedRect>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: document,
              preferences: ReaderPreferences(
                doublePage: true,
                coverAlone: false,
                direction: rtl ? 'rightToLeft' : 'leftToRight',
              ),
              onPageRotationChanged: (page, rotation) =>
                  changes.add((page, rotation)),
              onRegionCreated: (_, _, region) async {
                captures.add(region);
                return null;
              },
            ),
          ),
        );
        await _settle(tester, document);
        expect(find.text('1-2 / 3'), findsOneWidget);
        await _rotate(tester, document, '向右旋转 90°');
        expect(find.text('1 / 3'), findsOneWidget);
        expect(changes.single.$1, const PageId('stable-0'));
        expect(changes.single.$2!.quarterTurns, 1);
        expect(changes.single.$2!.sourceAspectRatio, .5);
        expect(document.reads.where((page) => page == 0), hasLength(1));
        expect(_image(document.bytes.first), findsOneWidget);
        await tester.tap(find.byTooltip('下一页'));
        await _settle(tester, document);
        expect(find.text('2-3 / 3'), findsOneWidget);
        await tester.tap(find.byTooltip('上一页'));
        await _settle(tester, document);
        expect(find.text('1 / 3'), findsOneWidget);

        await _layout(tester, document, '单页');
        await _layout(tester, document, '宽页分半阅读');
        expect(find.text('1a / 3'), findsOneWidget);
        await tester.tap(find.byTooltip('选择区域添加批注'));
        await tester.pumpAndSettle();
        tester
            .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).first)
            .onRegionCreated!(NormalizedRect(.2, .1, .6, .4));
        await tester.pumpAndSettle();
        final captured = captures.single;
        expect(captured.left, closeTo(.1, 1e-6));
        expect(captured.right, closeTo(.4, 1e-6));
        expect(captured.top, closeTo(rtl ? .2 : .7, 1e-6));
        expect(captured.bottom, closeTo(rtl ? .4 : .9, 1e-6));
        await tester.tap(find.byTooltip('下一页'));
        await _settle(tester, document);
        expect(find.text('1b / 3'), findsOneWidget);
        await tester.tap(find.byTooltip('下一页'));
        await _settle(tester, document);
        expect(find.text('2 / 3'), findsOneWidget);
        await tester.tap(find.byTooltip('上一页'));
        await _settle(tester, document);
        expect(find.text('1b / 3'), findsOneWidget);
        await _rotate(tester, document, '恢复原始方向');
        expect(find.text('1 / 3'), findsOneWidget);
        expect(changes.last, (const PageId('stable-0'), null));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'rotated highlights and drag captures keep original annotation coordinates',
    (tester) async {
      _viewport(tester);
      final document = _RotationDocument([0]);
      final now = DateTime.utc(2026);
      final region = NormalizedRect(.1, .2, .4, .6);
      final annotation = Annotation(
        id: 'rotated-source',
        documentId: document.id,
        pageId: const PageId('stable-0'),
        kind: AnnotationKind.region,
        body: '',
        region: region,
        createdAt: now,
        updatedAt: now,
      );
      final captured = <NormalizedRect>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            annotations: [annotation],
            sourceAnnotation: annotation,
            pageRotations: {
              const PageId('stable-0'): const ReaderPageRotation(
                quarterTurns: 1,
                sourceAspectRatio: .5,
              ),
            },
            onRegionCreated: (_, _, region) async {
              captured.add(region);
              return null;
            },
          ),
        ),
      );
      await _settle(tester, document);
      final canvas = find.byType(AnnotationCanvas).first;
      final displayed = tester.widget<AnnotationCanvas>(canvas).regions.single;
      expect(displayed, NormalizedRect(.4, .1, .8, .4));
      final bounds = tester.getRect(canvas);
      final highlight = tester.getRect(
        find.byKey(const ValueKey('source-region-highlight')),
      );
      expect(highlight.left, closeTo(bounds.left + bounds.width * .4, 1));
      expect(highlight.top, closeTo(bounds.top + bounds.height * .1, 1));
      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      await tester.dragFrom(
        bounds.topLeft + Offset(bounds.width * .2, bounds.height * .2),
        Offset(bounds.width * .3, bounds.height * .3),
      );
      await tester.pumpAndSettle();
      expect(captured, hasLength(1));
      // The drag starts after Flutter's touch slop; the source axes must still
      // be swapped and the vertical source coordinate reversed.
      expect(captured.single.left, closeTo(.2, .06));
      expect(captured.single.right, closeTo(.5, .06));
      expect(captured.single.top, closeTo(.5, .06));
      expect(captured.single.bottom, closeTo(.8, .06));
      expect(annotation.region, region);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'restored rotation follows stable page identity after pages reorder',
    (tester) async {
      _viewport(tester);
      final rotations = <PageId, ReaderPageRotation>{};
      final original = _RotationDocument([0, 1]);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: original,
            initialPage: 1,
            onPageRotationChanged: (page, value) {
              if (value != null) rotations[page] = value;
            },
          ),
        ),
      );
      await _settle(tester, original);
      await _rotate(tester, original, '向左旋转 90°');
      expect(rotations.keys, [const PageId('stable-1')]);
      await tester.pumpWidget(const SizedBox());
      final reordered = _RotationDocument([1, 0]);
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: reordered,
            preferences: const ReaderPreferences(
              doublePage: true,
              coverAlone: false,
            ),
            pageRotations: rotations,
          ),
        ),
      );
      await _settle(tester, reordered);
      expect(find.text('1 / 2'), findsOneWidget);
      final rotated = tester.widget<RotatedBox>(
        find
            .ancestor(
              of: _image(reordered.bytes.first),
              matching: find.byType(RotatedBox),
            )
            .first,
      );
      expect(rotated.quarterTurns, 3);
      await tester.tap(find.byTooltip('下一页'));
      await _settle(tester, reordered);
      expect(find.text('2 / 2'), findsOneWidget);
      final unchanged = tester.widget<RotatedBox>(
        find
            .ancestor(
              of: _image(reordered.bytes.last),
              matching: find.byType(RotatedBox),
            )
            .first,
      );
      expect(unchanged.quarterTurns, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'continuous rotation stays finite and keyboard rotation restores the page',
    (tester) async {
      _viewport(tester);
      final document = _RotationDocument([0]);
      final changes = <ReaderPageRotation?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: const ReaderPreferences(layout: 'continuous'),
            onPageRotationChanged: (_, value) => changes.add(value),
          ),
        ),
      );
      await _settle(tester, document);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester, document);
      final canvasSize = tester.getSize(find.byType(AnnotationCanvas).first);
      expect(canvasSize.width / canvasSize.height, closeTo(2, .01));
      expect(changes.single!.quarterTurns, 1);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await _settle(tester, document);
      expect(changes.last, isNull);
      expect(find.text('1 / 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'preview and copied pixels use the chosen page orientation',
    (tester) async {
      _viewport(tester);
      const clipboard = MethodChannel('comicnotes/image-clipboard');
      final copied = Completer<Uint8List>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(clipboard, (call) async {
        copied.complete((call.arguments as Map)['png'] as Uint8List);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(clipboard, null));
      final document = _RotationDocument([0]);
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: document)),
      );
      await _settle(tester, document);
      await _rotate(tester, document, '向右旋转 90°');
      await _selectMenu(tester, '分享', '仅放大查看');
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('reader-full-page-preview'));
      expect(
        tester
            .widget<RotatedBox>(
              find.descendant(of: preview, matching: find.byType(RotatedBox)),
            )
            .quarterTurns,
        1,
      );
      await tester.tap(find.byTooltip('关闭整页预览'));
      await tester.pumpAndSettle();
      await _selectMenu(tester, '分享', '复制漫画图片');
      for (var attempt = 0; attempt < 100 && !copied.isCompleted; attempt++) {
        await tester.pump(const Duration(milliseconds: 16));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(copied.isCompleted, isTrue);
      final png = await copied.future;
      await tester.pumpAndSettle();
      final image = img.decodePng(png)!;
      expect((image.width, image.height), (800, 400));
      expect(image.getPixel(100, 200).b, 255);
      expect(image.getPixel(700, 200).r, 255);
      expect(document.reads, [0]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder _image(Uint8List bytes) => find.byWidgetPredicate((widget) {
  if (widget is! Image) return false;
  final provider = widget.image;
  final source = provider is ResizeImage ? provider.imageProvider : provider;
  return source is MemoryImage && identical(source.bytes, bytes);
});

Future<void> _settle(WidgetTester tester, _RotationDocument document) async {
  await tester.pump();
  final context = tester.element(find.byType(ComicReaderScreen));
  await tester.runAsync(() async {
    for (final bytes in document.bytes) {
      for (final width in [
        readerPageDecodeWidth(1000),
        readerPageDecodeWidth(1000) ~/ 2,
      ]) {
        await precacheImage(readerImageProvider(bytes, width: width), context);
      }
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _rotate(
  WidgetTester tester,
  _RotationDocument document,
  String label,
) async {
  await _selectMenu(tester, '旋转当前页', label);
  await _settle(tester, document);
}

Future<void> _selectMenu(
  WidgetTester tester,
  String tooltip,
  String label,
) async {
  final context = tester.element(find.byType(ComicReaderScreen));
  if (Theme.of(context).platform == TargetPlatform.macOS) {
    const channel = MethodChannel('comicnotes/context-menu');
    final messenger = tester.binding.defaultBinaryMessenger;
    var selected = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'show');
      final items = (call.arguments as Map)['items'] as List;
      final item = items.cast<Map>().singleWhere(
        (item) => item['label'] == label,
      );
      expect(item['enabled'], isTrue);
      selected = true;
      return item['id'];
    });
    try {
      await tester.tap(find.byTooltip(tooltip));
      await tester.pumpAndSettle();
      expect(selected, isTrue);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
    }
    return;
  }
  await tester.tap(find.byTooltip(tooltip));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
}

Future<void> _layout(
  WidgetTester tester,
  _RotationDocument document,
  String label,
) async {
  await tester.tap(find.byTooltip('阅读布局'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await _settle(tester, document);
}

class _RotationDocument implements ComicDocument {
  _RotationDocument(List<int> order)
    : bytes = [for (final value in order) _pageBytes(value)],
      pages = [
        for (var index = 0; index < order.length; index++)
          ComicPage(
            id: PageId('stable-${order[index]}'),
            index: index,
            name: 'page-${order[index]}.png',
            size: 1,
            locator: SourcePageLocator(
              entryName: 'page-${order[index]}.png',
              entryOccurrence: 0,
              archiveOrder: index,
              uncompressedSize: 1,
              crc32: order[index],
            ),
          ),
      ];

  static Uint8List _pageBytes(int index) {
    final image = img.Image(width: 400, height: 800);
    img.fillRect(
      image,
      x1: 0,
      y1: 0,
      x2: 399,
      y2: 399,
      color: img.ColorRgb8(255, index, 0),
    );
    img.fillRect(
      image,
      x1: 0,
      y1: 400,
      x2: 399,
      y2: 799,
      color: img.ColorRgb8(0, index, 255),
    );
    return Uint8List.fromList(img.encodePng(image));
  }

  final List<Uint8List> bytes;
  final List<int> reads = [];
  @override
  final List<ComicPage> pages;
  @override
  DocumentId get id => const DocumentId('rotation-document');
  @override
  String get fingerprint => 'rotation-fixture';
  @override
  int get pageCount => pages.length;
  @override
  ComicPage pageAt(int index) => pages[index];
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
    reads.add(index);
    return bytes[index];
  }

  @override
  void close() {}
}
