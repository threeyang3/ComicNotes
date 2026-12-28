import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  const limit = 1024 * 1024;
  for (final (remote, currentSize, nextSize, rate, overlaps) in [
    (false, 16, 16, null, false),
    (true, limit ~/ 2, limit ~/ 2 - 1, null, true),
    (true, limit ~/ 2, limit ~/ 2, null, false),
    (true, limit, 16, null, false),
    (true, 16, limit, null, false),
    (true, limit, limit, null, false),
    (true, 16, 16, 112 * 1024, false),
    (true, 16, 16, 512 * 1024, true),
    (true, 16, 16, 2 * limit, true),
  ]) {
    testWidgets(
      'overlap for remote=$remote rate=$rate and entries $currentSize → $nextSize',
      (tester) async {
        final sizes = {1: currentSize, 2: nextSize};
        final book = rate == null
            ? _DelayedDocument(sizes: sizes)
            : _MeteredDocument(rate, sizes: sizes);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          book.finishAll();
          await tester.pump();
        });
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: book,
              prefetchRemotePages: remote,
              preferences: const ReaderPreferences(turnEffect: 'none'),
            ),
          ),
        );
        await tester.pump();
        expect(book.started, [0]);
        book.finish(0);
        await tester.pumpAndSettle();
        await _decodeImages(tester);
        await tester.pumpAndSettle();
        expect(book.started, [0, 1]);

        await tester.tap(find.byTooltip('下一页'));
        await tester.pump();
        final grace = (rate ?? 0) >= limit ? 200 : 1500;
        await tester.pump(Duration(milliseconds: grace - 1));
        expect(book.started, [0, 1]);
        await tester.pump(const Duration(milliseconds: 1));
        expect(book.started, overlaps ? [0, 1, 2] : [0, 1]);
        if (!overlaps) {
          await tester.pump(const Duration(seconds: 16));
          expect(book.started, [0, 1]);
        } else {
          book.finish(2);
          await tester.pump();
          // The slow page still gates the rest of the speculative queue.
          expect(book.started, [0, 1, 2]);
        }
        book.finish(1);
        await tester.pump();
        expect(book.started, overlaps ? [0, 1, 2, 3] : [0, 1, 2]);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final spread in [false, true]) {
    testWidgets(
      'failed last page preserves progress until retry paints (spread: $spread)',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final last = spread ? 2 : 1;
        final book = _FailedLastPage(last + 1);
        final progress = <(int, bool)>[];
        final positions = <(int, bool)>[];
        await tester.pumpWidget(
          MaterialApp(
            home: ComicReaderScreen(
              document: book,
              preferences: ReaderPreferences(
                turnEffect: 'none',
                doublePage: spread,
              ),
              onProgressChanged: (page, done) => progress.add((page, done)),
              onReadingPositionChanged: (page, done, _) =>
                  positions.add((page, done)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _decodeImages(tester);
        await tester.pumpAndSettle();
        expect(positions, [(0, false)]);
        await tester.tap(find.byTooltip('下一页'));
        await tester.pumpAndSettle();
        final retry = find.widgetWithText(TextButton, '重试');
        expect(retry, findsOneWidget);
        expect(positions, [(0, false)]);
        expect(progress, positions);
        book.available = true;
        await tester.tap(retry);
        await tester.pump(kDoubleTapTimeout);
        await tester.pumpAndSettle();
        await _decodeImages(tester);
        await tester.pumpAndSettle();
        expect(retry, findsNothing);
        expect(positions, [(0, false), (1, true)]);
        expect(progress, positions);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('late page reads never commit after a newer turn or disposal', (
    tester,
  ) async {
    final book = _DelayedDocument();
    final positions = <int>[];
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      book.finishAll();
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          preferences: const ReaderPreferences(turnEffect: 'none'),
          onReadingPositionChanged: (page, _, _) => positions.add(page),
        ),
      ),
    );
    await tester.pump();
    expect(positions, isEmpty);
    book.finish(0);
    await tester.pumpAndSettle();
    await _decodeImages(tester);
    await tester.pumpAndSettle();
    expect(positions, [0]);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    book.finish(1);
    await tester.pump();
    expect(positions, [0]);
    book.finish(2);
    await tester.pumpAndSettle();
    await _decodeImages(tester);
    await tester.pumpAndSettle();
    expect(positions, [0, 2]);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    book.finishAll();
    await tester.pump();
    expect(positions, [0, 2]);
  });

  for (final layout in ['horizontal', 'continuous']) {
    testWidgets('$layout keeps an oversized visible page through UI rebuilds', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() {
        imageCache.clear();
        imageCache.clearLiveImages();
      });
      final book = _OversizedDocument();
      late StateSetter update;
      var revision = 0;
      final frames = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return ComicReaderScreen(
                document: book,
                title: 'Reader $revision',
                preferences: ReaderPreferences(layout: layout),
                onPageFrameReady: (sample) => frames.add(sample.page),
              );
            },
          ),
        ),
      );
      await tester.pump();
      await _decodeImages(tester);
      await tester.pumpAndSettle();
      expect(book.reads, 1);
      expect(frames, [0]);

      for (var change = 0; change < 8; change++) {
        update(() => revision++);
        await tester.pumpAndSettle();
      }
      // Center taps toggle the reader's actual toolbar, independently of the
      // host rebuilds above. Neither should reopen an uncached large page.
      await tester.tapAt(const Offset(640, 450));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      await tester.tapAt(const Offset(640, 450));
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);

      expect(book.reads, 1);
      expect(frames, [0]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(book.closed, isTrue);
    });

    testWidgets('$layout retries a failed page only on explicit request', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() {
        imageCache.clear();
        imageCache.clearLiveImages();
      });
      final book = _FlakyDocument();
      late StateSetter update;
      var revision = 0;
      final frames = <int>[];
      final progress = <(int, bool)>[];
      final positions = <(int, bool, int?)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return ComicReaderScreen(
                document: book,
                title: 'Reader $revision',
                preferences: ReaderPreferences(layout: layout),
                showOpeningIndicator: true,
                onCancelOpening: () {},
                onProgressChanged: (page, done) => progress.add((page, done)),
                onReadingPositionChanged: (page, done, half) =>
                    positions.add((page, done, half)),
                onPageFrameReady: (sample) => frames.add(sample.page),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(book.attempts, 1);
      expect(frames, isEmpty);
      expect(find.byType(ReaderOpeningIndicator), findsNothing);
      expect(progress, isEmpty);
      expect(positions, isEmpty);
      expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
      for (var change = 0; change < 3; change++) {
        update(() => revision++);
        await tester.pumpAndSettle();
      }
      expect(book.attempts, 1);

      await tester.tap(find.widgetWithText(TextButton, '重试'));
      await tester.pump(kDoubleTapTimeout);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(book.attempts, 2);
      expect(frames, isEmpty);
      expect(progress, isEmpty);
      expect(positions, isEmpty);
      expect(find.text('网站图片加载超时，请重试。'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(TextButton, '重试'));
      await tester.pump(kDoubleTapTimeout);
      await tester.pump();
      await _decodeImages(tester);
      await tester.pumpAndSettle();
      update(() => revision++);
      await tester.pumpAndSettle();
      expect(book.attempts, 3);
      expect(frames, [0]);
      expect(progress, [(0, true)]);
      expect(positions, [(0, true, null)]);
      expect(find.widgetWithText(TextButton, '重试'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('leaving a failed opening only records the destination once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final positions = <(int, bool)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: _FlakyDocument(pageCount: 2),
          preferences: const ReaderPreferences(turnEffect: 'none'),
          showOpeningIndicator: true,
          onCancelOpening: () {},
          onReadingPositionChanged: (page, done, _) =>
              positions.add((page, done)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '重试'), findsOneWidget);
    expect(positions, isEmpty);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    await _decodeImages(tester);
    await tester.pumpAndSettle();
    expect(positions, [(1, true)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'cancelable continuous opening mounts only its first page until ready',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final book = _DelayedDocument();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        book.finishAll();
        await tester.pump();
        imageCache.clear();
        imageCache.clearLiveImages();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: book,
            preferences: const ReaderPreferences(layout: 'continuous'),
            showOpeningIndicator: true,
            onCancelOpening: () {},
          ),
        ),
      );
      await tester.pump();

      final list = find.byType(ListView);
      int? itemCount() =>
          tester.widget<ListView>(list).childrenDelegate.estimatedChildCount;
      expect(book.started, [0]);
      expect(itemCount(), 1);
      expect(find.byType(ReaderOpeningIndicator), findsOneWidget);

      book.finish(0);
      await tester.pump();
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      await _decodeImages(tester);
      await tester.pumpAndSettle();

      expect(find.byType(ReaderOpeningIndicator), findsNothing);
      expect(itemCount(), book.pageCount);
      expect(book.started, contains(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancelable continuous resume keeps the opening page centered', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final book = _DelayedDocument();
    final progress = <int>[];
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      book.finishAll();
      await tester.pump();
      imageCache.clear();
      imageCache.clearLiveImages();
    });

    const targetPage = 2;
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          initialPage: targetPage,
          preferences: const ReaderPreferences(layout: 'continuous'),
          showOpeningIndicator: true,
          onCancelOpening: () {},
          onProgressChanged: (page, _) => progress.add(page),
        ),
      ),
    );
    await tester.pump();

    final view = find.byType(CustomScrollView);
    final scrollable = find.descendant(
      of: view,
      matching: find.byType(Scrollable),
    );
    ScrollPosition position() =>
        tester.state<ScrollableState>(scrollable).position;
    List<int?> itemCounts() => [
      for (final sliver in tester.widget<CustomScrollView>(view).slivers)
        if (sliver is SliverList) sliver.delegate.estimatedChildCount,
    ];

    final center = tester.widget<CustomScrollView>(view).center;
    expect(center, isNotNull);
    final originalPosition = position();
    expect(originalPosition.pixels, 0);
    expect(itemCounts(), [0, 2]);
    expect(book.started, [targetPage, targetPage + 1]);
    expect(progress, isEmpty);
    expect(find.byType(ReaderOpeningIndicator), findsOneWidget);

    book.finish(targetPage);
    await tester.pump();
    await tester.pump();
    await _decodeImages(tester);
    await tester.pump();

    expect(find.byType(ReaderOpeningIndicator), findsNothing);
    expect(itemCounts(), [targetPage, book.pageCount - targetPage]);
    expect(tester.widget<CustomScrollView>(view).center, same(center));
    expect(position(), same(originalPosition));
    expect(position().pixels, 0);
    expect(progress, [targetPage]);
    expect(book.started, contains(targetPage + 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('fast continuous scrolling releases offscreen queued reads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final book = _DelayedDocument();
    final frames = <int>[];
    final progress = <int>[];
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      book.finishAll();
      await tester.pump();
      imageCache.clear();
      imageCache.clearLiveImages();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          preferences: const ReaderPreferences(layout: 'continuous'),
          onPageFrameReady: (sample) => frames.add(sample.page),
          onProgressChanged: (page, _) => progress.add(page),
        ),
      ),
    );
    await tester.pump();
    expect(book.started, [0, 1, 2]);

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    scroll.position.jumpTo(1600);
    await tester.pump();
    scroll.position.jumpTo(4800);
    await tester.pump();
    expect(book.started, [0, 1, 2]);
    expect(frames, isEmpty);
    expect(progress.where((page) => page != 0), isEmpty);

    // Each unloaded item is 240 px high. At 4800 px the new viewport is near
    // page 20; requests from both earlier viewports should have been released.
    // Finish one old read without making any current image ready, so progress
    // and focus cannot hide a queue-ordering bug by changing generations.
    book.finish(1);
    await tester.pump();
    expect(book.started, hasLength(4));
    expect(book.started.last, inInclusiveRange(18, 24));
    expect(frames, isEmpty);
    expect(progress.where((page) => page != 0), isEmpty);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _decodeImages(WidgetTester tester) async {
  final elements = tester.elementList(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final element in elements) {
      Object? failure;
      await precacheImage(
        (element.widget as Image).image,
        element,
        onError: (error, _) => failure = error,
      ).timeout(const Duration(seconds: 5));
      if (failure != null) throw StateError('Image decode failed: $failure');
    }
  });
  await tester.pump();
}

class _OversizedDocument implements ComicDocument {
  // Real decodable PNG plus padding, just over the encoded cache's 32 MiB
  // budget. The raster is tiny; this isolates repeated file reads from image
  // decoding and does not allocate a high-resolution test surface.
  final bytes = Uint8List(32 * 1024 * 1024 + 1)
    ..setAll(0, img.encodePng(img.Image(width: 2, height: 4)));
  int reads = 0;
  bool closed = false;

  @override
  DocumentId get id => const DocumentId('oversized-page');
  @override
  String get fingerprint => 'oversized-page';
  @override
  int get pageCount => 1;
  @override
  List<ComicPage> get pages => [pageAt(0)];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: const PageId('oversized-page-0'),
    index: index,
    name: 'page.png',
    size: bytes.length,
    locator: SourcePageLocator(
      entryName: 'page.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: bytes.length,
      crc32: 0,
    ),
  );
  @override
  Future<Uint8List> readPage(int index) async {
    reads++;
    return bytes;
  }

  @override
  void close() => closed = true;
}

class _DelayedDocument implements ComicDocument {
  _DelayedDocument({this.sizes = const {}});
  final Map<int, int> sizes;
  final started = <int>[];
  final _pending = <int, Completer<Uint8List>>{};
  final _bytes = Uint8List.fromList(
    img.encodePng(img.Image(width: 2, height: 4)),
  );

  void finish(int page) => _pending.remove(page)!.complete(_bytes);

  void finishAll() {
    for (final request in _pending.values) {
      request.complete(_bytes);
    }
    _pending.clear();
  }

  @override
  DocumentId get id => const DocumentId('delayed-pages');
  @override
  String get fingerprint => 'delayed-pages';
  @override
  int get pageCount => 60;
  @override
  List<ComicPage> get pages => List.generate(pageCount, pageAt);
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('delayed-page-$index'),
    index: index,
    name: '$index.png',
    size: sizes[index] ?? _bytes.length,
    locator: SourcePageLocator(
      entryName: '$index.png',
      entryOccurrence: 0,
      archiveOrder: index,
      uncompressedSize: _bytes.length,
      crc32: 0,
    ),
  );
  @override
  Future<Uint8List> readPage(int index) {
    started.add(index);
    return (_pending[index] = Completer<Uint8List>()).future;
  }

  @override
  void close() {}
}

class _MeteredDocument extends _DelayedDocument
    implements RemoteReadThroughput {
  _MeteredDocument(this.recentBytesPerSecond, {super.sizes});
  @override
  final int recentBytesPerSecond;
}

class _FailedLastPage extends _DelayedDocument {
  _FailedLastPage(this.pageCount);
  bool available = false;
  @override
  final int pageCount;

  @override
  Future<Uint8List> readPage(int index) async {
    if (!available && index == pageCount - 1) throw StateError('Offline');
    return _bytes;
  }
}

class _FlakyDocument extends _DelayedDocument {
  _FlakyDocument({this.pageCount = 1});
  var attempts = 0;

  @override
  final int pageCount;

  @override
  Future<Uint8List> readPage(int index) async {
    if (index != 0) return _bytes;
    if (++attempts == 1) throw StateError('Temporary read failure');
    if (attempts == 2) throw const ComicPageUnavailable('网站图片加载超时，请重试。');
    return _bytes;
  }
}
