import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_comic_reader_route.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_browser.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'web_comic_samples.dart';

// Only this opt-in suite uses real network requests in a widget test. Track
// clients created by Flutter's cover image provider as well as the sources.
class _Online extends HttpOverrides {
  final _clients = <HttpClient>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    _clients.add(client);
    return client;
  }

  void close() {
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }
}

void main() {
  const enabled = bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC');
  // Real sockets and codecs must be able to advance between pumps. The
  // simulated clock is useful for reproducing old runs, but can serialize
  // chunks of one transfer across dozens of artificial frames.
  const simulated = bool.fromEnvironment('MANJIAN_WEB_SIMULATED_CLOCK');
  if (enabled && !simulated) {
    LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
        LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  }
  final online = _Online();
  tearDownAll(online.close);
  const filter = String.fromEnvironment('MANJIAN_WEB_SITE');
  const websitesOnly = bool.fromEnvironment('MANJIAN_WEB_SITES_ONLY');
  if (enabled && websitesOnly && websiteSamples().isEmpty) {
    throw ArgumentError('Expected website samples.');
  }
  final cases = <(OfficialComicSite?, WebComicSample?)>[
    for (final site in websiteSamples()) (site, null),
  ];
  if (!websitesOnly && (filter.isEmpty || cases.isEmpty)) {
    for (final sample in nativeSamples()) {
      cases.add((null, sample));
    }
  }
  // Use one error zone for all frames. The live scheduler invokes callbacks
  // in the original test zone, including cancellation of a later warm-up.
  testWidgets(
    'live reader $filter',
    (tester) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = online;
      addTearDown(() => HttpOverrides.global = previous);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      if (!simulated) {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      for (final (website, sample) in cases) {
        await _measure(tester, website, sample, simulated);
      }
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _measure(
  WidgetTester tester,
  OfficialComicSite? website,
  WebComicSample? sample,
  bool simulated,
) async {
  final site = sample?.site;
  final name = website?.name ?? site!.name;
  final source = website?.sourceKey ?? site!.id;
  final store = WebComicStore(':memory:');
  final closeAfterReading = <FutureOr<void> Function()>[store.close];
  final prefs = ReaderPreferencesStore()
    ..setDefaults(const ReaderPreferences(doublePage: false));
  closeAfterReading.add(prefs.dispose);
  try {
    if (site == BuiltInWebSource.mangaDex) {
      store.saveSettings(source, {
        'language': 'en',
        'image_quality': 'Original',
      });
    }
    final resume =
        website == null && const bool.fromEnvironment('MANJIAN_WEB_RESUME');
    final timings = <String, Object>{
      'site': name,
      'clock': simulated ? 'simulated' : 'real',
      if (resume) 'resume': true,
    };
    final clock = Stopwatch()..start();
    Future<void> wait(String stage, bool Function() ready) async {
      while (clock.elapsed < const Duration(seconds: 25)) {
        await tester.pump(Duration(milliseconds: simulated ? 24 : 16));
        if (ready()) {
          timings[stage] = clock.elapsedMilliseconds;
          return;
        }
        if (find.text('重试').evaluate().isNotEmpty) {
          fail('Site or page error at $stage');
        }
        if (simulated) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 16)),
          );
        }
      }
      fail('Timed out at $stage');
    }

    Future<void>? reading;
    try {
      final List<String> chapters;
      if (website != null) {
        // The native website browser cannot run in flutter_tester. Use
        // only the first public URL observed in each selected chapter.
        // No synthetic directory or WebView time is reported.
        final urls = websiteFirstImages(website);
        final http = WebComicHttp.websiteImages();
        closeAfterReading.add(http.close);
        final fullscreen = ReaderFullscreenSession();
        closeAfterReading.add(fullscreen.close);
        chapters = ['0', '1', '2'];
        WebReaderChapter<String> chapter(String id) {
          final index = chapters.indexOf(id);
          return WebReaderChapter(
            document: WebComicDocument.website(source, 'sample', id, [
              urls[index],
            ], chapterHttp: http),
            title: name,
            label: id,
            next: index < 2 ? chapters[index + 1] : null,
          );
        }

        await tester.pumpWidget(
          MaterialApp(theme: CNTheme.light(), home: const Text('sample')),
        );
        clock.reset();
        reading = openWebComicReader<String>(
          tester.element(find.text('sample')),
          first: chapter(chapters.first),
          source: source,
          store: store,
          preferences: prefs,
          appPreferences: const AppPreferences(),
          fullscreen: fullscreen,
          load: (id, token) async => chapter(id),
        );
      } else {
        chapters = [sample!.first, sample.second, sample.third];
        if (resume) {
          store.remember(
            source,
            sample.id,
            sample.first,
            sample.title,
            '1',
            'sample',
            0,
          );
          clock.reset();
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: WebSourceEntry(
              title: site!.title,
              resume: resume ? store.history().single : null,
              openSession: () async => site.open(),
              browseCatalog: site.browseCatalog,
              store: store,
              preferences: prefs,
              appPreferences: const AppPreferences(),
            ),
          ),
        );
        if (!resume) {
          await wait(
            'homeMs',
            () =>
                find.byType(TextField).evaluate().isNotEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty &&
                (!site.browseCatalog ||
                    find.byType(ListView).evaluate().isNotEmpty),
          );
          await tester.enterText(find.byType(TextField), sample.query);
          final result = find.byWidgetPredicate(
            (w) => w is Text && w.data == sample.title,
          );
          clock.reset();
          await tester.testTextInput.receiveAction(TextInputAction.search);
          await wait(
            'searchMs',
            () =>
                result.evaluate().isNotEmpty &&
                find.byType(LinearProgressIndicator).evaluate().isEmpty,
          );
          await tester.ensureVisible(result.first);
          await tester.pump();
          clock.reset();
          await tester.tap(result.first);
          final read = find.text('开始阅读');
          await wait(
            'directoryMs',
            () => read.hitTestable().evaluate().isNotEmpty,
          );
          clock.reset();
          await tester.tap(read);
        }
      }
      final reader = find.byType(ComicReaderScreen);
      final image = find.descendant(
        of: reader,
        matching: find.byWidgetPredicate(
          (w) => w is RawImage && (w.image?.width ?? 0) > 200,
        ),
      );
      await wait('manifestMs', () => reader.evaluate().isNotEmpty);
      int gaps = 0, loadingFrames = 0;
      Future<void> frame(String key, String id) => wait(key, () {
        final visible = image.evaluate().isNotEmpty;
        if (key != 'firstMs') {
          if (!visible) gaps++;
          if (find
              .descendant(
                of: reader,
                matching: find.byType(CircularProgressIndicator),
              )
              .evaluate()
              .isNotEmpty) {
            loadingFrames++;
          }
        }
        return visible && store.recent(source).firstOrNull?['episode'] == id;
      });
      await frame('firstMs', chapters.first);
      if (!resume) {
        for (final (key, id) in [
          ('secondMs', chapters[1]),
          ('thirdMs', chapters[2]),
        ]) {
          final next = tester.widget<ComicReaderScreen>(reader).onNextVolume;
          expect(next, isNotNull);
          clock.reset();
          next!();
          await frame(key, id);
        }
        timings['turnFramesWithoutImage'] = gaps;
        timings['turnFramesWithSpinner'] = loadingFrames;
      }
    } finally {
      // ignore: avoid_print
      print('WEB_UI ${jsonEncode(timings)}');
      // A failed first image can leave the reading route open. Complete it
      // before disposing its navigator and awaiting the document shutdown.
      final active = find.byType(ComicReaderScreen);
      if (active.evaluate().isNotEmpty) {
        Navigator.of(tester.element(active)).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      // Expire the shared image provider's idle sockets in the test clock.
      if (simulated) await tester.pump(const Duration(seconds: 30));
      await reading;
      PaintingBinding.instance.imageCache.clear();
    }
  } finally {
    for (final close in closeAfterReading.reversed) {
      await close();
    }
  }
}
