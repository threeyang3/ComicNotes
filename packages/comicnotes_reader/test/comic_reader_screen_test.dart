import 'dart:async';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final rtl in [false, true]) {
    testWidgets(
      'trackpad turns once, respects direction and ignores pinch ($rtl)',
      (tester) async {
        await _setViewport(tester);
        final pages = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _TestDocument(4),
              onPageChanged: pages.add,
              preferences: ReaderPreferences(
                direction: rtl ? 'rightToLeft' : 'leftToRight',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final position = tester.getCenter(
          find.byKey(const ValueKey('reader-trackpad')),
        );
        var pointer = 10;
        Future<void> gesture(double distance, {double scale = 1}) async {
          pointer++;
          tester.binding.handlePointerEvent(
            PointerPanZoomStartEvent(pointer: pointer, position: position),
          );
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: position,
              pan: const Offset(2, 0),
              panDelta: const Offset(2, 0),
            ),
          );
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerPanZoomUpdateEvent(
              pointer: pointer,
              position: position,
              pan: Offset(distance, 0),
              panDelta: Offset(distance, 0),
              scale: scale,
            ),
          );
          await tester.pump();
          tester.binding.handlePointerEvent(
            PointerPanZoomEndEvent(pointer: pointer, position: position),
          );
          await tester.pumpAndSettle();
        }

        await gesture(rtl ? 20 : -20);
        expect(pages, isEmpty);
        await gesture(rtl ? 600 : -600);
        expect(pages, [1]);
        await gesture(rtl ? 200 : -200, scale: 1.5);
        expect(pages, [1]);
        await gesture(rtl ? 200 : -200);
        expect(pages, [1], reason: 'Panning a zoomed page must not turn it');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'native tools update direction and brightness without closing or losing double-page mode',
    (tester) async {
      await _setViewport(tester);
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final closed = Completer<String?>();
      final updates = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        updates.add(call);
        if (call.method == 'show') return closed.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      ReaderPreferences? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(8),
            preferences: const ReaderPreferences(doublePage: true),
            onPreferencesChanged: (value) => saved = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读工具'));
      await tester.pump();
      expect(updates.single.method, 'show');
      Future<void> send(String id, Object value) async {
        final done = Completer<void>();
        // ignore: deprecated_member_use
        messenger.handlePlatformMessage(
          'comicnotes/panel',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('action', {'id': id, 'value': value}),
          ),
          (_) => done.complete(),
        );
        await tester.pump();
        await done.future;
      }

      await send('preset', 'manga');
      expect(saved!.direction, 'rightToLeft');
      expect(saved!.doublePage, isTrue);
      await send('brightness', .55);
      expect(saved!.brightness, .55);
      expect(updates.where((c) => c.method == 'show').length, 1);
      expect(updates.where((c) => c.method == 'update').length, 2);
      closed.complete(null);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('pair correction advances one page and then continues paired', (
    tester,
  ) async {
    await _setViewport(tester);
    ReaderPreferences? saved;
    final positions = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _TestDocument(8),
          initialPage: 1,
          preferences: const ReaderPreferences(
            doublePage: true,
            direction: 'rightToLeft',
          ),
          onPreferencesChanged: (value) => saved = value,
          onPageChanged: positions.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 8'), findsOneWidget);
    await _choose(tester, '双页配对后移一页');
    expect(find.text('3-4 / 8'), findsOneWidget);
    expect(positions.last, 2);
    expect(saved!.coverAlone, isFalse);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('5-6 / 8'), findsOneWidget);
    await _choose(tester, '双页配对前移一页');
    expect(find.text('4-5 / 8'), findsOneWidget);
    expect(saved!.coverAlone, isTrue);
  });

  testWidgets(
    'swapping cropped halves also transforms annotation coordinates',
    (tester) async {
      await _setViewport(tester);
      final regions = <NormalizedRect>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(3),
            preferences: const ReaderPreferences(
              swapSplitHalves: true,
              direction: 'rightToLeft',
            ),
            onRegionCreated: (_, _, region) async {
              regions.add(region);
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _choose(tester, '宽页分半阅读');
      await tester.pumpAndSettle();
      expect(find.text('1a / 3'), findsOneWidget);
      await tester.tap(find.byTooltip('选择区域添加批注'));
      await tester.pumpAndSettle();
      final canvas = tester.widget<AnnotationCanvas>(
        find.byType(AnnotationCanvas).first,
      );
      canvas.onRegionCreated!(NormalizedRect(.2, .2, .6, .6));
      await tester.pump();
      expect(regions.single.left, closeTo(.1, .001));
      expect(regions.single.right, closeTo(.3, .001));
    },
  );

  testWidgets(
    'presets apply RTL paging and spreads, retain brightness and position',
    (tester) async {
      await _setViewport(tester);
      ReaderPreferences? saved;
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(8),
            preferences: const ReaderPreferences(brightness: .5),
            onPreferencesChanged: (value) => saved = value,
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> select(ReaderPreset preset) async {
        await tester.tap(find.byTooltip('阅读工具'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButton<ReaderPreset>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(preset.label).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
      }

      await select(ReaderPreset.manga);
      expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
      expect(saved!.direction, 'rightToLeft');
      expect(saved!.brightness, .5);
      expect(positions, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('2 / 8'), findsOneWidget);
      await _choose(tester, '双页');
      expect(find.text('2-3 / 8'), findsOneWidget);
      expect(saved!.doublePage, isTrue);
      expect(saved!.coverAlone, isTrue);
      await select(ReaderPreset.leftToRight);
      expect(tester.widget<PageView>(find.byType(PageView)).reverse, isFalse);
      expect(find.text('2-3 / 8'), findsOneWidget);
      expect(saved!.doublePage, isTrue);
      await select(ReaderPreset.webtoon);
      expect(find.byType(PageView), findsNothing);
      expect(saved!.layout, 'continuous');
      expect(saved!.fit, 'width');
      expect(saved!.brightness, .5);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'page navigator validates input and opens without image fetches',
    (tester) async {
      await _setViewport(tester);
      final document = _TestDocument(30);
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reads = document.readPages.length;
      await tester.tap(find.byTooltip('页面与笔记'));
      await tester.pumpAndSettle();
      expect(document.readPages.length, reads);
      await tester.enterText(find.byType(TextField), '31');
      await tester.tap(find.text('跳转'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 1–30'), findsOneWidget);
      expect(positions, isEmpty);
      await tester.enterText(find.byType(TextField), '20');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('20 / 30'), findsOneWidget);
      expect(positions, [19]);
    },
  );

  testWidgets('notes navigate by stable page identity without editing notes', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    final note = Annotation(
      id: 'n',
      documentId: document.id,
      pageId: document.pageAt(2).id,
      kind: AnnotationKind.pageNote,
      body: '构图记录',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(document: document, annotations: [note]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('页面与笔记'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('笔记 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('构图记录'));
    await tester.pumpAndSettle();
    expect(find.text('3 / 4'), findsOneWidget);
    expect(note.body, '构图记录');
  });

  testWidgets(
    'zoom, dimming and focus preserve progress; next page resets zoom',
    (tester) async {
      await _setViewport(tester);
      final positions = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: _TestDocument(4),
            onPageChanged: positions.add,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('阅读工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('放大'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        1.25,
      );
      final dimmer = tester.widget<Slider>(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(Slider),
        ),
      );
      dimmer.onChanged!(.5);
      await tester.pump();
      final shade = tester.widget<ColoredBox>(
        find.byKey(const ValueKey('reader-dimming')),
      );
      expect(shade.color.a, closeTo(.5, .01));
      expect(positions, isEmpty);
      await tester.tap(find.text('专注阅读'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('下一页'), findsNothing);
      expect(find.text('显示工具栏'), findsOneWidget);
      await tester.tap(find.text('显示工具栏'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(positions, [1]);
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value
            .getMaxScaleOnAxis(),
        1,
      );
    },
  );

  testWidgets(
    'slow remote page never displays preceding page bytes under new page number',
    (tester) async {
      await _setViewport(tester);
      final book = _DelayedDocument();
      await tester.pumpWidget(
        MaterialApp(home: ComicReaderScreen(document: book)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('下一页'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 20'), findsOneWidget);
      final slider = tester.widget<CNPreviewSlider>(
        find.byType(CNPreviewSlider),
      );
      slider.onChangeEnd!(10);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // Read for page 11 is still pending; a previous page must not masquerade
      // as its artwork. Image bytes, not just the label, are the assertion.
      final pageView = find.byType(PageView);
      final displayed = tester
          .widgetList<Image>(
            find.descendant(of: pageView, matching: find.byType(Image)),
          )
          .where((image) {
            final provider = image.image;
            final memory = provider is ResizeImage
                ? provider.imageProvider
                : provider;
            return memory is MemoryImage &&
                identical(memory.bytes, book.bytes[1]);
          });
      expect(displayed, isEmpty);
      book.complete();
      await tester.pumpAndSettle();
      expect(find.text('11 / 20'), findsOneWidget);
      final images = tester.widgetList<Image>(
        find.descendant(
          of: find.byType(PageView),
          matching: find.byType(Image),
        ),
      );
      expect(
        images.any((image) {
          final provider = image.image;
          final memory = provider is ResizeImage
              ? provider.imageProvider
              : provider;
          return memory is MemoryImage &&
              identical(memory.bytes, book.bytes[10]);
        }),
        isTrue,
      );
    },
  );
  testWidgets(
    'progress preview reads target without committing until release',
    (tester) async {
      await _setViewport(tester);
      final book = _TestDocument(5);
      final changed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(document: book, onPageChanged: changed.add),
        ),
      );
      await tester.pumpAndSettle();
      var slider = tester.widget<CNPreviewSlider>(find.byType(CNPreviewSlider));
      await tester.runAsync(() async {
        for (final page in [2, 3]) {
          final bytes = await book.readPage(page);
          await precacheImage(
            ResizeImage(MemoryImage(bytes), width: 280),
            tester.element(find.byType(ComicReaderScreen)),
          );
        }
      });
      slider.onPreview(3);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(find.text('第 4 / 5 页'), findsOneWidget);
      expect(book.readPages, contains(3));
      expect(changed, isEmpty);
      expect(find.text('1 / 5'), findsOneWidget);
      slider.onPreview(null);
      await tester.pumpAndSettle();
      expect(find.text('第 4 / 5 页'), findsNothing);
      slider.onChanged!(2);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpAndSettle();
      expect(changed, isEmpty);
      slider = tester.widget<CNPreviewSlider>(find.byType(CNPreviewSlider));
      slider.onChangeEnd!(2);
      await tester.pumpAndSettle();
      expect(changed, [2]);
      expect(find.text('第 3 / 5 页'), findsNothing);
      expect(find.text('3 / 5'), findsOneWidget);
    },
  );

  testWidgets('reader controls follow brightness without changing artwork', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(2);
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: ComicReaderScreen(document: document),
        ),
      );
      await tester.pumpAndSettle();
      final bar = tester.widget<AppBar>(find.byType(AppBar));
      expect(bar.backgroundColor, Colors.transparent);
      final ink = bar.foregroundColor!.computeLuminance();
      expect(
        ink,
        brightness == Brightness.light ? lessThan(.1) : greaterThan(.8),
      );
      expect(find.byTooltip('阅读布局'), findsOneWidget);
      expect(find.byType(Image), findsWidgets);
      expect(tester.takeException(), isNull);
    }
    expect(document.readPages.where((page) => page == 0).length, 1);
  });

  testWidgets('double page mode keeps the cover alone and pairs later pages', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, '双页');
    expect(find.text('1 / 4'), findsOneWidget);

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
    expect(document.readPages, containsAll([0, 1, 2]));
  });

  testWidgets('right-to-left mode reverses visual pages and next control', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(4);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();

    await _choose(tester, '双页');
    await _choose(tester, '从右向左');

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 4'), findsOneWidget);
  });

  testWidgets('supports vertical paging and toggling wide page split', (
    tester,
  ) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '垂直翻页');

    await tester.drag(find.byType(PageView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);

    await _choose(tester, '宽页分半阅读');
    expect(find.text('2a / 3'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2b / 3'), findsOneWidget);
  });

  testWidgets('supports a lazy vertical continuous stream', (tester) async {
    await _setViewport(tester);
    final document = _TestDocument(5);
    var currentPage = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          onPageChanged: (page) => currentPage = page,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '连续滚动');

    expect(find.byType(ListView), findsOneWidget);
    expect(document.readPages, contains(0));
    await tester.drag(find.byType(ListView), const Offset(0, -480));
    await tester.pumpAndSettle();
    expect(currentPage, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(currentPage, 4);
  });

  testWidgets('splits a wide page into two reading steps', (tester) async {
    await _setViewport(tester);
    final document = _TestDocument(3);
    await tester.pumpWidget(
      MaterialApp(home: ComicReaderScreen(document: document)),
    );
    await tester.pumpAndSettle();
    await _choose(tester, '宽页分半阅读');
    await tester.pumpAndSettle();

    expect(find.text('1a / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2a / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(find.text('1a / 3'), findsOneWidget);
  });
}

Future<void> _choose(WidgetTester tester, String label) async {
  // Image decoding runs in the engine, outside the fake test clock. In
  // particular Image.memory -> split-page rendering reuses a resized provider;
  // settling an indeterminate loading spinner does not await its decoded frame.
  // Await the actual visible providers in real async time before changing layout.
  final images = tester.elementList(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final element in images) {
      Object? failure;
      await precacheImage(
        (element.widget as Image).image,
        element,
        onError: (error, _) => failure = error,
      ).timeout(const Duration(seconds: 5));
      if (failure != null)
        throw StateError('Fixture image decode failed: $failure');
    }
  });
  await tester.pump();
  await tester.tap(find.byTooltip('阅读布局'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label), warnIfMissed: false);
  await tester.pumpAndSettle();
}

Future<void> _setViewport(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _TestDocument implements ComicDocument {
  _TestDocument(int count)
    : pages = List.generate(
        count,
        (index) => ComicPage(
          id: PageId('page-${index + 1}'),
          index: index,
          name: 'page${index + 1}.png',
          size: 68,
          locator: SourcePageLocator(
            entryName: 'page${index + 1}.png',
            entryOccurrence: 0,
            archiveOrder: index,
            uncompressedSize: 68,
            crc32: 0,
          ),
        ),
      );

  static final _png = Uint8List.fromList(
    img.encodePng(img.Image(width: 4, height: 2)),
  );
  final List<int> readPages = [];

  @override
  DocumentId get id => const DocumentId('memory-document');

  @override
  String get fingerprint => 'memory-fingerprint';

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
  int get pageCount => pages.length;

  @override
  ComicPage pageAt(int index) => pages[index];

  @override
  final List<ComicPage> pages;

  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    return _png;
  }

  @override
  void close() {}
}

class _DelayedDocument extends _TestDocument {
  _DelayedDocument() : super(20);
  final bytes = List.generate(
    20,
    (i) => Uint8List.fromList(
      img.encodePng(
        img.Image(width: 4, height: 2)..setPixelRgb(0, 0, i * 10, 0, 0),
      ),
    ),
  );
  final ready = Completer<void>();
  void complete() => ready.complete();
  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    if (index >= 2) await ready.future;
    return bytes[index];
  }
}
