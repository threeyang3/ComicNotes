import 'dart:math' as math;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets(
    'secondary click exports either physical page in an RTL spread',
    (tester) async {
      final calls = _recordExports();
      final fixture = await _mount(tester, rtl: true, initialPage: 1);
      final left = tester.getCenter(_pageImage(fixture.book, 2));
      final right = tester.getCenter(_pageImage(fixture.book, 1));
      expect(left.dx, lessThan(right.dx));

      await _rightClick(tester, const Offset(12, 370));
      expect(find.text('导出此页图片…'), findsNothing);
      expect(calls, isEmpty);

      await _rightClick(tester, left);
      final leftImage = await _choosePageExport(tester, calls, 1);
      expect((leftImage.width, leftImage.height), (100, 140));
      _expectColor(leftImage, .5, .5, 2);
      expect((calls.first.arguments as Map)['filename'], endsWith('第 3 页.png'));

      await _rightClick(tester, right);
      final original = await _choosePageExport(tester, calls, 2);
      expect((original.width, original.height), (100, 220));
      _expectColor(original, .5, .5, 1);
      expect((calls.last.arguments as Map)['filename'], endsWith('第 2 页.png'));
      expect(fixture.notes, isEmpty);
      expect(tester.getCenter(_pageImage(fixture.book, 1)), right);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'clicking a split rotated half exports the full oriented source',
    (tester) async {
      final calls = _recordExports();
      await _mount(
        tester,
        rtl: true,
        initialPage: 2,
        settle: false,
        preferences: const ReaderPreferences(
          splitWide: true,
          direction: 'rightToLeft',
        ),
        pageRotations: {
          const PageId('page-2'): const ReaderPageRotation(
            quarterTurns: 1,
            sourceAspectRatio: 100 / 140,
          ),
        },
      );
      final painted = find.byWidgetPredicate(
        (widget) =>
            widget is CustomPaint &&
            widget.painter?.runtimeType.toString() == '_SplitHalfPainter',
      );
      for (var i = 0; i < 100 && painted.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(painted, findsOneWidget);
      await _rightClick(tester, tester.getCenter(painted));
      final exported = await _choosePageExport(tester, calls, 1);
      expect((exported.width, exported.height), (140, 100));
      _expectColor(exported, .5, .5, 2);
      expect((calls.first.arguments as Map)['filename'], endsWith('第 3 页.png'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'continuous reader uses the clicked page instead of the centered page',
    (tester) async {
      final calls = _recordExports();
      final fixture = await _mount(
        tester,
        rtl: false,
        initialPage: 0,
        preferences: const ReaderPreferences(layout: 'continuous'),
      );
      final list = tester.widget<ListView>(find.byType(ListView));
      list.controller!.jumpTo(1080);
      await tester.pumpAndSettle();
      await _primePageImages(tester);
      final viewport = tester.getRect(
        find.byKey(const ValueKey('reader-trackpad')),
      );
      final first = tester
          .getRect(_pageImage(fixture.book, 0))
          .intersect(viewport);
      final second = tester
          .getRect(_pageImage(fixture.book, 1))
          .intersect(viewport);
      expect(first.isEmpty, isFalse);
      expect(second.contains(viewport.center), isTrue);

      await _rightClick(
        tester,
        Offset(first.center.dx, (first.bottom + second.top) / 2),
      );
      expect(find.text('导出此页图片…'), findsNothing);
      await _rightClick(tester, first.center.translate(0, 30));
      final exported = await _choosePageExport(tester, calls, 1);
      _expectColor(exported, .5, .5, 0);
      expect((calls.first.arguments as Map)['filename'], endsWith('第 1 页.png'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'page note and bookmark use clicked spread pages; open draft blocks menu',
    (tester) async {
      final fixture = await _mount(tester, rtl: true, initialPage: 1);
      await _rightClick(tester, tester.getCenter(_pageImage(fixture.book, 1)));
      await tester.tap(find.text('整页笔记'));
      await tester.pumpAndSettle();
      expect(fixture.notes.single.kind, AnnotationKind.pageNote);
      expect(fixture.notes.single.pageId, fixture.book.pageAt(1).id);
      expect(fixture.notes.single.spread, isNull);

      await _rightClick(tester, tester.getCenter(_pageImage(fixture.book, 2)));
      expect(find.text('导出此页图片…'), findsNothing);
      await tester.tap(find.text('保存测试笔记'));
      await tester.pumpAndSettle();

      await _rightClick(tester, tester.getCenter(_pageImage(fixture.book, 2)));
      await tester.tap(find.text('页面书签'));
      await tester.pumpAndSettle();
      expect(fixture.saved, hasLength(2));
      expect(fixture.saved.last.kind, AnnotationKind.bookmark);
      expect(fixture.saved.last.pageId, fixture.book.pageAt(2).id);
      expect(fixture.saved.last.spread, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final rtl in [false, true]) {
    testWidgets('full spread saves one note in visual order (RTL: $rtl)', (
      tester,
    ) async {
      final fixture = await _mount(tester, rtl: rtl, initialPage: 1);
      await _choose(tester, '双页整页笔记');
      await _waitForEditor(tester);

      final note = fixture.notes.single;
      final spread = note.spread!;
      final leftPage = rtl ? 2 : 1;
      final rightPage = rtl ? 1 : 2;
      expect(note.kind, AnnotationKind.pageNote);
      expect(note.pageIndex, 1);
      expect(note.region, isNull);
      expect(spread.left.pageId, fixture.book.pageAt(leftPage).id);
      expect(spread.right.pageId, fixture.book.pageAt(rightPage).id);
      expect(spread.left.region, NormalizedRect(0, 0, 1, 1));
      expect(spread.right.region, NormalizedRect(0, 0, 1, 1));
      final png = img.decodePng(fixture.images[note.id]!)!;
      _expectColor(png, .2, .5, leftPage);
      _expectColor(png, .8, .5, rightPage);

      await tester.tap(find.text('保存测试笔记'));
      await tester.pumpAndSettle();
      expect(fixture.saved, [note]);
      expect(fixture.images, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('spanning a zoomed spread crops each physical page', (
    tester,
  ) async {
    final fixture = await _mount(
      tester,
      rtl: true,
      initialPage: 1,
      pageRotations: {
        const PageId('page-2'): const ReaderPageRotation(
          quarterTurns: 2,
          sourceAspectRatio: 100 / 140,
        ),
      },
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pumpAndSettle();
    await _choose(tester, '画面笔记');

    final left = tester.getRect(_pageImage(fixture.book, 2));
    final right = tester.getRect(_pageImage(fixture.book, 1));
    final top = math.min(left.top, right.top) + 12;
    final bottom = math.min(left.bottom, right.bottom) - 14;
    final from = Offset(left.center.dx, top);
    final to = Offset(right.center.dx, bottom);
    await _select(tester, from, to);
    await _waitForEditor(tester);

    final note = fixture.notes.single;
    final spread = note.spread!;
    expect(note.kind, AnnotationKind.region);
    expect(note.region, spread.right.region);
    expect(spread.left.quarterTurns, 2);
    expect(spread.left.region.left, closeTo(0, .002));
    expect(spread.left.region.right, closeTo(.5, .002));
    expect(spread.right.region.left, closeTo(0, .002));
    expect(spread.right.region.right, closeTo(.5, .002));
    expect(
      spread.left.region.top,
      closeTo((1 - (bottom - left.top) / left.height).clamp(0, 1), .002),
    );
    expect(
      spread.right.region.top,
      closeTo(((top - right.top) / right.height).clamp(0, 1), .002),
    );
    final png = img.decodePng(fixture.images[note.id]!)!;
    _expectColor(png, .2, .6, 2);
    _expectColor(png, .8, .6, 1);
    expect((png.width / png.height), closeTo(spread.aspectRatio!, .02));

    await tester.tap(find.text('取消测试笔记'));
    await tester.pumpAndSettle();
    expect(fixture.images, isEmpty);
    await _choose(tester, '画面笔记');
    final single = tester.getRect(_pageImage(fixture.book, 2));
    await _select(tester, single.topLeft + const Offset(12, 18), single.center);
    await _waitForEditor(tester);
    expect(fixture.notes.last.pageId, fixture.book.pageAt(2).id);
    expect(fixture.notes.last.spread, isNull);
    expect(fixture.images, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cover and unpaired last page offer ordinary page notes', (
    tester,
  ) async {
    final fixture = await _mount(tester, rtl: false, initialPage: 0);
    for (final pageIndex in [0, 3]) {
      if (pageIndex > 0) {
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('添加笔记'));
      await tester.pumpAndSettle();
      expect(find.text('双页整页笔记'), findsNothing);
      await tester.tap(find.text('整页笔记'));
      await tester.pumpAndSettle();
      expect(fixture.notes.last.pageIndex, pageIndex);
      expect(fixture.notes.last.kind, AnnotationKind.pageNote);
      expect(fixture.notes.last.spread, isNull);
      expect(fixture.images, isEmpty);
      await tester.tap(find.text('取消测试笔记'));
      await tester.pumpAndSettle();
    }
  });

  test('regenerates oriented crops using both saved placements', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final left = img.Image(width: 48, height: 36);
    for (final pixel in left) {
      pixel
        ..r = pixel.y < 18 ? 255 : 0
        ..g = pixel.y < 18 ? 0 : 255;
    }
    final right = img.Image(width: 24, height: 48);
    img.fill(right, color: img.ColorRgb8(0, 0, 255));
    final png = await encodeReaderSpreadCapture(
      [img.encodePng(left), img.encodePng(right)],
      AnnotationSpreadCapture(
        left: AnnotationSpreadPage(
          pageId: const PageId('left'),
          pageIndex: 0,
          region: NormalizedRect(0, 0, 1, 1),
          quarterTurns: 1,
          placement: NormalizedRect(0, 0, .6, 1),
        ),
        right: AnnotationSpreadPage(
          pageId: const PageId('right'),
          pageIndex: 1,
          region: NormalizedRect(0, 0, 1, .5),
          placement: NormalizedRect(.6, .25, 1, .75),
        ),
        aspectRatio: 1.25,
      ),
    );
    final image = img.decodePng(png)!;
    expect((image.width, image.height), (60, 48));
    _expectColor(image, .15, .5, 2);
    _expectColor(image, .45, .5, 1);
    _expectColor(image, .8, .5, 3);
    final padding = image.getPixel(50, 4);
    expect((padding.r, padding.g, padding.b), (255, 255, 255));
  });
}

Future<_CaptureFixture> _mount(
  WidgetTester tester, {
  required bool rtl,
  required int initialPage,
  bool settle = true,
  ReaderPreferences? preferences,
  Map<PageId, ReaderPageRotation> pageRotations = const {},
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 720);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final fixture = _CaptureFixture();
  await tester.pumpWidget(
    MaterialApp(
      home: ComicReaderScreen(
        document: fixture.book,
        initialPage: initialPage,
        pageRotations: pageRotations,
        preferences:
            preferences ??
            ReaderPreferences(
              doublePage: true,
              coverAlone: true,
              direction: rtl ? 'rightToLeft' : 'leftToRight',
            ),
        createAnnotation: fixture.create,
        onSaveAnnotation: (note) async => fixture.saved.add(note),
        createSpreadAnnotation: fixture.create,
        onSpreadImageCaptured: (id, bytes) {
          if (bytes == null) {
            fixture.images.remove(id);
          } else {
            fixture.images[id] = bytes;
          }
        },
        annotationEditorBuilder: (context, note, onCancel, onSaved) => Column(
          children: [
            TextButton(
              onPressed: () {
                fixture.saved.add(note);
                onSaved(note);
              },
              child: const Text('保存测试笔记'),
            ),
            TextButton(onPressed: onCancel, child: const Text('取消测试笔记')),
          ],
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
    await _primePageImages(tester);
  } else {
    await tester.pump();
  }
  return fixture;
}

Future<void> _primePageImages(WidgetTester tester) async {
  for (final element in tester.elementList(find.byType(Image))) {
    await tester.runAsync(
      () => precacheImage((element.widget as Image).image, element),
    );
  }
  await tester.pumpAndSettle();
}

Finder _pageImage(_Book book, int page) => find.byWidgetPredicate((widget) {
  if (widget is! Image) return false;
  final provider = widget.image;
  final memory = provider is ResizeImage ? provider.imageProvider : provider;
  return memory is MemoryImage && identical(memory.bytes, book.bytes[page]);
});

Future<void> _rightClick(WidgetTester tester, Offset point) async {
  await tester.tapAt(
    point,
    buttons: kSecondaryButton,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pumpAndSettle();
}

List<MethodCall> _recordExports() {
  const channel = MethodChannel('comicnotes/reader-share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    calls.add(call);
    return calls.length == 1;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return calls;
}

Future<img.Image> _choosePageExport(
  WidgetTester tester,
  List<MethodCall> calls,
  int expected,
) async {
  await tester.tap(find.text('导出此页图片…'));
  for (var i = 0; i < 100 && calls.length < expected; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pumpAndSettle();
  expect(calls, hasLength(expected));
  expect(calls.last.method, 'exportPageImage');
  final args = calls.last.arguments as Map;
  return img.decodePng(args['png'] as Uint8List)!;
}

Future<void> _choose(WidgetTester tester, String title) async {
  await tester.tap(find.byTooltip('添加笔记'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, Offset from, Offset to) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await gesture.moveTo(Offset.lerp(from, to, .3)!);
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Future<void> _waitForEditor(WidgetTester tester) async {
  final editor = find.text('保存测试笔记');
  for (var attempt = 0; attempt < 100 && editor.evaluate().isEmpty; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(editor, findsOneWidget);
}

void _expectColor(img.Image png, double x, double y, int page) {
  final color = png.getPixel((png.width * x).floor(), (png.height * y).floor());
  expect(
    (color.r, color.g, color.b),
    switch (page) {
      1 => (255, 0, 0),
      2 => (0, 255, 0),
      _ => (0, 0, 255),
    },
  );
}

class _CaptureFixture {
  final book = _Book();
  final notes = <Annotation>[];
  final saved = <Annotation>[];
  final images = <AnnotationId, Uint8List>{};

  Annotation create(
    int pageIndex,
    PageId pageId,
    NormalizedRect? region,
    AnnotationKind kind, [
    AnnotationSpreadCapture? spread,
  ]) {
    final now = DateTime.utc(2026);
    final note = Annotation(
      id: 'note-${notes.length}',
      documentId: book.id,
      pageId: pageId,
      pageIndex: pageIndex,
      kind: kind,
      body: '',
      region: region,
      spread: spread,
      createdAt: now,
      updatedAt: now,
    );
    notes.add(note);
    return note;
  }
}

class _Book implements ComicDocument {
  final bytes = [
    for (final (height, color) in [
      (140, img.ColorRgb8(0, 0, 255)),
      (220, img.ColorRgb8(255, 0, 0)),
      (140, img.ColorRgb8(0, 255, 0)),
      (140, img.ColorRgb8(0, 0, 255)),
    ])
      img.encodePng(
        img.fill(img.Image(width: 100, height: height), color: color),
      ),
  ];

  @override
  DocumentId get id => const DocumentId('spread-capture-fixture');

  @override
  String get fingerprint => 'fixture';

  @override
  List<ComicPage> get pages => List.generate(bytes.length, pageAt);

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
  int get pageCount => bytes.length;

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
