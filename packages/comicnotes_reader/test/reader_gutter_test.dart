import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_gutter.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('detects the inner margins in their rotated physical order', () {
    final pixels = _pixels(100, 140, (x, y) => x >= 94 || x < 4);
    final plain = ReaderGutterDetector(pixels, 100, 140, 0);
    final reverse = ReaderGutterDetector(pixels, 100, 140, 2);
    expect(plain.innerMargin(fromLeft: false), .06);
    expect(plain.innerMargin(fromLeft: true), .04);
    expect(reverse.innerMargin(fromLeft: false), .04);
    expect(reverse.innerMargin(fromLeft: true), .06);

    final rotated = ReaderGutterDetector(
      _pixels(140, 100, (x, y) => y >= 95),
      140,
      100,
      1,
    );
    expect(rotated.innerMargin(fromLeft: true), .05);
    expect(rotated.innerMargin(fromLeft: false), 0);
  });

  test('requires a narrow full-height seam bounded by artwork', () {
    ReaderGutterBounds? center(bool Function(int, int) white) =>
        ReaderGutterDetector(
          _pixels(200, 130, white),
          200,
          130,
          0,
        ).centerBand();

    expect(center((x, y) => x >= 93 && x < 105)?.toJson(), [.465, .525]);
    expect(center((x, y) => x >= 100 && x < 105 && y != 12), isNull);
    expect(center((x, y) => x > 65 && x < 140), isNull);
    expect(center((x, y) => true), isNull);
    expect(center((x, y) => x >= 10 && x < 20), isNull);
    expect(
      ReaderGutterDetector(
        _pixels(100, 140, (x, y) => true),
        100,
        140,
        0,
      ).innerMargin(fromLeft: false),
      0,
    );
  });

  test('packs retained slices and maps marks back to original coordinates', () {
    final projection = ReaderPageCrop.removing(
      const ReaderGutterBounds(.4, .6),
    );
    expect(projection.width, closeTo(.8, .0001));
    expect(projection.displayX(.2), closeTo(.25, .0001));
    expect(projection.displayX(.8), closeTo(.75, .0001));
    expect(projection.sourceX(.5), closeTo(.6, .0001));
    expect(projection.sourceX(.5, preferRight: false), closeTo(.4, .0001));
    expect(projection.sourceX(.75), closeTo(.8, .0001));
    final selected = projection.sourceRegion(NormalizedRect(.25, .1, .75, .6));
    expect(selected.left, closeTo(.2, .0001));
    expect(selected.right, closeTo(.8, .0001));
    expect(projection.displayRegion(NormalizedRect(.45, .1, .55, .6)), isNull);
    const gap = ReaderGutterBounds(.46, .57);
    final left = ReaderPageCrop.removing(gap, end: .5);
    final right = ReaderPageCrop.removing(gap, start: .5);
    expect(left.sourceX(1), .46);
    expect(right.sourceX(0), .57);
  });

  testWidgets('auto trims paired physical inner edges and off restores them', (
    tester,
  ) async {
    final book = _Book([
      // RTL puts the first page on the right.
      _png(100, 140, (x) => x < 7),
      _png(100, 140, (x) => x >= 94),
    ]);
    final modes = <ReaderGutterMode>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          preferences: const ReaderPreferences(
            doublePage: true,
            coverAlone: false,
            direction: 'rightToLeft',
            gutterMode: ReaderGutterMode.automatic,
          ),
          onPreferencesChanged: (prefs) => modes.add(prefs.gutterMode),
        ),
      ),
    );

    await _waitFor(tester, () => _paints().length == 2);
    final crops = _paints().map((painter) => painter.crop).toList();
    expect(crops[0].end, closeTo(.94, .011));
    expect(crops[1].start, closeTo(.07, .011));

    await _openGutter(tester, ReaderGutterMode.automatic);
    await tester.tap(find.text('关闭'));
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(modes, [ReaderGutterMode.off]);
    expect(_paints(), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('auto joins a baked-in seam during continuous reading', (
    tester,
  ) async {
    final book = _Book([_png(200, 140, (x) => x >= 94 && x < 106)]);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          preferences: const ReaderPreferences(
            layout: 'continuous',
            gutterMode: ReaderGutterMode.automatic,
          ),
        ),
      ),
    );
    await _waitFor(tester, () => _paints().length == 1);
    final band = _paints().single.crop.gutter!;
    expect(band.left, closeTo(.47, .006));
    expect(band.right, closeTo(.53, .006));
    final canvas = find.byType(AnnotationCanvas);
    final canvasSize = tester.getRect(canvas).size;
    final imageSize = tester.getRect(_paintedPage).size;
    expect(canvasSize.width, closeTo(imageSize.width, .001));
    expect(canvasSize.height, closeTo(imageSize.height, .001));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (layout, kind) in [
    ('horizontal', AnnotationKind.pageNote),
    ('continuous', AnnotationKind.region),
  ]) {
    testWidgets('reveals a mark behind the gutter temporarily in $layout', (
      tester,
    ) async {
      final book = _Book([_png(200, 140, (x) => x >= 94 && x < 106)]);
      final page = book.pageAt(0).id;
      final selection = kind == AnnotationKind.region;
      final now = DateTime.utc(2026);
      final note = Annotation(
        id: 'hidden-mark',
        documentId: book.id,
        pageId: page,
        kind: kind,
        title: '缝中的批注',
        body: '',
        point: selection ? null : const NormalizedPoint(.5, .4),
        region: selection ? NormalizedRect(.47, .3, .53, .5) : null,
        createdAt: now,
        updatedAt: now,
      );
      final marks = {
        jsonEncode([
          [page.value, 0],
        ]): const ReaderGutterBounds(
          .4,
          .6,
        ),
      };
      var updates = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: book,
            annotations: [note],
            preferences: ReaderPreferences(
              layout: layout,
              gutterMode: ReaderGutterMode.manual,
              annotationDisplay: ReaderAnnotationDisplay.hidden,
            ),
            gutterMarks: marks,
            onGutterMarkChanged: (_, _) => updates++,
          ),
        ),
      );
      await _waitFor(tester, () => _paints().length == 1);
      final initialCrop = _paints().single.crop;
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(note.title));
      await tester.pumpAndSettle();

      final highlight = find.byKey(
        ValueKey(
          selection ? 'source-region-highlight' : 'source-point-highlight',
        ),
      );
      await _waitFor(tester, () => highlight.evaluate().length == 1);
      expect(_paints(), isEmpty);
      expect(tester.getSize(highlight).isEmpty, isFalse);
      await tester.pump(const Duration(seconds: 5));
      await _waitFor(tester, () => _paints().length == 1);
      expect(_paints().single.crop, initialCrop);
      expect(highlight, findsNothing);
      expect(updates, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'marks a wide source with reversible preview and preserves note anchors',
    (tester) async {
      final book = _Book([_png(200, 140, (x) => x >= 94 && x < 106)]);
      final marks = <String, ReaderGutterBounds>{};
      final regions = <NormalizedRect>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: book,
            onRegionCreated: (index, pageId, region) async {
              regions.add(region);
              return null;
            },
            onGutterMarkChanged: (key, bounds) {
              if (bounds == null) {
                marks.remove(key);
              } else {
                marks[key] = bounds;
              }
            },
          ),
        ),
      );
      await _waitFor(
        tester,
        () => tester
            .elementList(find.byType(Image))
            .any((element) => (element.widget as Image).image is ResizeImage),
      );
      for (final element in tester.elementList(find.byType(Image))) {
        final image = element.widget as Image;
        if (image.image is ResizeImage) {
          await tester.runAsync(() => precacheImage(image.image, element));
        }
      }
      await tester.pumpAndSettle();

      await _openGutter(tester, ReaderGutterMode.off);
      await tester.tap(find.text('手动标注'));
      await tester.pumpAndSettle();
      final preview = find.byKey(const ValueKey('reader-gutter-preview'));
      expect(preview, findsOneWidget);
      final previewBounds = tester.getRect(preview);
      await tester.dragFrom(
        previewBounds.center.translate(-1, 0),
        const Offset(-42, 0),
      );
      await tester.pumpAndSettle();
      await tester.dragFrom(
        previewBounds.center.translate(1, 0),
        const Offset(42, 0),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('预览去缝'));
      await tester.tap(find.text('预览去缝'));
      await tester.pumpAndSettle();
      expect(find.text('查看标线'), findsOneWidget);
      await tester.tap(find.text('应用'));
      await _waitFor(tester, () => _paints().length == 1);
      await tester.pumpAndSettle();
      expect(marks, hasLength(1));
      final crop = _paints().single.crop;
      expect(crop.gutter!.left, lessThan(.48));
      expect(crop.gutter!.right, greaterThan(.52));

      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      final canvas = find.byType(AnnotationCanvas);
      expect(tester.widget<AnnotationCanvas>(canvas).enabled, isTrue);
      final page = tester.getRect(canvas);
      expect(page, tester.getRect(_paintedPage));
      final start = Offset(
        page.left + page.width * .70,
        page.top + page.height * .35,
      );
      final end = Offset(
        page.left + page.width * .93,
        page.top + page.height * .70,
      );
      await tester.dragFrom(start, end - start, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      final region = regions.single;
      expect(region.right, closeTo(crop.sourceX(.93), .02));
      expect(region.left, greaterThan(.70));

      await _openGutter(tester, ReaderGutterMode.manual);
      await tester.ensureVisible(find.text('清除标注'));
      await tester.tap(find.text('清除标注'));
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(marks, isEmpty);
      expect(_paints(), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _openGutter(WidgetTester tester, ReaderGutterMode mode) async {
  await tester.tap(find.byTooltip('阅读'));
  await tester.pumpAndSettle();
  final item = find.text('跨页白缝…');
  await tester.ensureVisible(item);
  expect(
    find.descendant(
      of: find.byKey(const ValueKey('reader-reading-panel')),
      matching: find.text(mode.label),
    ),
    findsOneWidget,
  );
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Finder get _paintedPage => find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is ReaderCropPainter,
);

List<ReaderCropPainter> _paints() => [
  for (final element in _paintedPage.evaluate())
    (element.widget as CustomPaint).painter! as ReaderCropPainter,
];

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(condition(), isTrue);
}

ByteData _pixels(int width, int height, bool Function(int, int) white) {
  final pixels = ByteData(width * height * 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      pixels.setUint32(
        (y * width + x) * 4,
        white(x, y) ? 0xffffffff : 0x152849ff,
      );
    }
  }
  return pixels;
}

Uint8List _png(int width, int height, bool Function(int) white) {
  final image = img.Image(width: width, height: height);
  for (final pixel in image) {
    if (white(pixel.x)) {
      pixel.setRgb(255, 255, 255);
    } else {
      pixel.setRgb(21, 40, 73);
    }
  }
  return img.encodePng(image);
}

class _Book implements ComicDocument {
  _Book(this.bytes);

  final List<Uint8List> bytes;

  @override
  DocumentId get id => const DocumentId('reader-gutter-test');

  @override
  String get fingerprint => 'fixture';

  @override
  int get pageCount => bytes.length;

  @override
  List<ComicPage> get pages => List.generate(pageCount, pageAt);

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
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('page-$index'),
    index: index,
    name: '$index.png',
    size: bytes[index].lengthInBytes,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes[index].lengthInBytes,
      crc32: 0,
    ),
  );

  @override
  Future<Uint8List> readPage(int index) async => bytes[index];

  @override
  void close() {}
}
