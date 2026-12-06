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
  final pixels = img.encodePng(img.Image(width: 32, height: 48));
  int closes = 0;

  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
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
      final next = find.byTooltip('下一页');
      await _until(tester, () => next.hitTestable().evaluate().isNotEmpty);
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
      Navigator.of(tester.element(finder)).pop();
      await tester.pumpAndSettle();
      await done;
    },
  );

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
