import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'reader_fixture_images.dart';

void main() {
  setUp(
    () => prepareReaderFixtureImages(
      [_Document._png],
      const Size(1100, 800),
      continuous: true,
    ),
  );

  testWidgets('one painted page cannot commit a spread with a corrupt image', (
    tester,
  ) async {
    _viewport(tester);
    final progress = <(int, bool)>[];
    final frames = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _CorruptLastImage(),
          preferences: const ReaderPreferences(
            doublePage: true,
            turnEffect: 'none',
          ),
          onPageFrameReady: (event) => frames.add(event.page),
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    final error = find.text('无法读取此页，图片或漫画文件可能已损坏。');
    for (var n = 0; n < 100 && error.evaluate().isEmpty; n++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(error, findsOneWidget);
    expect(frames, [0, 1]);
    expect(progress, [(0, false)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('custom reader keys replace defaults, with disable per action', (
    tester,
  ) async {
    _viewport(tester);
    final pages = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _Document(),
          preferences: const ReaderPreferences(direction: 'rightToLeft'),
          keyboardShortcuts: const {
            ReaderShortcut.nextPage: SingleActivator(LogicalKeyboardKey.keyJ),
            ReaderShortcut.previousPage: null,
          },
          onPageChanged: pages.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(pages, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(pages, [1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(pages, [1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(pages, [1, 0]);
  });

  testWidgets('volume loading blocks page jumps while Escape can cancel', (
    tester,
  ) async {
    _viewport(tester);
    final document = _Document();
    final progress = <(int, bool)>[];
    var cancellations = 0;
    String? loading;
    late VoidCallback startLoading;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, refresh) {
            startLoading = () => refresh(() => loading = '正在打开下一卷');
            return ComicReaderScreen(
              document: document,
              initialPage: 1,
              keyboardShortcuts: const {
                ReaderShortcut.lastPage: SingleActivator(
                  LogicalKeyboardKey.keyJ,
                ),
              },
              volumeLoadingLabel: loading,
              onCancelVolume: () => refresh(() {
                loading = null;
                cancellations++;
              }),
              onProgressChanged: (page, completed) =>
                  progress.add((page, completed)),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    startLoading();
    await tester.pump();
    for (final key in [LogicalKeyboardKey.home, LogicalKeyboardKey.keyJ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    expect(progress, [(1, false)]);
    expect(find.text('2 / 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(cancellations, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(progress, [(1, false), (2, true)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final mode in [
    (
      name: 'single page',
      preferences: const ReaderPreferences(direction: 'leftToRight'),
      paired: false,
    ),
    (
      name: 'double page with a separate cover',
      preferences: const ReaderPreferences(
        doublePage: true,
        splitWide: true,
        direction: 'leftToRight',
      ),
      paired: true,
    ),
    (
      name: 'right-to-left double page',
      preferences: const ReaderPreferences(
        doublePage: true,
        direction: 'rightToLeft',
      ),
      paired: true,
    ),
    (
      name: 'vertical double page',
      preferences: const ReaderPreferences(
        layout: 'vertical',
        doublePage: true,
      ),
      paired: true,
    ),
    (
      name: 'continuous ignores double page preference',
      preferences: const ReaderPreferences(
        layout: 'continuous',
        doublePage: true,
        splitWide: true,
      ),
      paired: false,
    ),
  ]) {
    testWidgets(
      '${mode.name} reports the visible last page without moving its anchor',
      (tester) async {
        _viewport(tester);
        final pages = <int>[];
        final progress = <(int, bool)>[];
        final positions = <(int, bool, int?)>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: _Document(),
              initialSplitHalfFromLeft: 1,
              preferences: mode.preferences,
              onPageChanged: pages.add,
              onProgressChanged: (page, completed) =>
                  progress.add((page, completed)),
              onReadingPositionChanged: (page, completed, half) =>
                  positions.add((page, completed, half)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final steps = mode.paired ? 1 : 2;
        for (var step = 1; step <= steps; step++) {
          await tester.tap(find.byTooltip('下一页'));
          await tester.pumpAndSettle();
          expect(progress.last, (step, step == steps));
          expect(pages.last, step);
        }
        expect(find.text(mode.paired ? '2-3 / 3' : '3 / 3'), findsOneWidget);
        expect(progress.last, (mode.paired ? 1 : 2, true));

        await tester.tap(find.byTooltip('上一页'));
        await tester.pumpAndSettle();
        expect(progress.last, (mode.paired ? 0 : 1, false));
        expect(pages, progress.skip(1).map((event) => event.$1).toList());
        expect(positions, [
          for (final (page, completed) in progress) (page, completed, null),
        ]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('opening normal reading reports only the new progress API', (
    tester,
  ) async {
    _viewport(tester);
    final pages = <int>[];
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _Document(),
          onPageChanged: pages.add,
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(progress, [(0, false)]);
    expect(pages, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('lookup does not report progress before explicitly continuing', (
    tester,
  ) async {
    _viewport(tester);
    final pages = <int>[];
    final progress = <(int, bool)>[];
    final order = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _Document(),
          lookupOnly: true,
          preferences: const ReaderPreferences(doublePage: true),
          onPageChanged: pages.add,
          onContinueReading: (page) => order.add('continue:$page'),
          onProgressChanged: (page, completed) {
            progress.add((page, completed));
            order.add('progress:$page:$completed');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(find.text('2-3 / 3'), findsOneWidget);
    expect(pages, isEmpty);
    expect(progress, isEmpty);
    expect(order, isEmpty);

    await tester.tap(find.text('继续阅读'));
    await tester.pumpAndSettle();
    expect(order, ['continue:1', 'progress:1:true']);
    expect(progress, [(1, true)]);
    expect(
      pages,
      isEmpty,
      reason: 'The existing continuation callback owns this event.',
    );

    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(progress, [(1, true), (0, false)]);
    expect(pages, [0]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('continuing without a dedicated callback reports each API once', (
    tester,
  ) async {
    _viewport(tester);
    final pages = <int>[];
    final progress = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _Document(),
          lookupOnly: true,
          initialPage: 1,
          preferences: const ReaderPreferences(doublePage: true),
          onPageChanged: pages.add,
          onProgressChanged: (page, completed) =>
              progress.add((page, completed)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(pages, isEmpty);
    expect(progress, isEmpty);
    await tester.tap(find.text('继续阅读'));
    await tester.pumpAndSettle();
    expect(pages, [1]);
    expect(progress, [(1, true)]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1100, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _Document implements ComicDocument {
  static final _png = img.encodePng(img.Image(width: 2, height: 4));

  @override
  final pages = List.generate(
    3,
    (index) => ComicPage(
      id: PageId('page-$index'),
      index: index,
      name: '$index.png',
      size: _png.length,
      locator: SourcePageLocator(
        entryName: '$index.png',
        entryOccurrence: 0,
        archiveOrder: index,
        uncompressedSize: _png.length,
        crc32: 0,
      ),
    ),
  );

  @override
  DocumentId get id => const DocumentId('progress-document');

  @override
  String get fingerprint => 'progress-fingerprint';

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
  Future<Uint8List> readPage(int index) async => _png;

  @override
  void close() {}
}

class _CorruptLastImage extends _Document {
  @override
  Future<Uint8List> readPage(int index) async =>
      index == pageCount - 1 ? Uint8List.fromList([1, 2, 3]) : _Document._png;
}
