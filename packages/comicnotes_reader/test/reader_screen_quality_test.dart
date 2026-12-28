import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_reader/src/archive_image_quality.dart';
import 'package:comicnotes_reader/src/reader_page_viewport.dart';
import 'package:comicnotes_reader/src/reader_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  const mib = 1024 * 1024;
  test('automatic width uses per-page physical pixels', () {
    expect(archiveScreenWidth(400, 2, doublePage: false), 800);
    expect(archiveScreenWidth(400.5, 2, doublePage: false), 1024);
    expect(archiveScreenWidth(800, 2, doublePage: true), 800);
    expect(archiveScreenWidth(801, 2, doublePage: true), 1024);
  });

  test(
    'automatic quality avoids rendering small scans and guards big originals',
    () async {
      final book = _ScreenBook(pageCount: 5)
        ..pageBytes = [180 * 1024, 1200 * 1024, 256 * 1024, 2 * mib, 2 * mib]
        ..recentBytesPerSecond = 256 * 1024
        ..screenTransferBytesPerSecond = 5 * mib;
      expect(archiveOpeningWidth(book, 1024, pageBytes: 1200 * 1024), 1024);
      final policy = ArchiveImageQuality(book, 1024, automatic: true);
      expect(policy.estimatedRenditionBytes(1), isNull);
      expect(policy.isOriginal(await policy.read(0)), isTrue);
      expect(policy.widthOf(await policy.read(1, adjacentPage: 2)), 1024);
      expect(book.hints, isEmpty);
      expect(policy.estimatedRenditionBytes(2), isNull);
      expect(policy.estimatedRenditionBytes(3), 256 * 1024);
      book.fallback = true;
      expect(policy.isOriginal(await policy.read(3)), isTrue);
      expect(policy.estimatedRenditionBytes(4), isNull);
      book.recentBytesPerSecond = 4 * mib;
      expect(policy.isOriginal(await policy.read(4)), isTrue);
      expect(book.reads, [(0, 0), (1, 1024), (3, 1024), (3, 0), (4, 0)]);
    },
  );

  test(
    'small entries stay direct by default but honor a manual choice',
    () async {
      final book = _ScreenBook()
        ..pageBytes = [192 * 1024]
        ..recentBytesPerSecond = null;
      expect(archiveOpeningWidth(book, 800, pageBytes: 192 * 1024), 0);
      final policy = ArchiveImageQuality(book, 800, automatic: true);
      await policy.read(0);
      expect(policy.keepForMode(automatic: false), isFalse);
      final manual = ArchiveImageQuality(book, 800, automatic: false);
      await manual.read(0);
      expect(manual.keepForMode(automatic: true), isFalse);
      expect(book.reads, [(0, 0), (0, 800)]);
    },
  );

  testWidgets('manual and auto transitions honor actual small-page bytes', (
    tester,
  ) async {
    final book = _ScreenBook()..pageBytes = [180 * 1024];
    await _open(tester, book);
    await _settings(tester);
    await _select(tester, '高清');
    expect(_visibleBytes(tester, 0), same(book.images[1024]));
    await _select(tester, '自动');
    expect(_visibleBytes(tester, 0), same(book.images[0]));
    await _select(tester, '原图');
    expect(book.reads, [(0, 0), (0, 1024), (0, 0)]);
    await _close(tester);
  });

  testWidgets('a slow warm-up holds 800 in the recovery band', (tester) async {
    final book = _ScreenBook(pageCount: 2)..recentBytesPerSecond = 256 * 1024;
    await _open(
      tester,
      book,
      prepared: 800,
      initial: () => {0: book.images[800]!},
    );
    expect(book.reads, [(1, 800)]);
    await _close(tester);
  });

  for (final manual in [0, 1024]) {
    testWidgets('explicit $manual rejects an 800 handoff even at zero speed', (
      tester,
    ) async {
      final book = _ScreenBook()..recentBytesPerSecond = 0;
      await _open(
        tester,
        book,
        width: manual,
        prepared: 800,
        initial: () => {0: book.images[800]!},
      );
      expect(book.reads, [(0, manual)]);
      expect(_visibleBytes(tester, 0), same(book.images[manual]));
      await _close(tester);
    });
  }

  test('first read prefers measured transfer speed without a probe', () {
    final book = _ScreenBook()..recentBytesPerSecond = null;
    expect(archiveOpeningWidth(book, 800), 800);
    book.recentBytesPerSecond = 512 * 1024;
    expect(archiveOpeningWidth(book, 1024), 1024);
    book.screenTransferBytesPerSecond = 5 * mib;
    expect(archiveOpeningWidth(book, 1024), 0);
    book.recentBytesPerSecond = 2 * mib;
    book.screenTransferBytesPerSecond = 512 * 1024;
    expect(archiveOpeningWidth(book, 800), 800);
    book.screenTransferBytesPerSecond = null;
    expect(archiveOpeningWidth(book, 800), 0);
    expect(book.reads, isEmpty);
  });

  test(
    'low-rate auto uses 800 with hysteresis and ignores expired samples',
    () async {
      final book = _ScreenBook(pageCount: 8)..recentBytesPerSecond = null;
      expect(archiveOpeningWidth(book, 1024), 1024);
      final quality = ArchiveImageQuality(book, 1024, automatic: true);
      for (final (index, rate, width) in [
        (0, 192, 1024),
        (1, 191, 800),
        (2, 256, 800),
        (3, 319, 800),
        (4, 320, 1024),
        (5, 200, 1024),
        (6, 0, 800),
        (7, null, 1024),
      ]) {
        book.recentBytesPerSecond = rate == null ? null : rate * 1024;
        if (rate == 0) expect(archiveOpeningWidth(book, 1024), 800);
        final bytes = await quality.read(index);
        expect(quality.widthOf(bytes), width);
        expect(book.reads.last, (index, width));
      }
    },
  );

  testWidgets('weak auto retains 800 handoff, manual HD replaces it', (
    tester,
  ) async {
    final book = _ScreenBook()..recentBytesPerSecond = 112 * 1024;
    await _open(
      tester,
      book,
      prepared: 800,
      initial: () => {0: book.images[800]!},
    );
    await _settings(tester);
    await _select(tester, '节省流量');
    await _select(tester, '自动');
    expect(book.reads, isEmpty);
    await _select(tester, '高清');
    expect(_visibleBytes(tester, 0), same(book.images[1024]));
    await _select(tester, '自动');
    expect(book.reads, [(0, 1024), (0, 800)]);
    await _select(tester, '原图');
    expect(book.reads.last, (0, 0));
    await _close(tester);
  });

  test(
    'a slowdown is immediate, recovery needs sustained throughput',
    () async {
      final book = _ScreenBook(pageCount: 9)..recentBytesPerSecond = 2 * mib;
      final policy = ArchiveImageQuality(book, 1024, automatic: true);
      for (final (page, rate, expected) in [
        (0, 2 * mib, 0),
        (1, 900 * 1024, 0),
        (2, 512 * 1024, 1024),
        (3, 5 * mib, 1024),
        (4, 900 * 1024, 1024),
        (5, mib, 1024),
        (6, mib, 1024),
        (7, mib, 0),
        (8, null, 1024),
      ]) {
        book.recentBytesPerSecond = rate;
        final bytes = await policy.read(page);
        expect(book.reads.last, (page, expected));
        expect(policy.isOriginal(bytes), expected == 0);
      }
      expect(book.reads, hasLength(9));
    },
  );

  testWidgets('auto speed changes leave resident bytes and viewport intact', (
    tester,
  ) async {
    final book = _ScreenBook(pageCount: 12)
      ..screenTransferBytesPerSecond = 3 * mib;
    final progress = <int>[];
    await _open(tester, book, progress: progress);
    final viewport = tester.widget<ReaderPageViewport>(
      find.byType(ReaderPageViewport).first,
    );
    final cache = viewport.cache;
    expect(book.reads.first, (0, 0));
    expect(book.hints, isEmpty);
    book.screenTransferBytesPerSecond = 112 * 1024;
    expect(await cache.get(7), same(book.images[800]));
    book.screenTransferBytesPerSecond = 3 * mib;
    for (final page in [8, 9, 10]) {
      await cache.get(page);
    }
    await _settle(tester);
    expect(book.reads.last, (10, 0));
    expect(book.reads.where((read) => read.$1 == 0), [(0, 0)]);
    expect(_visibleBytes(tester, 0), same(book.images[0]));
    expect(
      tester
          .widget<ReaderPageViewport>(find.byType(ReaderPageViewport).first)
          .cache,
      same(cache),
    );
    expect(progress, [0]);
    await _close(tester);
  });

  testWidgets('manual high quality overrides an automatic original', (
    tester,
  ) async {
    final book = _ScreenBook()..screenTransferBytesPerSecond = 4 * mib;
    await _open(tester, book);
    await _settings(tester);
    await _select(tester, '高清');
    await _select(tester, '节省流量');
    await _select(tester, '自动');
    book.screenTransferBytesPerSecond = 112 * 1024;
    await _select(tester, '原图');
    expect(book.reads, [(0, 0), (0, 1024), (0, 800), (0, 0)]);
    expect(book.hints, isEmpty);
    await _close(tester);
  });

  testWidgets('original mode drops scaled lookahead but keeps a raw cover', (
    tester,
  ) async {
    final book = _ScreenBook(pageCount: 2);
    await _open(tester, book, prepared: 0, initial: () => {0: book.images[0]!});
    expect(book.reads, [(1, 1024)]);
    await _settings(tester);
    await _select(tester, '原图');
    expect(book.reads, [(1, 1024), (1, 0)]);
    expect(_visibleBytes(tester, 0), same(book.images[0]));
    expect(_visibleBytes(tester, 1), same(book.images[0]));
    await _close(tester);
  });

  testWidgets('hints use natural reading order and stop after one neighbor', (
    tester,
  ) async {
    final book = _ScreenBook(pageCount: 9)
      ..archiveOrders = [12, 7, 19, 9, 1, 2, 3, 4, 5];
    await _open(tester, book);
    await tester.pump(const Duration(seconds: 5));
    await _settle(tester);
    expect(book.reads.length, greaterThan(2));
    expect(book.hints, [(12, 7), (7, 19)]);
    await _close(tester);
  });

  for (final (choice, spread, layout, expected) in [
    (null, false, 'horizontal', 1024),
    (null, true, 'horizontal', 800),
    (null, true, 'continuous', 1024),
    (800, false, 'horizontal', 800),
    (1024, true, 'horizontal', 1024),
    (0, false, 'horizontal', 0),
  ]) {
    testWidgets('first read width=$choice spread=$spread layout=$layout', (
      tester,
    ) async {
      final book = _ScreenBook();
      await _open(tester, book, width: choice, spread: spread, layout: layout);
      expect(book.reads, [(0, expected)]);
      expect(_visibleBytes(tester, 0), same(book.images[expected]));
      await _close(tester);
    });
  }

  for (final (enabled, supported) in [(false, true), (true, false)]) {
    testWidgets('ordinary reads enabled=$enabled supported=$supported', (
      tester,
    ) async {
      final book = _ScreenBook(supported: supported);
      await _open(tester, book, online: enabled, width: 800);
      expect(book.reads, [(0, 0)]);
      await _settings(tester);
      expect(find.byKey(_quality), findsNothing);
      await _close(tester);
    });
  }

  for (final prepared in [0, 800, 1024]) {
    testWidgets('opening handoff consumes width $prepared only once', (
      tester,
    ) async {
      final book = _ScreenBook();
      var calls = 0;
      await _open(
        tester,
        book,
        prepared: prepared,
        initial: () {
          calls++;
          return {0: book.images[prepared]!};
        },
      );
      expect(calls, 1);
      expect(book.reads, isEmpty);
      expect(_visibleBytes(tester, 0), same(book.images[prepared]));
      tester.view.physicalSize = const Size(760, 1000);
      await _settle(tester);
      expect(calls, 1);
      expect(book.reads, prepared == 800 ? isEmpty : [(0, 800)]);
      expect(_visibleBytes(tester, 0), same(book.images[800]));
      await _close(tester);
    });
  }

  for (final width in [0, 1024]) {
    testWidgets('same-ID replacement owns a fresh opening spread at $width', (
      tester,
    ) async {
      final first = _ScreenBook();
      final next = _ScreenBook();
      await _open(tester, first, width: width);
      final viewport = find.byType(ReaderPageViewport);
      final old = tester.widget<ReaderPageViewport>(viewport);
      final oldImage = old.images[0];
      final oldCache = old.cache;
      var handoffs = 0;
      Future<void> rebuild() => _open(
        tester,
        next,
        width: width,
        prepared: width,
        initial: () {
          handoffs++;
          return {0: next.images[width]!};
        },
      );
      await rebuild();
      expect(handoffs, 1);
      expect(next.reads, isEmpty);
      final replacement = tester.widget<ReaderPageViewport>(viewport);
      expect(replacement.cache, isNot(same(oldCache)));
      expect(oldCache.cachedPages, 0);
      expect(replacement.images[0], isNot(same(oldImage)));
      expect(_visibleBytes(tester, 0), same(next.images[width]));
      await rebuild();
      expect(handoffs, 1);
      expect(
        tester.widget<ReaderPageViewport>(viewport).cache,
        same(replacement.cache),
      );
      await _close(tester);
    });
  }

  testWidgets('same-width replacement cancels old reads and uses new source', (
    tester,
  ) async {
    final delayed = Completer<void>();
    final first = _ScreenBook(pageCount: 2)..delay[1] = delayed;
    await _open(tester, first);
    final oldToken = first.tokens.last;
    final next = _ScreenBook(pageCount: 2);
    await _open(tester, next);
    expect(oldToken.isCancelled, isTrue);
    expect(first.closeCount, 1);
    expect(next.closeCount, 0);
    expect(next.reads, [(0, 1024), (1, 1024)]);
    delayed.complete();
    await _settle(tester);
    expect(_visibleBytes(tester, 0), same(next.images[1024]));
    expect(_visibleBytes(tester, 1), same(next.images[1024]));
    await _close(tester);
    expect(first.closeCount, 1);
    expect(next.closeCount, 1);
  });

  testWidgets(
    'same-ID lookup reopens without writing progress and uses its own layout',
    (tester) async {
      final progress = <int>[];
      await _open(tester, _ScreenBook(), progress: progress);
      expect(progress, [0]);
      final lookup = _ScreenBook();
      await tester.pumpWidget(
        MaterialApp(
          home: ComicReaderScreen(
            document: lookup,
            lookupOnly: true,
            prefetchRemotePages: true,
            preferences: const ReaderPreferences(doublePage: true),
            onProgressChanged: (page, completed) => progress.add(page),
          ),
        ),
      );
      await _settle(tester);
      expect(progress, [0]);
      expect(find.text('继续阅读'), findsOneWidget);
      expect(lookup.reads, [(0, 800)]);
      await _open(tester, _ScreenBook(), progress: progress);
      expect(progress, [0, 0]);
      expect(find.text('继续阅读'), findsNothing);
      await _close(tester);
    },
  );

  testWidgets('reopening a shorter document displays its own first page', (
    tester,
  ) async {
    await _open(tester, _ScreenBook(pageCount: 4), at: 3);
    final next = _ScreenBook();
    await _open(tester, next);
    expect(next.reads, [(0, 1024)]);
    expect(_visibleBytes(tester, 0), same(next.images[1024]));
    await _close(tester);
  });

  testWidgets('continuous reopening removes the old image while loading', (
    tester,
  ) async {
    final first = _ScreenBook();
    await _open(tester, first, layout: 'continuous');
    final pending = Completer<void>();
    final next = _ScreenBook()..delay[0] = pending;
    final frames = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: next,
          prefetchRemotePages: true,
          preferences: const ReaderPreferences(layout: 'continuous'),
          onPageFrameReady: (frame) => frames.add(frame.page),
        ),
      ),
    );
    await tester.pump();
    expect(next.reads, [(0, 1024)]);
    expect(find.byType(Image), findsNothing);
    expect(frames, isEmpty);
    pending.complete();
    await _settle(tester);
    expect(_visibleBytes(tester, 0), same(next.images[1024]));
    expect(frames, [0]);
    await _close(tester);
  });

  testWidgets(
    'switching display cancels stale lookahead and releases previews',
    (tester) async {
      final delayed = Completer<void>();
      final book = _ScreenBook(pageCount: 2)..delay[1] = delayed;
      final progress = <int>[];
      await _open(tester, book, progress: progress);
      final previous = tester
          .widget<ReaderPageScrubber>(find.byType(ReaderPageScrubber))
          .previews;
      expect(book.reads, [(0, 1024), (1, 1024)]);
      final token = book.tokens.last;
      tester.view.physicalSize = const Size(800, 1200);
      await _settle(tester);
      expect(token.isCancelled, isTrue);
      expect(book.reads, [(0, 1024), (1, 1024), (0, 800), (1, 800)]);
      expect(
        tester
            .widget<ReaderPageScrubber>(find.byType(ReaderPageScrubber))
            .previews,
        isNot(same(previous)),
      );
      await expectLater(previous.request(0).future, throwsStateError);
      delayed.complete();
      await _settle(tester);
      expect(_visibleBytes(tester, 1), same(book.images[800]));
      expect(progress, [0]);
      await _close(tester);
    },
  );

  testWidgets('a late first page cannot overwrite the visible rendition', (
    tester,
  ) async {
    final delayed = Completer<void>();
    final book = _ScreenBook()..delay[0] = delayed;
    _viewport(tester);
    final frames = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          prefetchRemotePages: true,
          onPageFrameReady: (frame) => frames.add(frame.page),
        ),
      ),
    );
    expect(book.reads, [(0, 1024)]);
    tester.view.physicalSize = const Size(760, 1050);
    book.delay.clear();
    await _settle(tester);
    expect(book.tokens.first.isCancelled, isTrue);
    expect(book.reads, [(0, 1024), (0, 800)]);
    delayed.complete();
    await _settle(tester);
    expect(_visibleBytes(tester, 0), same(book.images[800]));
    expect(frames, [0]);
    await _close(tester);
  });

  testWidgets(
    'volume quality preserves position and never changes preferences',
    (tester) async {
      final book = _ScreenBook(pageCount: 4);
      final writes = <ReaderPreferences>[];
      final progress = <int>[];
      await _open(tester, book, at: 2, writes: writes, progress: progress);
      final before = book.reads.length;
      await _settings(tester);
      await _select(tester, '高清');
      expect(book.reads, hasLength(before));
      for (final (label, width) in [('节省流量', 800), ('原图', 0), ('自动', 1024)]) {
        await _select(tester, label);
        expect(_visibleBytes(tester, 2), same(book.images[width]));
      }
      expect(writes, isEmpty);
      expect(progress, [2]);
      await _select(tester, '双页');
      expect(_visibleBytes(tester, 2), same(book.images[800]));
      await _select(tester, '单页');
      expect(_visibleBytes(tester, 2), same(book.images[1024]));
      expect(writes, hasLength(2));
      await _close(tester);
    },
  );

  testWidgets(
    'compact reading settings expose quality at a large text scale',
    (tester) async {
      tester.view.physicalSize = const Size(390, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final book = _ScreenBook();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: ComicReaderScreen(document: book, prefetchRemotePages: true),
        ),
      );
      await _settle(tester);
      await _settings(tester);
      expect(find.text('在线画质（仅本卷）'), findsOneWidget);
      await _select(tester, '高清');
      await _select(tester, '节省流量');
      expect(book.reads, [(0, 800), (0, 1024), (0, 800)]);
      await _close(tester);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('translation reads originals without replacing display bytes', (
    tester,
  ) async {
    final book = _ScreenBook();
    Uint8List? translated;
    await _open(
      tester,
      book,
      width: 800,
      translate: (request) async {
        translated = await request.readPage();
      },
    );
    await tester.tap(find.byTooltip('翻译'));
    await tester.pumpAndSettle();
    await _select(tester, '翻译当前页（原始整页）');
    expect(translated, same(book.images[0]));
    expect(_visibleBytes(tester, 0), same(book.images[800]));
    expect(book.reads, [(0, 800), (0, 0)]);
    await _close(tester);
  });

  for (final warmed in [false, true]) {
    testWidgets(
      'raw fallback is reused by translation and original mode (warmed=$warmed)',
      (tester) async {
        final book = _ScreenBook()..fallback = true;
        final opening = warmed ? await book.readForScreen(0, 800) : null;
        Uint8List? translated;
        await _open(
          tester,
          book,
          width: 800,
          prepared: warmed ? 800 : null,
          initial: opening == null ? null : () => {0: opening},
          translate: (request) async => translated = await request.readPage(),
        );
        expect(_visibleBytes(tester, 0), same(book.images[0]));
        await tester.tap(find.byTooltip('翻译'));
        await tester.pumpAndSettle();
        await _select(tester, '翻译当前页（原始整页）');
        expect(translated, same(book.images[0]));
        await _settings(tester);
        await _select(tester, '原图');
        expect(book.reads, [(0, 800), (0, 0)]);
        await _close(tester);
      },
    );
  }

  for (final prepared in [0, 1024]) {
    testWidgets(
      'translation after speed change uses true raw bytes (prepared=$prepared)',
      (tester) async {
        final book = _ScreenBook()
          ..recentBytesPerSecond = prepared == 0 ? null : 5 * mib;
        Uint8List? translated;
        await _open(
          tester,
          book,
          prepared: prepared,
          initial: () => {0: book.images[prepared]!},
          translate: (request) async => translated = await request.readPage(),
        );
        expect(book.reads, isEmpty);
        await tester.tap(find.byTooltip('翻译'));
        await tester.pumpAndSettle();
        await _select(tester, '翻译当前页（原始整页）');
        expect(translated, same(book.images[0]));
        expect(_visibleBytes(tester, 0), same(book.images[prepared]));
        expect(book.reads, prepared == 0 ? isEmpty : [(0, 0)]);
        await _close(tester);
      },
    );
  }
}

const _quality = ValueKey('reader-online-quality');

void _viewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _open(
  WidgetTester tester,
  _ScreenBook book, {
  int at = 0,
  int? width,
  int? prepared,
  bool spread = false,
  String layout = 'horizontal',
  bool online = true,
  Map<int, Uint8List> Function()? initial,
  List<int>? progress,
  List<ReaderPreferences>? writes,
  Future<void> Function(ReaderTranslationRequest)? translate,
}) async {
  _viewport(tester);
  await tester.pumpWidget(
    MaterialApp(
      home: ComicReaderScreen(
        document: book,
        prefetchRemotePages: online,
        initialPage: at,
        initialScreenWidth: width,
        preparedScreenWidth: prepared,
        takeInitialPages: initial,
        preferences: ReaderPreferences(
          doublePage: spread,
          layout: layout,
          turnEffect: 'none',
        ),
        onTranslate: translate,
        onProgressChanged: (page, completed) => progress?.add(page),
        onPreferencesChanged: writes?.add,
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  final elements = tester.elementList(find.byType(Image)).toList();
  await tester.runAsync(() async {
    for (final element in elements) {
      await precacheImage(
        (element.widget as Image).image,
        element,
      ).timeout(const Duration(seconds: 3));
    }
  });
  await tester.pumpAndSettle();
}

Future<void> _settings(WidgetTester tester) async {
  await tester.tap(find.byTooltip('阅读'));
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String label) async {
  final item = find.text(label);
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await _settle(tester);
}

Uint8List? _visibleBytes(WidgetTester tester, int page) => tester
    .widget<ReaderPageViewport>(find.byType(ReaderPageViewport).first)
    .cache
    .cachedPage(page);

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  expect(tester.takeException(), isNull);
}

class _ScreenBook
    implements
        ComicDocument,
        ArchiveScreenDocument,
        ArchiveScreenHintSource,
        ArchiveScreenTransfer,
        RemoteReadThroughput {
  _ScreenBook({this.pageCount = 1, this.supported = true});
  final bool supported;
  bool fallback = false;
  final images = {
    for (final width in [0, 800, 1024])
      width: Uint8List.fromList(img.encodePng(img.Image(width: 4, height: 8))),
  };
  final reads = <(int, int)>[];
  final hints = <(int, int)>[];
  List<int>? archiveOrders;
  List<int>? pageBytes;
  final tokens = <CancellationToken>[];
  final delay = <int, Completer<void>>{};
  @override
  int? recentBytesPerSecond = 256 * 1024;
  @override
  int? screenTransferBytesPerSecond;
  @override
  ArchiveScreenSource? get archiveScreenSource => supported ? this : null;
  @override
  Future<Uint8List?> readScreenEntryWithHint(
    SourcePageLocator locator,
    int width,
    SourcePageLocator adjacent, {
    CancellationToken? cancellation,
  }) {
    hints.add((locator.archiveOrder, adjacent.archiveOrder));
    return readScreenEntry(locator, width, cancellation: cancellation);
  }

  @override
  Future<Uint8List?> readScreenEntry(
    SourcePageLocator locator,
    int width, {
    CancellationToken? cancellation,
  }) async {
    final index =
        archiveOrders?.indexOf(locator.archiveOrder) ?? locator.archiveOrder;
    reads.add((index, width));
    if (cancellation != null) tokens.add(cancellation);
    if (delay[index] case final gate?) await gate.future;
    return fallback ? null : images[width];
  }

  @override
  DocumentId get id => const DocumentId('screen-book');
  @override
  String get fingerprint => 'original-cbz';
  @override
  final int pageCount;
  @override
  List<ComicPage> get pages => List.generate(pageCount, pageAt);
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  ComicPage pageAt(int index) => ComicPage(
    id: PageId('page-$index'),
    index: index,
    name: 'p$index.png',
    size: pageBytes?[index] ?? 300 * 1024,
    locator: SourcePageLocator(
      entryName: 'p$index.png',
      entryOccurrence: 0,
      archiveOrder: archiveOrders?[index] ?? index,
      uncompressedSize: pageBytes?[index] ?? 300 * 1024,
      crc32: 1,
    ),
  );
  @override
  Future<Uint8List> readPage(int index) async {
    reads.add((index, 0));
    return images[0]!;
  }

  int closeCount = 0;
  @override
  void close() => closeCount++;
}
