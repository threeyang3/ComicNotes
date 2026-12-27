import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/reader_page_viewport.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('same-ID reopened reader uses only the incoming annotations', (
    tester,
  ) async {
    _viewport(tester);
    for (final x in [.1, .3]) {
      final document = _Document([(90, 120)]);
      final note = _note(document, 0, NormalizedRect(x, .2, .7, .6));
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(document: document, annotations: [note]),
        ),
      );
      await _settleImages(tester);
      expect(_visibleRegion(tester).left, closeTo(x, .0001));
    }
  });

  testWidgets('continuous image keys live only as long as their viewport', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document(List.filled(20, (100, 100)));
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
        ),
      ),
    );
    await _settleImages(tester);
    final viewports = find.byType(ReaderPageViewport, skipOffstage: false);
    final images = tester.widget<ReaderPageViewport>(viewports.first).images;
    void checkMountedPages() {
      final mounted = tester
          .widgetList<ReaderPageViewport>(viewports)
          .expand((viewport) => viewport.pages);
      expect(images.pages, unorderedEquals(mounted));
    }

    checkMountedPages();
    final first = _imageFor(document.bytes.first);
    final key = images[0]!;
    final point = _sourcePointAtCenter(tester, document.bytes.first);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    scroll.position.jumpTo(30);
    await _settleImages(tester);
    expect(tester.widget<Image>(first).key, same(key));

    scroll.position.jumpTo(4000);
    await _settleImages(tester);
    expect(key.currentContext, isNull);
    expect(images[0], isNull);
    checkMountedPages();
    scroll.position.jumpTo(0);
    await _settleImages(tester);
    checkMountedPages();
    expect(_sourcePointAtCenter(tester, document.bytes.first), point);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(images.pages, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous position survives resize and paging round trip', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(90, 350), (90, 180), (90, 130)]);
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await _settleImages(tester);

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final image = _paintedImage(tester, document.bytes.first);
    final nearBottom = image.localToGlobal(Offset(0, image.size.height * .76));
    scroll.position.jumpTo(
      scroll.position.pixels + nearBottom.dy - _viewCenter(tester).dy,
    );
    await _settleImages(tester);
    final before = _sourcePointAtCenter(tester, document.bytes.first);
    expect(before.dy, closeTo(.76, .025));

    tester.view.physicalSize = const Size(850, 690);
    await _settleImages(tester);
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .04),
      reason: 'Resize should preserve the source pixels under the viewport.',
    );

    await tester.tap(find.byTooltip('画面'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('适合高度'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await _settleImages(tester);
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .04),
    );
    await _choose(tester, '阅读', '水平翻页');
    expect(_imageFor(document.bytes.first), findsOneWidget);
    await _choose(tester, '阅读', '连续滚动');
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .05),
      reason: 'Returning to continuous layout must not reset to the page top.',
    );
    expect(progress, [(0, false)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('immersive reading hides controls and preserves the page point', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(90, 350), (90, 180)]);
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await _settleImages(tester);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final image = _paintedImage(tester, document.bytes.first);
    final point = image.localToGlobal(Offset(0, image.size.height * .76));
    scroll.position.jumpTo(
      scroll.position.pixels + point.dy - _viewCenter(tester).dy,
    );
    await _settleImages(tester);
    final before = _sourcePointAtCenter(tester, document.bytes.first);

    final viewport = find.byKey(const ValueKey('reader-trackpad'));
    final viewportBounds = tester.getRect(viewport);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await _settleImages(tester);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byTooltip('下一页'), findsNothing);
    expect(tester.getRect(viewport), viewportBounds);
    expect(_sourcePointAtCenter(tester, document.bytes.first), before);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settleImages(tester);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.byTooltip('下一页'), findsOneWidget);
    expect(tester.getRect(viewport), viewportBounds);
    expect(_sourcePointAtCenter(tester, document.bytes.first), before);
    await tester.tapAt(_viewCenter(tester) + const Offset(300, 0));
    await tester.pump(kDoubleTapTimeout);
    expect(find.byType(AppBar), findsOneWidget);

    await tester.tapAt(_viewCenter(tester));
    await tester.pump(kDoubleTapTimeout);
    await _settleImages(tester);
    expect(find.byType(AppBar), findsNothing);
    expect(tester.getRect(viewport), viewportBounds);

    await tester.tapAt(_viewCenter(tester));
    await tester.pump(kDoubleTapTimeout);
    await _settleImages(tester);
    expect(find.byTooltip('下一页'), findsOneWidget);
    expect(tester.getRect(viewport), viewportBounds);
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .04),
    );
    expect(progress, [(0, false)]);
    expect(tester.takeException(), isNull);

    final center = _viewCenter(tester);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await _settleImages(tester);
    expect(find.byType(AppBar), findsOneWidget);
    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    expect(viewer.transformationController!.value.getMaxScaleOnAxis(), 2);
  });

  testWidgets('a continuous viewport chooses the page under its center', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(100, 380), (100, 65), (100, 100)]);
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
        ),
      ),
    );
    await _settleImages(tester);

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final image = _paintedImage(tester, document.bytes.first);
    final lowerEdge = image.localToGlobal(Offset(0, image.size.height * .96));
    scroll.position.jumpTo(
      scroll.position.pixels + lowerEdge.dy - _viewCenter(tester).dy,
    );
    await _settleImages(tester);
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(.96, .02),
    );
    // The short next page is already partially visible and its center is
    // nearer, but the actual point under the viewport center remains on page 1.
    final next = _paintedImage(tester, document.bytes[1]);
    final center = _viewCenter(tester).dy;
    final first = _paintedImage(tester, document.bytes.first);
    expect(next.localToGlobal(Offset.zero).dy, greaterThan(center));
    expect(
      (next.localToGlobal(next.size.center(Offset.zero)).dy - center).abs(),
      lessThan(
        (first.localToGlobal(first.size.center(Offset.zero)).dy - center).abs(),
      ),
    );

    await _choose(tester, '阅读', '水平翻页');
    expect(find.text('1 / 3'), findsOneWidget);
    _visibleImageCenter(tester, document.bytes.first);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'previous page returns to the continuous origin after scrolling',
    (tester) async {
      _viewport(tester);
      final document = _Document([(100, 80), (100, 80), (100, 80)]);
      final progress = <(int, bool)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            preferences: const ReaderPreferences(layout: 'continuous'),
            onProgressChanged: (page, completed) =>
                progress.add((page, completed)),
          ),
        ),
      );
      await _settleImages(tester);
      final before = _sourcePointAtCenter(tester, document.bytes.first);

      final drag = await tester.startGesture(_viewCenter(tester));
      await drag.moveBy(const Offset(0, -30));
      await tester.pump();
      await drag.moveBy(const Offset(0, -830));
      await tester.pump(const Duration(milliseconds: 200));
      await drag.up();
      await _settleImages(tester);
      expect(find.text('2 / 3'), findsOneWidget);
      expect(
        _sourcePointAtCenter(tester, document.bytes[1]).dy,
        inInclusiveRange(.1, .9),
      );
      expect(progress, [(0, false), (1, false)]);

      await tester.tap(find.byTooltip('上一页'));
      await _settleImages(tester);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(_imageFor(document.bytes.first), findsOneWidget);
      expect(
        _sourcePointAtCenter(tester, document.bytes.first).dy,
        closeTo(before.dy, .03),
      );
      expect(progress, [(0, false), (1, false), (0, false)]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'entering continuous layout keeps a later page and source point',
    (tester) async {
      _viewport(tester);
      final document = _Document([(90, 350), (90, 350), (90, 350)]);
      final progress = <(int, bool)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 2,
            onProgressChanged: (page, completed) =>
                progress.add((page, completed)),
          ),
        ),
      );
      await _settleImages(tester);
      final point = _sourcePointAtCenter(tester, document.bytes[2]);
      expect(point.dy, closeTo(.5, .025));

      await _choose(tester, '阅读', '连续滚动');
      expect(find.text('3 / 3'), findsOneWidget);
      expect(_imageFor(document.bytes[2]), findsOneWidget);
      expect(
        _sourcePointAtCenter(tester, document.bytes[2]).dy,
        closeTo(point.dy, .04),
      );
      expect(progress, [(2, true)]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('opening a note editor keeps the long page and draft region', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(90, 350), (90, 180)]);
    final progress = <(int, bool)>[];
    Annotation? editing;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          preferences: const ReaderPreferences(layout: 'continuous'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
          createAnnotation: (page, _, region, kind) =>
              _note(document, page, region!),
          annotationEditorBuilder: (context, note, cancel, saved) {
            editing = note;
            return Align(
              alignment: Alignment.topCenter,
              child: TextButton(onPressed: cancel, child: const Text('关闭草稿')),
            );
          },
        ),
      ),
    );
    await _settleImages(tester);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final image = _paintedImage(tester, document.bytes.first);
    final lower = image.localToGlobal(Offset(0, image.size.height * .65));
    scroll.position.jumpTo(
      scroll.position.pixels + lower.dy - _viewCenter(tester).dy,
    );
    await _settleImages(tester);
    final before = _sourcePointAtCenter(tester, document.bytes.first);
    expect(before.dy, closeTo(.65, .025));

    await _choose(tester, '添加笔记', '画面笔记');
    await _settleImages(tester);
    final region = NormalizedRect(.35, .62, .68, .68);
    final canvas = tester.widget<AnnotationCanvas>(
      find.byType(AnnotationCanvas).first,
    );
    expect(canvas.enabled, isTrue);
    canvas.onRegionCreated!(region);
    await _settleImages(tester);
    expect(find.text('关闭草稿'), findsOneWidget);
    expect(editing!.pageId, document.pageAt(0).id);
    expect(editing!.region!.toJson(), region.toJson());
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .04),
    );

    await tester.tap(find.text('关闭草稿'));
    await _settleImages(tester);
    expect(
      _sourcePointAtCenter(tester, document.bytes.first).dy,
      closeTo(before.dy, .04),
    );
    expect(progress, [(0, false)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving a spread retains the explicitly selected page', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(90, 120), (90, 120), (90, 120)]);
    final progress = <(int, bool)>[];
    final pages = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          initialPage: 1,
          preferences: const ReaderPreferences(direction: 'leftToRight'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
          onPageChanged: pages.add,
        ),
      ),
    );
    await _settleImages(tester);
    await _choose(tester, '阅读', '双页');
    expect(find.text('2-3 / 3'), findsOneWidget);
    _visibleImageCenter(tester, document.bytes[1]);

    await tester.tapAt(_viewCenter(tester));
    await tester.pump(kDoubleTapTimeout);
    await _settleImages(tester);
    expect(find.byType(AppBar), findsNothing);
    await tester.tapAt(_viewCenter(tester));
    await tester.pump(kDoubleTapTimeout);
    await _settleImages(tester);
    expect(find.text('2-3 / 3'), findsOneWidget);

    await tester.tapAt(_visibleImageCenter(tester, document.bytes[2]));
    await tester.pumpAndSettle();
    await _choose(tester, '阅读', '单页');
    expect(find.text('3 / 3'), findsOneWidget);
    _visibleImageCenter(tester, document.bytes[2]);
    expect(pages, isEmpty);
    expect(progress, [
      (1, false),
    ], reason: 'A layout change is not a page turn.');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'leaving a standalone spread keeps the clicked physical half of a wide page',
    (tester) async {
      _viewport(tester);
      final document = _Document([(90, 120), (90, 120), (180, 90)]);
      final note = _note(document, 2, NormalizedRect(.7, .2, .9, .6));
      final progress = <(int, bool)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialPage: 2,
            annotations: [note],
            preferences: const ReaderPreferences(direction: 'leftToRight'),
            onProgressChanged: (page, completed) =>
                progress.add((page, completed)),
          ),
        ),
      );
      await _settleImages(tester);
      await _choose(tester, '阅读', '双页');
      await _choose(tester, '阅读', '宽页分半阅读');
      expect(find.text('3 / 3'), findsOneWidget);
      final wide = _paintedImage(tester, document.bytes[2]);
      final right = wide.localToGlobal(
        Offset(wide.size.width * .8, wide.size.height * .5),
      );
      await tester.tapAt(right);
      await tester.pumpAndSettle();

      await _choose(tester, '阅读', '单页');
      expect(find.text('3b / 3'), findsOneWidget);
      final region = _visibleRegion(tester);
      expect(region.left, closeTo(.4, .0001));
      expect(region.right, closeTo(.8, .0001));
      expect(progress, [(2, true)]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('split round trip keeps the same source half and region', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(180, 90), (90, 120)]);
    final region = NormalizedRect(.7, .2, .9, .6);
    final note = _note(document, 0, region);
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          annotations: [note],
          preferences: const ReaderPreferences(direction: 'leftToRight'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await _settleImages(tester);
    await _choose(tester, '阅读', '宽页分半阅读');
    expect(find.text('1a / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 2'), findsOneWidget);
    expect(_visibleRegion(tester).left, closeTo(.4, .0001));

    await _choose(tester, '阅读', '宽页分半阅读');
    expect(find.text('1 / 2'), findsOneWidget);
    expect(_visibleRegion(tester).toJson(), region.toJson());
    await _choose(tester, '阅读', '宽页分半阅读');
    expect(find.text('1b / 2'), findsOneWidget);
    final restored = _visibleRegion(tester);
    expect(restored.left, closeTo(.4, .0001));
    expect(restored.right, closeTo(.8, .0001));
    expect(restored.top, region.top);
    expect(restored.bottom, region.bottom);
    expect(note.region!.toJson(), region.toJson());
    expect(progress, [(0, false)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'phone wide-page split resumes after using double-page mode',
    (tester) async {
      _viewport(tester);
      tester.view.physicalSize = const Size(375, 812);
      final document = _Document([(180, 90), (90, 120), (90, 120)]);
      final region = NormalizedRect(.7, .2, .9, .6);
      final note = _note(document, 0, region);
      final progress = <(int, bool)>[];
      final preferences = <ReaderPreferences>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            annotations: [note],
            preferences: const ReaderPreferences(
              direction: 'leftToRight',
              splitWide: true,
            ),
            onPreferencesChanged: preferences.add,
            onProgressChanged: (page, completed) =>
                progress.add((page, completed)),
          ),
        ),
      );
      await _settleImages(tester);
      expect(find.text('1a / 3'), findsOneWidget);
      await tester.tap(find.byTooltip('下一页'));
      await _settleImages(tester);
      expect(find.text('1b / 3'), findsOneWidget);
      expect(_visibleRegion(tester).left, closeTo(.4, .0001));

      await _choose(tester, '阅读', '双页');
      expect(find.text('1 / 3'), findsOneWidget);
      expect(_visibleRegion(tester).toJson(), region.toJson());
      expect(preferences.last.doublePage, isTrue);
      expect(preferences.last.splitWide, isTrue);

      await _choose(tester, '阅读', '单页');
      expect(find.text('1b / 3'), findsOneWidget);
      expect(_visibleRegion(tester).left, closeTo(.4, .0001));
      expect(preferences.last.doublePage, isFalse);
      expect(preferences.last.splitWide, isTrue);
      expect(progress, [(0, false)]);

      await _choose(tester, '阅读', '双页');
      await tester.tap(find.byTooltip('下一页'));
      await _settleImages(tester);
      expect(find.text('2-3 / 3'), findsOneWidget);
      await tester.tap(find.byTooltip('上一页'));
      await _settleImages(tester);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(_visibleRegion(tester).toJson(), region.toJson());
      expect(progress, [(0, false), (1, true), (0, false)]);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  for (final (swap, rightLabel) in [(false, '1a'), (true, '1b')]) {
    testWidgets('RTL resumes the physical right half (swapped: $swap)', (
      tester,
    ) async {
      _viewport(tester);
      final document = _Document([(180, 90), (90, 120)]);
      final note = _note(document, 0, NormalizedRect(.7, .2, .9, .6));
      final positions = <(int, bool, int?)>[];
      final progress = <(int, bool)>[];
      final pages = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: document,
            initialSplitHalfFromLeft: 1,
            annotations: [note],
            preferences: ReaderPreferences(
              direction: 'rightToLeft',
              splitWide: true,
              swapSplitHalves: swap,
            ),
            onReadingPositionChanged: (page, completed, half) =>
                positions.add((page, completed, half)),
            onProgressChanged: (page, completed) =>
                progress.add((page, completed)),
            onPageChanged: pages.add,
          ),
        ),
      );
      await _settleImages(tester);
      expect(find.text('$rightLabel / 2'), findsOneWidget);
      expect(_visibleRegion(tester).left, closeTo(.4, .0001));
      expect(positions, [(0, false, 1)]);

      await tester.tap(find.byTooltip(swap ? '上一页' : '下一页'));
      await _settleImages(tester);
      expect(positions, [(0, false, 1), (0, false, 0)]);
      await tester.sendKeyEvent(
        swap ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight,
      );
      await _settleImages(tester);
      expect(positions, [(0, false, 1), (0, false, 0), (0, false, 1)]);
      expect(progress, [(0, false)]);
      expect(pages, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await _settleImages(tester);
      expect(positions.last, (1, true, null));
      expect(positions, hasLength(4));
      expect(progress, [(0, false), (1, true)]);
      expect(pages, [1]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('source lookup saves its displayed half only when continued', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(180, 90), (90, 120)]);
    final note = _note(document, 0, NormalizedRect(.7, .2, .9, .6));
    final positions = <(int, bool, int?)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          sourceAnnotation: note,
          lookupOnly: true,
          initialSplitHalfFromLeft: 0,
          preferences: const ReaderPreferences(
            direction: 'leftToRight',
            splitWide: true,
          ),
          onReadingPositionChanged: (page, completed, half) =>
              positions.add((page, completed, half)),
        ),
      ),
    );
    await _settleImages(tester);
    expect(find.text('1b / 2'), findsOneWidget);
    expect(positions, isEmpty);
    await tester.tap(find.text('继续阅读'));
    await _settleImages(tester);
    expect(positions, [(0, false, 1)]);
  });

  testWidgets('full-page preview preserves lookup, zoom, split and draft', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document([(180, 90), (90, 120)]);
    final progress = <(int, bool)>[];
    final pages = <int>[];
    final preferences = <ReaderPreferences>[];
    Annotation? editing;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: document,
          lookupOnly: true,
          preferences: const ReaderPreferences(direction: 'leftToRight'),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
          onPageChanged: pages.add,
          onPreferencesChanged: preferences.add,
          createAnnotation: (page, _, region, kind) {
            expect(kind, AnnotationKind.region);
            return _note(document, page, region!);
          },
          annotationEditorBuilder: (context, note, cancel, saved) {
            editing = note;
            return const TextField(key: ValueKey('preview-test-draft'));
          },
        ),
      ),
    );
    await _settleImages(tester);
    await _choose(tester, '阅读', '宽页分半阅读');
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('1b / 2'), findsOneWidget);
    await _choose(tester, '添加笔记', '画面笔记');
    await tester.pump();
    tester
        .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).hitTestable())
        .onRegionCreated!(NormalizedRect(.3, .2, .7, .5));
    await tester.pumpAndSettle();
    expect(editing!.pageId, document.pageAt(0).id);
    expect(editing!.region!.left, closeTo(.65, .0001));
    expect(editing!.region!.right, closeTo(.85, .0001));
    final draft = editing;
    final draftField = find.byKey(const ValueKey('preview-test-draft'));
    await tester.enterText(draftField, '保留输入');

    await tester.tap(find.byTooltip('画面'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('放大'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    final transform = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!
        .value
        .clone();
    expect(transform.getMaxScaleOnAxis(), greaterThan(1));
    final pageReads = document.readPages.where((page) => page == 0).length;
    final savedPreferences = preferences.length;

    await _choose(tester, '画面', '整页预览…');
    await _settleImages(tester);
    // The active page was painted as a split slice before the preview.
    // The preview should paint its full 2:1 original, without another read.
    final preview = find.byKey(const ValueKey('reader-full-page-preview'));
    final full = _paintedImage(tester, document.bytes.first, within: preview);
    final decoded = full.image!;
    final source = Size(decoded.width.toDouble(), decoded.height.toDouble());
    final fitted = applyBoxFit(
      full.fit ?? BoxFit.scaleDown,
      source / full.scale,
      full.size,
    );
    expect(source.aspectRatio, closeTo(2, .01));
    expect(fitted.source, source / full.scale);
    expect(fitted.destination.aspectRatio, closeTo(2, .01));
    await tester.tapAt(const Offset(12, 12));
    await _settleImages(tester);
    expect(preview, findsNothing);
    expect(editing, same(draft));

    await _choose(tester, '画面', '整页预览…');
    await _settleImages(tester);
    await tester.tap(find.byTooltip('关闭整页预览'));
    await _settleImages(tester);

    expect(find.text('1b / 2'), findsOneWidget);
    expect(find.text('继续阅读'), findsOneWidget);
    expect(editing, same(draft));
    expect(find.text('保留输入'), findsOneWidget);
    expect(
      tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .storage,
      orderedEquals(transform.storage),
    );
    expect(document.readPages.where((page) => page == 0).length, pageReads);
    expect(preferences.length, savedPreferences);
    expect(progress, isEmpty);
    expect(pages, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _settleImages(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  // Lazy relayout can mount another image after its predecessor is decoded.
  // Engine decoding runs in real time, separately from pumpAndSettle.
  for (var attempt = 0; attempt < 60; attempt++) {
    final images = tester.elementList(find.byType(Image)).toList();
    await tester.runAsync(() async {
      for (final element in images) {
        Object? decodeError;
        await precacheImage(
          (element.widget as Image).image,
          element,
          onError: (error, _) => decodeError = error,
        ).timeout(const Duration(seconds: 5));
        if (decodeError != null)
          throw StateError('Fixture decode: $decodeError');
      }
    });
    final projecting = find
        .byType(CircularProgressIndicator)
        .evaluate()
        .isNotEmpty;
    if (projecting) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
    }
    await tester.pump(const Duration(milliseconds: 20));
    final rendered = tester.renderObjectList<RenderImage>(
      find.byType(RawImage),
    );
    if (!tester.binding.hasScheduledFrame &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty &&
        rendered.every((image) => image.image != null)) {
      return;
    }
  }
  fail('Reader fixture images were not decoded after relayout.');
}

Future<void> _choose(WidgetTester tester, String menu, String label) async {
  await _settleImages(tester);
  await tester.tap(find.byTooltip(menu));
  await tester.pumpAndSettle();
  final item = find.text(label);
  await tester.ensureVisible(item);
  await tester.tap(item);
  await _settleImages(tester);
  if (menu == '阅读') {
    await tester.tap(find.text('完成'));
    await _settleImages(tester);
  }
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder _imageFor(Uint8List bytes) => find.byWidgetPredicate((widget) {
  if (widget is! Image) return false;
  final provider = widget.image;
  final memory = provider is ResizeImage ? provider.imageProvider : provider;
  return memory is MemoryImage && identical(memory.bytes, bytes);
});

RenderImage _paintedImage(
  WidgetTester tester,
  Uint8List bytes, {
  Finder? within,
}) {
  final image = _imageFor(bytes);
  final ancestor = within == null
      ? image
      : find.descendant(of: within, matching: image);
  return tester.renderObject<RenderImage>(
    find.descendant(of: ancestor, matching: find.byType(RawImage)),
  );
}

Offset _viewCenter(WidgetTester tester) =>
    tester.getCenter(find.byKey(const ValueKey('reader-trackpad')));

Offset _visibleImageCenter(WidgetTester tester, Uint8List bytes) {
  final image = _paintedImage(tester, bytes);
  final center = image.localToGlobal(image.size.center(Offset.zero));
  expect(image.image, isNotNull);
  expect(
    tester
        .getRect(find.byKey(const ValueKey('reader-trackpad')))
        .contains(center),
    isTrue,
    reason: 'The decoded page should be painted in the reader viewport.',
  );
  return center;
}

Offset _sourcePointAtCenter(WidgetTester tester, Uint8List bytes) {
  final render = _paintedImage(tester, bytes);
  final image = render.image!;
  final source = Size(image.width.toDouble(), image.height.toDouble());
  final fitted = applyBoxFit(
    render.fit ?? BoxFit.scaleDown,
    source / render.scale,
    render.size,
  );
  final alignment = render.alignment.resolve(render.textDirection);
  final paint = alignment.inscribe(
    fitted.destination,
    Offset.zero & render.size,
  );
  final crop = alignment.inscribe(
    fitted.source * render.scale,
    Offset.zero & source,
  );
  final point = render.globalToLocal(_viewCenter(tester));
  return Offset(
    (crop.left + (point.dx - paint.left) * crop.width / paint.width) /
        source.width,
    (crop.top + (point.dy - paint.top) * crop.height / paint.height) /
        source.height,
  );
}

NormalizedRect _visibleRegion(WidgetTester tester) => tester
    .widget<AnnotationCanvas>(find.byType(AnnotationCanvas).hitTestable())
    .regions
    .single;

Annotation _note(_Document document, int page, NormalizedRect region) =>
    Annotation(
      id: 'region-$page',
      documentId: document.id,
      pageId: document.pageAt(page).id,
      pageIndex: page,
      kind: AnnotationKind.region,
      body: '',
      region: region,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

class _Document implements ComicDocument {
  _Document(List<(int, int)> sizes)
    : bytes = [
        for (final (width, height) in sizes)
          Uint8List.fromList(
            img.encodePng(img.Image(width: width, height: height)),
          ),
      ];

  final List<Uint8List> bytes;
  final List<int> readPages = [];

  @override
  DocumentId get id => const DocumentId('position-test');

  @override
  String get fingerprint => 'position-test-fingerprint';

  @override
  late final pages = [
    for (var index = 0; index < bytes.length; index++)
      ComicPage(
        id: PageId('page-$index'),
        index: index,
        name: '$index.png',
        size: bytes[index].length,
        locator: SourcePageLocator(
          entryName: '$index.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: bytes[index].length,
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
  int get pageCount => pages.length;

  @override
  ComicPage pageAt(int index) => pages[index];

  @override
  Future<Uint8List> readPage(int index) async {
    readPages.add(index);
    return bytes[index];
  }

  @override
  void close() {}
}
