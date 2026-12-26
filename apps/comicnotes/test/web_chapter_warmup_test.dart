import 'dart:async';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_reader_route.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _Pages extends WebComicDocument {
  _Pages(String episode, int count)
    : super.website(
        'site',
        'book',
        episode,
        List.generate(count, (i) => 'https://example.org/$episode/$i.png'),
      );

  final reads = <int>[];
  Completer<void>? firstRead;
  final pixels = img.encodePng(img.Image(width: 32, height: 48));
  int closes = 0;

  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    if (index == 0 && firstRead != null) await firstRead!.future;
    return pixels;
  }

  @override
  CancellableComicPageRead get cancellablePageRead => (index, token) {
    token.throwIfCancelled();
    return readPage(index);
  };

  @override
  void close() {
    closes++;
    super.close();
  }
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 100; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Reader did not reach the expected state.');
}

void main() {
  for (final mode in ['single', 'spread', 'continuous']) {
    final width = mode == 'spread' ? 2 : 1;
    testWidgets(
      'both online turns keep the page and hidden controls through the swap ($mode)',
      (tester) async {
        final store = WebComicStore(null);
        final prefs = ReaderPreferencesStore()
          ..setDefaults(
            ReaderPreferences(
              doublePage: width == 2,
              coverAlone: false,
              layout: mode == 'continuous' ? 'continuous' : 'horizontal',
            ),
          );
        final fullscreen = ReaderFullscreenSession();
        addTearDown(store.close);
        addTearDown(prefs.dispose);
        addTearDown(fullscreen.close);
        final pages = [for (var i = 0; i < 3; i++) _Pages('$i', width)];
        final gate = pages[1].firstRead = Completer<void>();
        WebReaderChapter<int> chapter(int i) => WebReaderChapter(
          document: pages[i],
          title: 'book',
          label: '$i',
          next: i == 2 ? null : i + 1,
        );
        await tester.pumpWidget(const MaterialApp(home: Text('catalog')));
        final reading = openWebComicReader<int>(
          tester.element(find.text('catalog')),
          first: chapter(0),
          source: 'site',
          store: store,
          preferences: prefs,
          appPreferences: const AppPreferences(),
          fullscreen: fullscreen,
          load: (target, _) async => chapter(target),
        );
        final reader = find.byType(ComicReaderScreen);
        final image = find.descendant(
          of: reader,
          matching: find.byWidgetPredicate(
            (w) => w is RawImage && w.image != null,
          ),
        );
        await _until(tester, () => pages[1].reads.isNotEmpty);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        void checkFrame() {
          expect(image, findsNWidgets(width));
          expect(find.byType(AppBar), findsNothing);
        }

        checkFrame();
        for (final i in [1, 2]) {
          if (i == 2) {
            await _until(
              tester,
              () =>
                  pages[2].reads.length == width &&
                  PaintingBinding.instance.imageCache.pendingImageCount == 0,
            );
          }
          tester.widget<ComicReaderScreen>(reader).onNextVolume!();
          await tester.pump();
          checkFrame();
          expect(find.text('取消'), findsNothing);
          if (i == 1) {
            await tester.pump(const Duration(milliseconds: 180));
            checkFrame();
            expect(find.text('取消'), findsOneWidget);
            expect(store.recent('site').first['episode'], '0');
            gate.complete();
          }
          await _until(tester, () {
            checkFrame();
            if (i == 2) expect(find.text('取消'), findsNothing);
            return store.recent('site').first['episode'] == '$i';
          });
          expect(tester.widget<ComicReaderScreen>(reader).subtitle, '$i');
          expect(find.text('取消'), findsNothing);
          expect(pages[i].reads, [for (var n = 0; n < width; n++) n]);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(AppBar), findsOneWidget);
        Navigator.of(tester.element(reader)).pop();
        await tester.pumpAndSettle();
        await reading;
        expect(pages.map((doc) => doc.closes), [1, 1, 1]);
      },
    );
  }

  testWidgets(
    'Mac trackpad pull closes the online reader to its directory and keeps progress',
    (tester) async {
      const gestures = MethodChannel('comicnotes/reader-gestures');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(gestures, (call) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(gestures, null));
      Future<void> send(Map<String, Object> event) async {
        await messenger.handlePlatformMessage(
          gestures.name,
          gestures.codec.encodeMethodCall(MethodCall('gesture', event)),
          null,
        );
        await tester.pump();
      }

      final store = WebComicStore(null);
      final prefs = ReaderPreferencesStore()
        ..setDefaults(const ReaderPreferences(doublePage: false));
      final fullscreen = ReaderFullscreenSession();
      addTearDown(store.close);
      addTearDown(prefs.dispose);
      addTearDown(fullscreen.close);
      final document = _Pages('first', 6);
      var released = 0;
      await tester.pumpWidget(const MaterialApp(home: Text('作品目录')));
      final reading = openWebComicReader<String>(
        tester.element(find.text('作品目录')),
        first: WebReaderChapter(
          document: document,
          title: 'book',
          label: 'first',
          release: () => released++,
        ),
        source: 'site',
        store: store,
        preferences: prefs,
        appPreferences: const AppPreferences(),
        fullscreen: fullscreen,
        load: (_, _) => throw StateError('No adjacent chapter'),
      );
      // Begin loading before the route's first frame and reuse that read.
      expect(document.reads, [0]);
      final next = find.byTooltip('下一页');
      await _until(tester, () => next.hitTestable().evaluate().isNotEmpty);
      expect(document.reads.where((page) => page == 0), hasLength(1));
      await tester.tap(next);
      int savedPage() =>
          store.position('site', 'book', 'first', document.fingerprint).page;
      await _until(tester, () => savedPage() == 1);
      await tester.pumpAndSettle();
      final viewport = find.byKey(const ValueKey('reader-trackpad'));
      final center = tester.getCenter(viewport);
      final start = {
        'phase': 'began',
        'trackpad': true,
        'x': center.dx,
        'y': center.dy,
      };
      await send(start);
      await send({'phase': 'changed', 'dx': 0, 'dy': 32});
      await send({'phase': 'ended'});
      await tester.pumpAndSettle();
      expect(viewport, findsOneWidget);
      await send(start);
      await send({'phase': 'changed', 'dx': 0, 'dy': 110});
      final indicator = tester.widget<CircularProgressIndicator>(
        find.byKey(const ValueKey('reader-return-progress')),
      );
      expect(indicator.value, 1);
      expect(indicator.semanticsLabel, '松手关闭阅读器');
      expect(viewport, findsOneWidget);
      await send({'phase': 'ended'});
      await tester.pumpAndSettle();
      expect(find.text('作品目录'), findsOneWidget);
      expect(viewport, findsNothing);
      await reading;
      expect(savedPage(), 1);
      expect(released, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'only successive fast turns extend lookahead, and a rewind releases it',
    (tester) async {
      final store = WebComicStore(null);
      final prefs = ReaderPreferencesStore()
        ..setDefaults(const ReaderPreferences(doublePage: false));
      final fullscreen = ReaderFullscreenSession();
      addTearDown(store.close);
      addTearDown(prefs.dispose);
      addTearDown(fullscreen.close);
      await tester.pumpWidget(const MaterialApp(home: Text('catalog')));
      final starts = <CancellationToken>[];
      final done = openWebComicReader<String>(
        tester.element(find.text('catalog')),
        first: WebReaderChapter(
          document: _Pages('first', 16),
          title: 'book',
          label: 'first',
          next: 'second',
        ),
        source: 'site',
        store: store,
        preferences: prefs,
        appPreferences: const AppPreferences(),
        fullscreen: fullscreen,
        load: (_, token) async {
          starts.add(token);
          return WebReaderChapter(
            document: _Pages('second', 3),
            title: 'book',
            label: 'second',
          );
        },
      );
      final finder = find.byType(ComicReaderScreen);
      await _until(
        tester,
        () => finder.evaluate().isNotEmpty && store.recent('site').isNotEmpty,
      );
      await tester.pumpAndSettle();
      final reader = tester.widget<ComicReaderScreen>(finder);
      Future<void> frame(
        int from,
        int page,
        Duration interval, {
        Duration latency = Duration.zero,
      }) async {
        tester.binding.scheduleFrame();
        await tester.pump(interval);
        reader.onPageFrameReady!((
          fromPage: from,
          page: page,
          elapsed: latency,
        ));
      }

      const quick = Duration(milliseconds: 300), slow = Duration(seconds: 3);
      await frame(0, 8, quick); // A seek into the last eight pages.
      await frame(8, 9, slow);
      await frame(9, 10, quick);
      expect(starts, isEmpty);
      // The reader turned again after 300 ms; the network took the rest.
      await frame(
        10,
        11,
        const Duration(milliseconds: 2300),
        latency: const Duration(seconds: 2),
      );
      expect(
        starts,
        hasLength(1),
      ); // Five pages remain, including the current one.
      reader.onReadingPositionChanged!(7, false, null);
      expect(starts.single.isCancelled, isTrue);
      await frame(7, 13, quick);
      expect(starts, hasLength(2));
      tester.binding.handleMemoryPressure();
      expect(starts.last.isCancelled, isTrue);
      Navigator.of(tester.element(finder)).pop();
      await tester.pumpAndSettle();
      await done;
    },
  );

  testWidgets(
    'a cancelled manifest can finish late while retry opens the right chapter',
    (tester) async {
      final store = WebComicStore(null);
      final prefs = ReaderPreferencesStore()
        ..setDefaults(const ReaderPreferences(doublePage: false));
      final fullscreen = ReaderFullscreenSession();
      addTearDown(store.close);
      addTearDown(prefs.dispose);
      addTearDown(fullscreen.close);
      await tester.pumpWidget(const MaterialApp(home: Text('catalog')));
      final gate = Completer<void>();
      final lateResult = _Pages('late', 12), second = _Pages('second', 12);
      var attempts = 0;
      final reading = openWebComicReader<String>(
        tester.element(find.text('catalog')),
        first: WebReaderChapter(
          document: _Pages('first', 12),
          title: 'book',
          label: 'first',
          next: 'second',
        ),
        source: 'site',
        store: store,
        preferences: prefs,
        appPreferences: const AppPreferences(),
        fullscreen: fullscreen,
        load: (target, _) async {
          expect(target, 'second');
          final attempt = ++attempts;
          if (attempt == 1) await gate.future;
          if (attempt == 2 || attempt == 3) throw StateError('offline');
          return WebReaderChapter(
            document: attempt == 1 ? lateResult : second,
            title: 'book',
            label: target,
          );
        },
      );
      final finder = find.byType(ComicReaderScreen);
      ComicReaderScreen screen() => tester.widget<ComicReaderScreen>(finder);
      await _until(tester, () => store.recent('site').isNotEmpty);
      await tester.pumpAndSettle();
      screen().onNextVolume!();
      await tester.pump();
      expect(screen().volumeLoadingLabel, isNotNull);
      await tester.pump(const Duration(milliseconds: 180));
      await tester.tap(find.text('取消'));
      await tester.pump();
      expect(screen().volumeLoadingLabel, isNull);
      expect(find.text('重试'), findsNothing);
      // A failed chapter can queue a retry behind a download notice. A
      // second manual turn must not close the wrong SnackBar controller.
      ScaffoldMessenger.of(
        tester.element(finder),
      ).showSnackBar(const SnackBar(content: Text('下载完成')));
      screen().onNextVolume!();
      await tester.pumpAndSettle();
      expect(find.text('下载完成'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      screen().onNextVolume!();
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(store.recent('site').first['episode'], 'first');
      await tester.tap(find.text('重试'));
      await _until(
        tester,
        () => store.recent('site').first['episode'] == 'second',
      );
      gate.complete();
      await tester.pumpAndSettle();
      expect(attempts, 4);
      expect(lateResult.closes, 1);
      expect(lateResult.reads, isEmpty);
      expect(store.recent('site').first['episode'], 'second');
      Navigator.of(tester.element(finder)).pop();
      await tester.pumpAndSettle();
      await reading;
      expect(second.closes, 1);
    },
  );

  for (final turnEarly in [true, false]) {
    testWidgets(
      turnEarly
          ? 'turning promotes a slow spread without restarting its first page'
          : 'speculative double pages leave a connection for the current chapter',
      (tester) async {
        final store = WebComicStore(null);
        final prefs = ReaderPreferencesStore()
          ..setDefaults(
            const ReaderPreferences(doublePage: true, coverAlone: false),
          );
        final fullscreen = ReaderFullscreenSession();
        addTearDown(store.close);
        addTearDown(prefs.dispose);
        addTearDown(fullscreen.close);
        final gate = Completer<void>();
        final second = _Pages('second', 10)..firstRead = gate;
        await tester.pumpWidget(const MaterialApp(home: Text('catalog')));
        final reading = openWebComicReader<String>(
          tester.element(find.text('catalog')),
          first: WebReaderChapter(
            document: _Pages('first', 1),
            title: 'book',
            label: 'first',
            next: 'second',
          ),
          source: 'site',
          store: store,
          preferences: prefs,
          appPreferences: const AppPreferences(),
          fullscreen: fullscreen,
          load: (target, token) async =>
              WebReaderChapter(document: second, title: 'book', label: target),
        );
        await _until(tester, () => second.reads.isNotEmpty);
        expect(second.reads, [0]);
        final reader = find.byType(ComicReaderScreen);
        void turn() => tester.widget<ComicReaderScreen>(reader).onNextVolume!();
        if (turnEarly) {
          turn();
        } else {
          gate.complete();
        }
        await _until(tester, () => second.reads.length == 2);
        expect(second.reads, [0, 1]);
        expect(store.recent('site').single['episode'], 'first');
        if (turnEarly) {
          gate.complete();
        } else {
          turn();
        }
        await _until(
          tester,
          () => store.recent('site').first['episode'] == 'second',
        );
        expect(second.reads.where((i) => i < 2), [0, 1]);
        Navigator.of(tester.element(reader)).pop();
        await tester.pumpAndSettle();
        await reading;
      },
    );
  }

  for (final leave in [false, true]) {
    testWidgets(
      leave
          ? 'leaving during speculative load releases a late result'
          : 'next turn joins the active manifest and reuses its first screen',
      (tester) async {
        final store = WebComicStore(null);
        final prefs = ReaderPreferencesStore()
          ..setDefaults(const ReaderPreferences(doublePage: false));
        final fullscreen = ReaderFullscreenSession();
        addTearDown(store.close);
        addTearDown(prefs.dispose);
        addTearDown(fullscreen.close);
        final first = _Pages('first', 1), second = _Pages('second', 12);
        final manifest = Completer<void>();
        final starts = <CancellationToken>[];
        var opened = 0, released = 0;
        await tester.pumpWidget(const MaterialApp(home: Text('catalog')));
        final reading = openWebComicReader<String>(
          tester.element(find.text('catalog')),
          first: WebReaderChapter(
            document: first,
            title: 'book',
            label: 'first',
            next: 'second',
          ),
          source: 'site',
          store: store,
          preferences: prefs,
          appPreferences: const AppPreferences(),
          fullscreen: fullscreen,
          load: (target, token) async {
            starts.add(token);
            await manifest.future;
            return WebReaderChapter(
              document: second,
              title: 'book',
              label: target,
              onOpened: () => opened++,
              release: () => released++,
            );
          },
        );
        final reader = find.byType(ComicReaderScreen);
        await _until(tester, () => starts.isNotEmpty);
        expect(opened, 0);
        expect(store.recent('site').single['episode'], 'first');
        final nav = Navigator.of(tester.element(reader));
        if (leave) {
          nav.pop();
          await tester.pumpAndSettle();
          expect(starts.single.isCancelled, isTrue);
          manifest.complete();
        } else {
          tester.widget<ComicReaderScreen>(reader).onNextVolume!();
          await tester.pump();
          expect(starts, hasLength(1));
          expect(opened, 0);
          manifest.complete();
          await _until(tester, () => opened == 1);
          expect(starts, hasLength(1));
          expect(second.reads.where((i) => i == 0), hasLength(1));
          expect(store.recent('site').first['episode'], 'second');
          nav.pop();
        }
        await tester.pumpAndSettle();
        await reading;
        expect(first.closes, isPositive);
        expect(second.closes, 1);
        expect(released, 1);
        if (leave) {
          expect(opened, 0);
          expect(second.reads, isEmpty);
        }
      },
    );
  }
}
