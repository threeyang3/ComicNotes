import 'dart:convert';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/official_comic_reader.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_download.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

// Start at a fixed chapter selection. Unlike the download/resume suite the
// only warm data available to the next turn is what the reader itself keeps.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerWebsiteTurns();
}

void registerWebsiteTurns({Future<void> Function(WidgetTester)? setUpReader}) {
  const enabled = bool.fromEnvironment('MANJIAN_LIVE_WEB_COMIC');
  const filter = String.fromEnvironment('MANJIAN_WEB_SITE');
  final sites = OfficialComicSite.values.where(
    (site) => filter.isEmpty || filter == site.name,
  );
  if (enabled && sites.isEmpty) throw ArgumentError.value(filter);
  testWidgets(
    'website selection to first frame and two consecutive turns',
    (tester) async {
      await setUpReader?.call(tester);
      for (final site in sites) {
        await _read(tester, site);
      }
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

List<Uri> _chapters(OfficialComicSite site) => site.isCopyManga
    ? [
        for (final id in const [
          '9b31c1ca-855d-11ea-a879-00163e0ca5bd',
          '9b31e8ee-855d-11ea-a879-00163e0ca5bd',
          '9b32113e-855d-11ea-a879-00163e0ca5bd',
        ])
          site.home.resolve('/comic/yuekanshaonvyeqijun/chapter/$id'),
      ]
    : [
        for (final slot in [1, 2, 3])
          Uri.https(
            'www.twmanga.com',
            '/comic/chapter/yuanzun-weitianchuanmei_q3py2w/0_$slot.html',
          ),
      ];

Future<void> _read(WidgetTester tester, OfficialComicSite site) async {
  final chapters = _chapters(site);
  final store = WebComicStore(':memory:');
  final preferences = ReaderPreferencesStore()
    ..setDefaults(const ReaderPreferences(doublePage: false));
  final reader = find.byType(ComicReaderScreen);
  final pixels = find.descendant(
    of: reader,
    matching: find.byWidgetPredicate(
      (widget) => widget is RawImage && (widget.image?.width ?? 0) > 200,
    ),
  );
  final timings = <String, Object>{'site': site.name};
  final clock = Stopwatch();
  var gaps = 0;
  final route = <ModalRoute<dynamic>?>{};
  try {
    for (final (i, chapter) in chapters.indexed) {
      clock.reset();
      clock.start();
      if (i == 0) {
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: OfficialComicReader(
              site: site,
              store: store,
              start: chapter,
              readingGroup: [
                for (final (index, url) in chapters.indexed)
                  WebDownloadChapter(url.toString(), '${index + 1}'),
              ],
              preferences: preferences,
              appPreferences: const AppPreferences(),
            ),
          ),
        );
      } else {
        final turn = tester.widget<ComicReaderScreen>(reader).onNextVolume;
        expect(turn, isNotNull);
        turn!();
      }
      while (true) {
        await tester.pump(const Duration(milliseconds: 16));
        final visible = pixels.evaluate().isNotEmpty;
        if (i > 0 && !visible) gaps++;
        if (reader.evaluate().isNotEmpty) {
          timings.putIfAbsent('manifestMs', () => clock.elapsedMilliseconds);
        }
        final current = store.recent(site.sourceKey).firstOrNull;
        final url = Uri.tryParse(current?['chapter_url'] as String? ?? '');
        if (visible &&
            url != null &&
            site.matchesChapter(chapter, url) &&
            current?['page'] == 0) {
          timings[['firstMs', 'secondMs', 'thirdMs'][i]] =
              clock.elapsedMilliseconds;
          route.add(ModalRoute.of(tester.element(reader)));
          expect(
            tester.widget<ComicReaderScreen>(reader).document.pageCount,
            greaterThan(1),
          );
          break;
        }
        if (clock.elapsed >= const Duration(seconds: 50) ||
            find.text('重试').evaluate().isNotEmpty) {
          fail('Failed to open ${site.name} selection ${i + 1}');
        }
      }
    }
    timings['turnFramesWithoutImage'] = gaps;
    expect(route, hasLength(1));
    expect(route.single?.isCurrent, isTrue);
    expect(gaps, 0);
  } finally {
    debugPrint('WEB_DEVICE ${jsonEncode(timings)}');
    if (reader.evaluate().isNotEmpty) {
      Navigator.of(tester.element(reader)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    PaintingBinding.instance.imageCache.clear();
    preferences.dispose();
    store.close();
  }
}
