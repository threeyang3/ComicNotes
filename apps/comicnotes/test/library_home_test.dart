import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_home_feature.dart';
import 'package:comicnotes/features/library/library_series_views.dart';
import 'package:comicnotes/features/library/library_sort.dart';
import 'package:comicnotes/features/library/series_detail_screen.dart';
import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes/features/privacy/privacy_space_controller.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

LibraryEntry _entry(
  String seriesId,
  String documentId, {
  String? publicationId,
  String? seriesTitle,
  String? volumeTitle,
  String? edition,
  int? number,
  int addedDay = 1,
  int? readDay,
  int? pageIndex,
  bool completed = false,
  PublicationType type = PublicationType.volume,
}) => LibraryEntry(
  series: Series(id: SeriesId(seriesId), title: seriesTitle ?? seriesId),
  publication: Publication(
    id: PublicationId(publicationId ?? documentId),
    seriesId: SeriesId(seriesId),
    title: volumeTitle ?? '$documentId 卷册',
    type: type,
    number: number,
  ),
  document: Document(
    id: DocumentId(documentId),
    format: DocumentFormat.cbz,
    pageCount: 40,
    createdAt: DateTime.utc(2026, 1, addedDay),
  ),
  edition: edition,
  editionIsManual: edition != null,
  progress: readDay == null
      ? null
      : DocumentProgress(
          documentId: DocumentId(documentId),
          pageIndex: pageIndex ?? (completed ? 39 : 0),
          updatedAt: DateTime.utc(2026, 2, readDay),
          completed: completed,
        ),
);

class _CountingHomeCatalog extends SqliteLibraryCatalog {
  _CountingHomeCatalog(super.database);

  int browseReads = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    browseReads++;
    return super.summaryEntries;
  }
}

Widget _app(
  List<SeriesSummary> series, {
  bool phone = false,
  SeriesSummary? Function(SeriesSummary)? selectedReadingScope,
  Set<SeriesId> wanted = const {},
  ValueChanged<LibraryEntry>? onRead,
  ValueChanged<LibraryEntry>? onReadFromBeginning,
  ValueChanged<SeriesSummary>? onDetails,
  ValueChanged<SeriesSummary>? onToggle,
  VoidCallback? onLibrary,
  VoidCallback? onWantToRead,
  VoidCallback? onReading,
  VoidCallback? onCloseReading,
  VoidCallback? onRecent,
  Brightness brightness = Brightness.light,
  bool opening = false,
  HomeLayout layout = HomeLayout.coverShelves,
  double textScale = 1,
  double coverWidth = 160,
  bool showComicTitles = true,
  HomeProgressStyle progressStyle = HomeProgressStyle.bar,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: brightness == Brightness.dark ? CNTheme.dark() : CNTheme.light(),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
      child: LibraryHome(
        phone: phone,
        series: series,
        selectedReadingScope: selectedReadingScope,
        wantToRead: wanted,
        onRead: onRead ?? (_) {},
        onReadFromBeginning: onReadFromBeginning,
        onShowSeries: onDetails ?? (_) {},
        onToggleWantToRead: onToggle ?? (_) {},
        onShowLibrary: onLibrary ?? () {},
        onShowWantToRead: onWantToRead ?? () {},
        onShowReading: onReading ?? () {},
        onCloseReading: onCloseReading,
        onShowRecentAdded: onRecent ?? () {},
        opening: opening,
        layout: layout,
        coverWidth: coverWidth,
        showComicTitles: showComicTitles,
        progressStyle: progressStyle,
      ),
    ),
  ),
);

Finder _key(String value) => find.byKey(ValueKey(value));

void main() {
  test('Japanese labels do not rewrite edition identity or a custom title', () {
    final previous = AppLocale.current;
    addTearDown(() => AppLocale.current = previous);
    AppLocale.current = AppLanguage.ja;
    final entry = _entry(
      '星の旅',
      'one',
      volumeTitle: '第 2 卷',
      number: 2,
      edition: '日版',
    );
    expect(publicationDisplayTitle(entry.publication), '第2巻');
    expect(editionDisplayLabel(entry), '日本版');
    expect(editionIdentityLabel(entry), '日版');
    expect(
      publicationDisplayTitle(
        Publication(
          id: entry.publication.id,
          seriesId: entry.series.id,
          title: '第 2 卷',
          number: 2,
          hasDisplayTitle: true,
        ),
      ),
      '第 2 卷',
    );
    AppLocale.current = AppLanguage.zh;
    expect(publicationDisplayTitle(entry.publication), '第 2 卷');
    expect(editionDisplayLabel(entry), '日版');
  });

  for (final target in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.iOS,
    TargetPlatform.android,
  ]) {
    testWidgets(
      'localized volume on home after switching back from Chinese on $target',
      (tester) async {
        final previous = AppLocale.current;
        addTearDown(() => AppLocale.current = previous);
        tester.view.physicalSize = switch (target) {
          TargetPlatform.macOS ||
          TargetPlatform.windows => const Size(1240, 820),
          _ => const Size(360, 780),
        };
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.localesTestValue = [const Locale('ja', 'JP')];
        addTearDown(tester.platformDispatcher.clearLocalesTestValue);
        final prefs = AppPreferencesStore();
        addTearDown(prefs.dispose);
        final entry = _entry(
          '星の旅',
          'jp',
          number: 2,
          volumeTitle: '第 2 巻',
          readDay: 1,
          pageIndex: 4,
        );
        final catalog = MemoryLibraryCatalog([entry]);
        await tester.pumpWidget(
          ComicNotesApp(catalog: catalog, appPreferences: prefs),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('第2巻'), findsWidgets);
        prefs.setLanguage(AppLanguagePreference.zh);
        await tester.pumpAndSettle();
        expect(find.textContaining('第 2 卷'), findsWidgets);
        prefs.setLanguage(AppLanguagePreference.ja);
        await tester.pumpAndSettle();
        expect(find.textContaining('第 2 卷'), findsNothing);
        expect(find.textContaining('第2巻'), findsWidgets);
        expect(entry.publication.title, '第 2 巻');
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(target),
    );
  }

  test(
    'series sorting preserves read ties and checks all editions for additions',
    () {
      final entries = [
        _entry('b', 'B', addedDay: 12, readDay: 8),
        _entry('a', 'A', addedDay: 4, readDay: 8),
        _entry('c', 'C1', publicationId: 'C', addedDay: 1),
        _entry('d', 'D', addedDay: 11),
        _entry('c', 'C2', publicationId: 'C', addedDay: 15),
      ];
      final summaries = summarizeSeries(entries);
      List<String> order(LibrarySort sort) => sort
          .sortSeries([...summaries])
          .map((item) => item.series.id.value)
          .toList();
      expect(order(LibrarySort.recentRead), ['a', 'b', 'c', 'd']);
      expect(order(LibrarySort.recentAdded), ['c', 'b', 'd', 'a']);
      expect(order(LibrarySort.title), ['a', 'b', 'c', 'd']);
      entries.sort(LibrarySort.recentRead.compareEntries);
      expect(entries.map((entry) => entry.document.id.value), [
        'A',
        'B',
        'C2',
        'D',
        'C1',
      ]);
    },
  );

  testWidgets(
    'home reuses committed library rows during resize and preference changes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = _CountingHomeCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      catalog.add(_entry('first', 'file-1'));
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      final firstReads = catalog.browseReads;
      expect(firstReads, greaterThan(0));

      for (var i = 0; i < 4; i++) {
        tester.view.physicalSize = Size(1280.0 + i * 42, 900);
        await tester.pumpAndSettle();
      }
      expect(catalog.browseReads, firstReads, reason: 'window resizing');
      for (var i = 0; i < 4; i++) {
        preferences.setSidebarCollapsed(i.isEven);
        await tester.pumpAndSettle();
      }
      expect(catalog.browseReads, firstReads);

      catalog.add(_entry('second', 'file-2'));
      await tester.pumpAndSettle();
      final home = tester.widget<LibraryHome>(find.byType(LibraryHome));
      expect(home.series.map((item) => item.series.title), contains('second'));
      expect(catalog.browseReads, firstReads + 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'management sorts and resizes reuse committed rows until a library change',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = sqlite3.openInMemory();
      final catalog = _CountingHomeCatalog(db);
      addTearDown(catalog.close);
      catalog.add(_entry('Zebra', 'file-1', addedDay: 2));
      catalog.add(_entry('Albatross', 'file-2'));
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.pumpAndSettle();
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      Iterable<String> titles() => tester
          .widget<LibrarySeriesGrid>(find.byType(LibrarySeriesGrid))
          .series
          .map((s) => s.series.title);
      final initial = catalog.browseReads;
      for (final label in ['书名', '最近添加']) {
        await tester.tap(find.byTooltip('书库选项'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        expect(catalog.browseReads, initial);
        expect(
          titles(),
          label == '书名' ? ['Albatross', 'Zebra'] : ['Zebra', 'Albatross'],
        );
      }
      db.execute('BEGIN');
      db.execute("UPDATE series SET title='Temporary' WHERE id='Zebra'");
      tester.view.physicalSize = const Size(1300, 900);
      await tester.pumpAndSettle();
      expect(titles(), ['Zebra', 'Albatross']);
      expect(catalog.browseReads, initial);
      db.execute('ROLLBACK');
      await tester.pumpAndSettle();
      expect(titles(), ['Zebra', 'Albatross']);
      final afterRollback = catalog.browseReads;
      db.execute("UPDATE series SET title='New title' WHERE id='Zebra'");
      await tester.pumpAndSettle();
      expect(titles(), ['New title', 'Albatross']);
      expect(catalog.browseReads, afterRollback + 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  const capture = bool.fromEnvironment('UI_CAPTURE');
  setUpAll(() async {
    if (capture) {
      final latin = FontLoader('.AppleSystemUIFont')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File('/System/Library/Fonts/SFNS.ttf').readAsBytesSync(),
            ),
          ),
        );
      final chinese = FontLoader('PingFang SC')
        ..addFont(
          Future.value(
            ByteData.sublistView(
              File(
                '/System/Library/Fonts/STHeiti Medium.ttc',
              ).readAsBytesSync(),
            ),
          ),
        );
      await latin.load();
      await chinese.load();
      final material = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      final cupertino = FontLoader('packages/cupertino_icons/CupertinoIcons')
        ..addFont(
          rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
        );
      await material.load();
      await cupertino.load();
    }
  });
  testWidgets('continue prefers unfinished progress in the same edition', (
    tester,
  ) async {
    final resume = _entry(
      'A',
      'a-resume',
      publicationId: 'a-publication',
      readDay: 4,
      pageIndex: 6,
    );
    final data = summarizeSeries([
      _entry('A', 'a-unread'),
      _entry('A', 'a-older', readDay: 2),
      resume,
      _entry(
        'A',
        'a-finished-edition',
        publicationId: 'a-publication',
        readDay: 10,
        completed: true,
      ),
      _entry('B', 'b-reading', readDay: 5),
      _entry('C', 'c-finished', readDay: 6, completed: true),
      _entry('D', 'd-unread'),
    ]);
    expect(data.first.lastRead!.document.id.value, 'a-finished-edition');
    LibraryEntry? opened;
    await tester.pumpWidget(_app(data, onRead: (entry) => opened = entry));
    expect(_key('home-reading:A'), findsOneWidget);
    expect(_key('home-reading:B'), findsOneWidget);
    expect(_key('home-reading:C'), findsNothing);
    expect(_key('home-reading:D'), findsNothing);
    expect(
      tester.getTopLeft(_key('home-reading:A')).dx,
      lessThan(tester.getTopLeft(_key('home-reading:B')).dx),
    );
    final cover = tester.widget<ComicCover>(
      find.descendant(
        of: _key('home-reading:A'),
        matching: find.byType(ComicCover),
      ),
    );
    expect(cover.document.id.value, 'a-resume');
    final resumeCard = _key('home-reading:A');
    expect(
      find.descendant(of: resumeCard, matching: find.byTooltip('a-resume 卷册')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: resumeCard, matching: find.text('7 / 40')),
      findsOneWidget,
    );
    await tester.tap(_key('home-reading-open:A'));
    expect(opened, same(resume));
    expect(opened!.progress!.pageIndex, 6);
    expect(tester.takeException(), isNull);
  });

  testWidgets('completed volume offers the next volume on the home shelf', (
    tester,
  ) async {
    final first = _entry('A', 'one', number: 1, readDay: 7, completed: true);
    final next = _entry('A', 'two', number: 2);
    LibraryEntry? opened;
    await tester.pumpWidget(
      _app(summarizeSeries([first, next]), onRead: (value) => opened = value),
    );

    final card = _key('home-reading:A');
    expect(
      find.descendant(of: card, matching: find.text('下一卷 · 第 2 卷')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byType(CNProgressBar)),
      findsNothing,
    );
    await tester.tap(_key('home-reading-open:A'));
    expect(opened, same(next));

    final finished = _entry('A', 'two', number: 2, readDay: 8, completed: true);
    await tester.pumpWidget(_app(summarizeSeries([first, finished])));
    expect(card, findsNothing);
  });

  testWidgets(
    'recent shelf counts unread publications in the selected reading scope',
    (tester) async {
      final reading = [
        _entry('A', 'read', number: 1, readDay: 1, completed: true),
        _entry('A', 'current', number: 2, readDay: 2, pageIndex: 8),
        _entry('A', 'new', number: 3, publicationId: 'third'),
        _entry('A', 'copy', number: 3, publicationId: 'third'),
      ];
      final series = summarizeSeries([
        ...reading,
        _entry('A', 'extra', type: PublicationType.special),
        _entry('A', 'other-edition', number: 4, edition: '日版'),
        _entry('B', 'art', type: PublicationType.artbook),
        _entry('C', 'done', completed: true, readDay: 3),
      ]);
      await tester.pumpWidget(
        _app(
          series,
          wanted: {const SeriesId('B')},
          selectedReadingScope: (item) => item.series.id.value == 'A'
              ? summarizeSeries(reading).single
              : null,
        ),
      );
      Finder inside(String id, String text) => find.descendant(
        of: _key('home-recent-added:$id'),
        matching: find.text(text),
      );
      expect(inside('A', '未读 1 卷'), findsOneWidget);
      expect(inside('B', '未读'), findsOneWidget);
      expect(inside('B', '1 册'), findsOneWidget);
      expect(inside('C', '未读 1 卷'), findsNothing);
      expect(
        tester.getTopLeft(_key('home-show-recent-added')).dy,
        lessThan(tester.getTopLeft(_key('home-show-want-to-read')).dy),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'phone focus keeps all reading reachable and recent visible in Japanese ($brightness)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final language = AppLocale.current;
        addTearDown(() => AppLocale.current = language);
        AppLocale.current = AppLanguage.ja;
        final entries = [
          _entry('A', 'first', number: 1, readDay: 14, completed: true),
          _entry('A', 'next', number: 2, addedDay: 15),
          for (var i = 1; i <= 10; i++)
            _entry('Story $i', 'book-$i', readDay: i),
        ];
        var expanded = false;
        LibraryEntry? opened;
        await tester.pumpWidget(
          _app(
            summarizeSeries(entries),
            phone: true,
            brightness: brightness,
            layout: HomeLayout.readingFocus,
            textScale: 1.8,
            coverWidth: 124,
            onReading: () => expanded = true,
            onReadFromBeginning: (entry) => opened = entry,
          ),
        );
        final heading = _key('home-show-reading');
        expect(
          find.descendant(of: heading, matching: find.text('11')),
          findsOneWidget,
        );
        expect(_key('home-reading:Story 9'), findsOneWidget);
        expect(_key('home-reading:Story 8'), findsNothing);
        await tester.tap(heading);
        expect(expanded, isTrue);
        final next = find.widgetWithText(FilledButton, '次の巻を読む');
        await tester.ensureVisible(next);
        await tester.tap(next);
        expect(opened, same(entries[1]));
        final unread = find.text('未読 1 巻');
        await tester.ensureVisible(unread);
        await tester.pumpAndSettle();
        expect(unread.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'expanded reading keeps the shelf order and starts only new volumes from page one',
    (tester) async {
      tester.view.physicalSize = const Size(400, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final series = summarizeSeries([
        _entry('B', 'progress', readDay: 9, pageIndex: 12),
        _entry('A', 'finished', number: 1, readDay: 9, completed: true),
        _entry('A', 'next', number: 2),
        for (var i = 1; i <= 7; i++)
          _entry('story-$i', 'resumed-$i', readDay: i),
      ]);
      final opened = <String>[];
      await tester.pumpWidget(
        _app(
          series,
          onCloseReading: () {},
          onRead: (entry) => opened.add('resume:${entry.progress!.pageIndex}'),
          onReadFromBeginning: (entry) =>
              opened.add('start:${entry.document.id.value}'),
        ),
      );
      expect(
        tester.getTopLeft(_key('home-reading:A')).dy,
        lessThan(tester.getTopLeft(_key('home-reading:B')).dy),
      );
      await tester.tap(_key('home-reading-open:A'));
      await tester.tap(_key('home-reading-open:B'));
      expect(opened, ['start:next', 'resume:12']);
      await tester.scrollUntilVisible(
        _key('home-reading:story-1'),
        300,
        scrollable: find.descendant(
          of: _key('home-reading-list'),
          matching: find.byType(Scrollable),
        ),
      );
      expect(_key('home-reading:story-1').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'opening all reading preserves the chosen edition, visibility and live progress',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final privacyStore = PrivateLibraryStore();
      addTearDown(privacyStore.dispose);
      final privacy = PrivacySpaceController(store: privacyStore);
      addTearDown(privacy.dispose);
      expect(
        await tester.runAsync(
          () => privacy.setup('123456', createPrivacyRecoveryCode()),
        ),
        isTrue,
      );
      privacy.setHidden(const SeriesId('private'), true);
      privacy.lock();
      final prefs = AppPreferencesStore()
        ..setShowArtbookSection(false)
        ..setSeriesReadingEdition('A', '["日版"]');
      addTearDown(prefs.dispose);
      catalog
        ..add(_entry('A', 'tw', number: 1, readDay: 10, edition: '台版'))
        ..add(
          _entry(
            'A',
            'jp-first',
            number: 1,
            readDay: 7,
            completed: true,
            edition: '日版',
          ),
        )
        ..add(_entry('A', 'jp-next', number: 2, edition: '日版'))
        ..add(_entry('finished', 'done', readDay: 11, completed: true))
        ..add(_entry('private', 'secret', readDay: 12))
        ..add(
          _entry(
            'hidden',
            'artbook',
            readDay: 13,
            type: PublicationType.artbook,
          ),
        );
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: prefs,
          privacy: privacy,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('下一卷 · 第 2 卷'), findsOneWidget);
      await tester.tap(_key('home-show-reading'));
      await tester.pumpAndSettle();
      expect(_key('home-reading-list'), findsOneWidget);
      expect(find.byType(HomeResumeCard), findsOneWidget);
      expect(find.text('下一卷 · 第 2 卷'), findsOneWidget);
      expect(_key('home-reading:private'), findsNothing);
      expect(_key('home-reading:hidden'), findsNothing);
      expect(_key('home-reading:finished'), findsNothing);
      catalog.updateProgress(
        _entry('A', 'jp-next', readDay: 14, completed: true).progress!,
      );
      await tester.pumpAndSettle();
      expect(find.byType(HomeResumeCard), findsNothing);
      expect(find.text('从书库打开一本漫画，下次就能从这里继续。'), findsOneWidget);
      prefs.setSeriesReadingEdition('A', '["台版"]');
      await tester.pumpAndSettle();
      expect(find.byType(HomeResumeCard), findsOneWidget);
      expect(find.text('下一卷 · 第 2 卷'), findsNothing);
      privacyStore.setHidden(const SeriesId('A'), true);
      await tester.pumpAndSettle();
      expect(find.byType(HomeResumeCard), findsNothing);
      privacyStore.setHidden(const SeriesId('A'), false);
      await tester.pumpAndSettle();
      expect(find.byType(HomeResumeCard), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_key('home-show-reading'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'Android back restores the expanded shelf after search, then returns home',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ComicNotesApp(
          androidTablet: true,
          catalog: MemoryLibraryCatalog([_entry('A', 'progress', readDay: 1)]),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('home-show-reading'));
      await tester.pumpAndSettle();
      await tester.tap(_key('library-search-button'));
      await tester.pumpAndSettle();
      expect(_key('global-search-field'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_key('home-reading-list'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_key('home-show-reading'), findsOneWidget);
      await tester.tap(_key('home-show-reading'));
      await tester.pumpAndSettle();
      await tester.tap(_key('home-reading-back'));
      await tester.pumpAndSettle();
      expect(_key('home-show-reading'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'desktop home aligns its resume shelf and keeps wanted navigation',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final resumable = [
        for (var index = 6; index >= 1; index--)
          _entry(
            'story-$index',
            'resume-$index',
            seriesTitle: '漫游纪事 $index',
            volumeTitle: '第 2 卷',
            addedDay: index,
            readDay: index,
            pageIndex: 13,
          ),
      ];
      final latest = resumable.first;
      final queued = _entry('queued', 'unread', addedDay: 10);
      final data = summarizeSeries([
        _entry(
          latest.series.id.value,
          'earlier-edition',
          seriesTitle: latest.series.title,
          readDay: 1,
        ),
        ...resumable,
        queued,
      ]);
      LibraryEntry? opened;
      var wantedVisits = 0;
      Future<void> render(Set<SeriesId> wanted) async {
        await tester.pumpWidget(
          _app(
            data,
            wanted: wanted,
            onRead: (entry) => opened = entry,
            onWantToRead: () => wantedVisits++,
          ),
        );
        await tester.pumpAndSettle();
      }

      await render({latest.series.id, queued.series.id});
      final shelf = _key('home-shelf-reading');
      expect(
        find.descendant(of: shelf, matching: find.byType(HomeResumeCard)),
        findsNWidgets(resumable.length),
      );
      final shelfBounds = tester.getRect(shelf);
      final cards = [
        for (final entry in resumable)
          tester.getRect(_key('home-reading:${entry.series.id.value}')),
      ];
      expect(
        cards.where(
          (card) =>
              card.left >= shelfBounds.left - .5 &&
              card.right <= shelfBounds.right + .5,
        ),
        hasLength(3),
      );
      final partial = cards[3].intersect(shelfBounds);
      expect(partial.width, inExclusiveRange(0, cards[3].width));
      expect(cards[4].overlaps(shelfBounds), isFalse);
      expect(cards.first.left, closeTo(shelfBounds.left, .5));
      for (final anchor in [
        'home-show-reading',
        'home-show-want-to-read',
        'home-show-recent-added',
        'home-want-to-read-open:queued',
        'home-recent-added-open:queued',
      ]) {
        expect(
          tester.getTopLeft(_key(anchor)).dx,
          closeTo(cards.first.left, .5),
        );
      }
      expect(_key('home-want-to-read:story-6'), findsNothing);
      expect(_key('home-recent-added:story-6'), findsOneWidget);

      final first = _key('home-reading-open:story-6');
      Finder inside(Finder matching) =>
          find.descendant(of: first, matching: matching);
      expect(inside(find.text(latest.series.title)), findsOneWidget);
      expect(inside(find.textContaining('35%')), findsOneWidget);
      expect(
        tester.widget<CNProgressBar>(inside(find.byType(CNProgressBar))).value,
        closeTo(latest.progressFraction, .0001),
      );
      await tester.tap(inside(find.byTooltip('继续阅读')));
      expect(opened, same(latest));

      await render({latest.series.id});
      expect(_key('home-shelf-want-to-read'), findsNothing);
      await tester.tap(_key('home-show-want-to-read'));
      expect(wantedVisits, 1);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'Android tablet home keeps resume cards and activity in split windows',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final resumed = _entry('resumed', 'volume', readDay: 2, pageIndex: 13);
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog([resumed]),
          appPreferences: preferences,
          androidTablet: true,
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byType(HomeResumeCard);
      final activity = _key('home-activity-summary');
      final shelf = _key('home-shelf-reading');
      final details = find.descendant(
        of: card,
        matching: find.byTooltip('查看作品详情'),
      );
      expect(card, findsOneWidget);
      expect(activity, findsOneWidget);
      expect(find.textContaining('14 / 40'), findsOneWidget);
      expect(tester.getSize(details), const Size.square(44));
      expect(tester.getRect(card).width, greaterThan(300));

      tester.view.physicalSize = const Size(600, 860);
      preferences.setHomeProgressStyle(HomeProgressStyle.percentage);
      await tester.pumpAndSettle();
      expect(find.textContaining('35%'), findsWidgets);
      expect(tester.widget<HomeResumeCard>(card).progress, isNull);
      expect(
        tester.getRect(card).right,
        lessThanOrEqualTo(tester.getRect(shelf).right),
      );
      expect(
        tester.getRect(activity).top,
        greaterThan(tester.getRect(card).bottom),
      );
      expect(details.hitTestable(), findsOneWidget);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.byType(SeriesDetailScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'refreshed desktop shelves handle persisted legacy home preferences',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final directory = Directory.systemTemp.createTempSync(
        'manjian-home-prefs-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/preferences.json')
        ..writeAsStringSync('''{
          "homeLayout": "coverShelves",
          "showHomeComicTitles": false,
          "homeProgressStyle": "percentage"
        }''');
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      final resumed = _entry(
        'resumed',
        'reading-volume',
        seriesTitle: '纸上的远航',
        readDay: 2,
        pageIndex: 23,
      );
      final queued = _entry('queued', 'unread-volume', seriesTitle: '薄雾档案');
      final data = summarizeSeries([resumed, queued]);
      Future<void> show() async {
        await tester.pumpWidget(
          _app(
            data,
            wanted: {queued.series.id},
            layout: preferences.value.homeLayout,
            showComicTitles: preferences.value.showHomeComicTitles,
            progressStyle: preferences.value.homeProgressStyle,
          ),
        );
        await tester.pumpAndSettle();
      }

      Finder inCard(String id, Finder child) =>
          find.descendant(of: _key(id), matching: child);
      await show();
      for (final id in ['home-reading:resumed', 'home-recent-added:resumed']) {
        expect(inCard(id, find.text(resumed.series.title)), findsOneWidget);
        final progress = tester.widget<CNProgressBar>(
          inCard(id, find.byType(CNProgressBar)),
        );
        expect(progress.value, closeTo(resumed.progressFraction, .0001));
        expect(progress.height, inInclusiveRange(1, 4));
      }
      expect(
        inCard('home-want-to-read:queued', find.text(queued.series.title)),
        findsOneWidget,
      );
      expect(
        inCard('home-want-to-read:queued', find.byType(CNProgressBar)),
        findsNothing,
      );

      preferences.setHomeLayout(HomeLayout.compactList);
      await show();
      expect(find.byType(HomeResumeCard), findsNothing);
      expect(inCard('home-reading:resumed', find.text('60%')), findsOneWidget);
      expect(
        inCard('home-reading:resumed', find.byType(CNProgressBar)),
        findsNothing,
      );
      expect(preferences.value.showHomeComicTitles, isFalse);
      expect(preferences.value.homeProgressStyle, HomeProgressStyle.percentage);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'home resumes an artbook directly and starts main series from tools',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final story = _entry('A', 'story');
      final artbook = _entry(
        'A',
        'album',
        type: PublicationType.artbook,
        readDay: 4,
        pageIndex: 9,
      );
      final opened = <DocumentId>[];
      await tester.pumpWidget(
        _app(
          summarizeSeries([story, artbook]),
          onRead: (entry) => opened.add(entry.document.id),
        ),
      );
      await tester.tap(_key('home-reading-open:A'));
      final recent = _key('home-recent-added-open:A');
      await tester.ensureVisible(recent);
      await tester.longPress(recent);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开阅读'));
      await tester.pumpAndSettle();
      expect(opened, [artbook.document.id, story.document.id]);
    },
  );

  testWidgets(
    'percentage keeps its place and shows a shorter numbered volume label',
    (tester) async {
      const title = '山间列车';
      const volume = '第四卷 从山间车站一路回家';
      const displayVolume = '第 4 卷 · 从山间车站一路回家';
      final data = summarizeSeries([
        _entry(
          'train',
          'train-volume',
          seriesTitle: title,
          volumeTitle: volume,
          readDay: 2,
          pageIndex: 23,
        ),
        _entry('unread', 'unread-volume'),
      ]);
      final card = _key('home-reading:train');
      Finder inside(Finder child) => find.descendant(of: card, matching: child);
      final percent = inside(find.text('60%'));
      final volumeName = inside(find.text(displayVolume));
      Future<void> show(double width, {required bool showTitle}) async {
        await tester.pumpWidget(
          _app(
            data,
            coverWidth: width,
            showComicTitles: showTitle,
            progressStyle: HomeProgressStyle.percentage,
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(240, showTitle: true);
      expect(inside(find.text(title)), findsOneWidget);
      expect(volumeName, findsOneWidget);
      expect(
        tester.getCenter(percent).dy,
        closeTo(tester.getCenter(volumeName).dy, 1),
      );
      expect(
        tester.getTopRight(percent).dx,
        closeTo(tester.getTopRight(card).dx, 1),
      );
      expect(find.byType(CNProgressBar), findsNothing);

      await show(128, showTitle: false);
      expect(find.text(title), findsNothing);
      expect(volumeName, findsNothing);
      expect(inside(find.text('第 4 卷')), findsOneWidget);
      expect(inside(find.byTooltip(displayVolume)), findsOneWidget);
      expect(percent, findsOneWidget);
      expect(
        tester.getTopRight(percent).dx,
        closeTo(tester.getTopRight(card).dx, 1),
      );
      final unread = _key('home-recent-added:unread');
      expect(
        find.descendant(of: unread, matching: find.textContaining('%')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('want to read is explicit and remains after opening a title', (
    tester,
  ) async {
    final data = summarizeSeries([
      _entry('Reading', 'reading', readDay: 3),
      _entry('Finished', 'finished', readDay: 4, completed: true),
      _entry('Unread', 'unread'),
    ]);
    final wanted = {const SeriesId('Reading'), const SeriesId('Finished')};
    var read = 0;
    await tester.pumpWidget(_app(data, wanted: wanted, onRead: (_) => read++));
    expect(_key('home-want-to-read:Reading'), findsOneWidget);
    expect(_key('home-want-to-read:Finished'), findsOneWidget);
    expect(_key('home-want-to-read:Unread'), findsNothing);
    await tester.tap(_key('home-reading-open:Reading'));
    await tester.pump();
    expect(read, 1);
    expect(wanted, {const SeriesId('Reading'), const SeriesId('Finished')});
    expect(_key('home-want-to-read:Reading'), findsOneWidget);
  });

  testWidgets(
    'recently added uses newest document and shelves show at most 8',
    (tester) async {
      final data = summarizeSeries([
        for (var i = 1; i <= 10; i++)
          _entry('Series $i', 'doc-$i', addedDay: i, readDay: i),
        _entry('Series 1', 'new-edition', addedDay: 20),
      ]);
      await tester.pumpWidget(
        _app(data, wanted: {for (final item in data) item.series.id}),
      );
      final recent = [
        for (final name in ['Series 1', 'Series 10', 'Series 9'])
          tester.getTopLeft(_key('home-recent-added:$name')).dx,
      ];
      expect(recent[0], lessThan(recent[1]));
      expect(recent[1], lessThan(recent[2]));
      for (final section in ['reading', 'want-to-read', 'recent-added']) {
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget.key is ValueKey<String> &&
                (widget.key as ValueKey<String>).value.startsWith(
                  'home-$section:',
                ),
          ),
          findsNWidgets(8),
        );
      }
      expect(_key('home-recent-added:Series 2'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'section navigation and menu actions call their distinct targets',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = summarizeSeries([_entry('A', 'resume', readDay: 2)]);
      final calls = <String>[];
      await tester.pumpWidget(
        _app(
          data,
          wanted: {const SeriesId('A')},
          onReading: () => calls.add('reading'),
          onWantToRead: () => calls.add('want'),
          onRecent: () => calls.add('recent'),
          onRead: (entry) => calls.add('read:${entry.document.id.value}'),
          onDetails: (item) => calls.add('details:${item.series.id.value}'),
          onToggle: (item) => calls.add('toggle:${item.series.id.value}'),
        ),
      );
      expect(find.text('显示全部'), findsNothing);
      for (final section in ['reading', 'want-to-read', 'recent-added']) {
        await tester.ensureVisible(_key('home-show-$section'));
        await tester.tap(_key('home-show-$section'));
      }
      await tester.tap(_key('home-want-to-read-open:A'));
      await tester.longPress(_key('home-want-to-read-open:A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出欲读清单'));
      await tester.pumpAndSettle();
      await tester.tap(
        _key('home-recent-added-open:A'),
        kind: ui.PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开阅读'));
      await tester.pumpAndSettle();
      await tester.longPress(_key('home-reading-open:A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看作品详情'));
      await tester.pumpAndSettle();
      expect(calls, [
        'reading',
        'want',
        'recent',
        'details:A',
        'toggle:A',
        'read:resume',
        'details:A',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty home points to the window import menu', (tester) async {
    await tester.pumpWidget(_app([]));
    expect(
      tester.getSize(find.byType(LibraryHome)),
      tester.getSize(find.byType(Scaffold)),
    );
    expect(find.text('开始你的书库'), findsOneWidget);
    expect(find.text('从左上角的「导入漫画」开始。'), findsOneWidget);
    expect(find.text('继续阅读'), findsNothing);
    expect(find.text('最近加入'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unread library guides reading and adding to want to read', (
    tester,
  ) async {
    var library = 0;
    SeriesSummary? toggled;
    await tester.pumpWidget(
      _app(
        summarizeSeries([_entry('A', 'a')]),
        onLibrary: () => library++,
        onToggle: (item) => toggled = item,
      ),
    );
    expect(find.text('从书库打开一本漫画，下次就能从这里继续。'), findsOneWidget);
    expect(find.text('右键单击或长按作品，选择“加入欲读清单”。'), findsOneWidget);
    expect(_key('home-reading:A'), findsNothing);
    await tester.tap(_key('home-open-library'));
    expect(library, 1);
    await tester.ensureVisible(_key('home-recent-added-open:A'));
    await tester.longPress(_key('home-recent-added-open:A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入欲读清单'));
    await tester.pumpAndSettle();
    expect(toggled!.series.id, const SeriesId('A'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading cover can be activated with the keyboard', (
    tester,
  ) async {
    var opened = 0;
    await tester.pumpWidget(
      _app(
        summarizeSeries([_entry('A', 'a', readDay: 1)]),
        onRead: (_) => opened++,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    // The section's show-all action precedes the poster in reading order.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(find.byTooltip('查看作品详情'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reading card reveals its details action on hover', (
    tester,
  ) async {
    final opened = <SeriesId>[];
    var reads = 0;
    await tester.pumpWidget(
      _app(
        summarizeSeries([_entry('A', 'a', readDay: 1)]),
        onDetails: (summary) => opened.add(summary.series.id),
        onRead: (_) => reads++,
      ),
    );
    final details = find.byTooltip('查看作品详情');
    final card = _key('home-reading-open:A');
    expect(details, findsNothing);
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(card));
    await tester.pump();
    expect(details, findsOneWidget);
    await tester.tap(details);
    expect(opened, [const SeriesId('A')]);
    expect(reads, 0);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(details, findsNothing);
    await mouse.removePointer();
  });

  testWidgets('opening disables duplicate reading actions', (tester) async {
    var reads = 0;
    await tester.pumpWidget(
      _app(
        summarizeSeries([_entry('A', 'a', readDay: 1)]),
        opening: true,
        onRead: (_) => reads++,
      ),
    );
    final cover = tester.widget<InkWell>(_key('home-reading-open:A'));
    expect(cover.onTap, isNull);
    await tester.longPress(_key('home-reading-open:A'));
    await tester.pumpAndSettle();
    final action = tester.widget<PopupMenuItem<Object?>>(
      find.ancestor(
        of: find.text('继续阅读').last,
        matching: find.byWidgetPredicate((item) => item is PopupMenuItem),
      ),
    );
    expect(action.enabled, isFalse);
    expect(reads, 0);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(CNModalActivity.active.value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow posters open their menu without a native button',
    (tester) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      CNNativeGlass.available = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      var reads = 0;
      SeriesSummary? toggled;
      final data = summarizeSeries([_entry('A', 'a', readDay: 1)]);
      await tester.pumpWidget(
        _app(
          data,
          wanted: {const SeriesId('A')},
          onRead: (_) => reads++,
          onToggle: (summary) => toggled = summary,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppKitView), findsNothing);
      await tester.longPress(_key('home-reading-open:A'));
      await tester.pumpAndSettle();
      expect(toggled, isNull);
      await tester.tap(find.text('移出欲读清单'));
      await tester.pumpAndSettle();
      expect(toggled, same(data.single));
      expect(reads, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final brightness in Brightness.values) {
    testWidgets('360px home is usable in $brightness without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = summarizeSeries([
        for (var i = 0; i < 4; i++)
          _entry(
            'Series $i',
            'document-$i',
            seriesTitle: '这是一部有很长很长名字的漫画作品 $i',
            readDay: i + 1,
          ),
      ]);
      await tester.pumpWidget(
        _app(
          data,
          wanted: {for (final item in data) item.series.id},
          brightness: brightness,
          textScale: 1.3,
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.drag(_key('home-shelf-reading'), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(_key('home-show-recent-added'));
      await tester.pumpAndSettle();
      expect(_key('home-show-recent-added').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'reading focus promotes the exact latest volume and keeps the other sections',
    (tester) async {
      tester.view.physicalSize = const Size(1050, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = summarizeSeries([
        _entry('A', 'old', readDay: 1),
        _entry('B', 'B-earlier', readDay: 3),
        _entry('B', 'B-current', readDay: 4, pageIndex: 8),
        _entry('C', 'queued', addedDay: 9),
      ]);
      final opened = <DocumentId>[];
      final detailed = <SeriesId>[];
      await tester.pumpWidget(
        _app(
          data,
          layout: HomeLayout.readingFocus,
          wanted: {const SeriesId('C')},
          onRead: (entry) => opened.add(entry.document.id),
          onDetails: (summary) => detailed.add(summary.series.id),
        ),
      );
      final feature = _key('home-reading-feature:B');
      Finder inside(Finder matching) =>
          find.descendant(of: feature, matching: matching);
      expect(feature, findsOneWidget);
      expect(_key('home-reading:B'), findsNothing);
      expect(_key('home-reading:A'), findsOneWidget);
      expect(
        tester.getTopLeft(_key('home-reading:A')).dx,
        greaterThan(tester.getRect(feature).right),
      );
      expect(inside(find.text('9 / 40')), findsOneWidget);
      await tester.tap(inside(find.text('继续阅读')));
      await tester.tap(inside(find.text('查看作品详情')));
      expect(opened, const [DocumentId('B-current')]);
      expect(detailed, const [SeriesId('B')]);
      expect(_key('home-want-to-read:C'), findsOneWidget);
      expect(_key('home-recent-added:C'), findsOneWidget);
    },
  );

  testWidgets(
    'compact home uses columns in a wide window and keeps row actions',
    (tester) async {
      tester.view.physicalSize = const Size(1180, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = summarizeSeries([
        _entry('A', 'resume-A', readDay: 3, pageIndex: 9),
        _entry('B', 'new-B', addedDay: 3),
      ]);
      final opened = <DocumentId>[];
      final detailed = <SeriesId>[];
      await tester.pumpWidget(
        _app(
          data,
          layout: HomeLayout.compactList,
          wanted: {const SeriesId('B')},
          onRead: (entry) => opened.add(entry.document.id),
          onDetails: (summary) => detailed.add(summary.series.id),
          progressStyle: HomeProgressStyle.percentage,
          showComicTitles: false,
        ),
      );
      final reading = _key('home-reading-open:A');
      final wanted = _key('home-want-to-read-open:B');
      final recent = _key('home-recent-added-open:B');
      expect(tester.getTopLeft(reading).dy, tester.getTopLeft(wanted).dy);
      expect(tester.getTopLeft(wanted).dy, tester.getTopLeft(recent).dy);
      expect(
        tester.getTopLeft(reading).dx,
        lessThan(tester.getTopLeft(wanted).dx),
      );
      expect(
        tester.getTopLeft(wanted).dx,
        lessThan(tester.getTopLeft(recent).dx),
      );
      expect(
        find.descendant(of: reading, matching: find.text('A')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: reading, matching: find.text('25%')),
        findsOneWidget,
      );
      await tester.tap(reading);
      await tester.tap(wanted);
      expect(opened, const [DocumentId('resume-A')]);
      expect(detailed, const [SeriesId('B')]);
      await tester.longPress(recent);
      await tester.pumpAndSettle();
      expect(find.text('复制作品链接'), findsOneWidget);
      await tester.tap(find.text('查看作品详情'));
      await tester.pumpAndSettle();
      expect(detailed, const [SeriesId('B'), SeriesId('B')]);
      expect(CNModalActivity.active.value, isFalse);
    },
  );

  for (final layout in [HomeLayout.readingFocus, HomeLayout.compactList]) {
    testWidgets(
      '360px ${layout.name} fits long titles at 1.6x and keeps all sections',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final data = summarizeSeries([
          for (var i = 0; i < 3; i++)
            _entry(
              'series-$i',
              'document-$i',
              seriesTitle: '窗口缩窄时需要继续完整呈现的漫画作品 $i',
              volumeTitle: '需要换行或安全省略的长卷册标题 $i',
              readDay: i + 1,
            ),
        ]);
        await tester.pumpWidget(
          _app(
            data,
            layout: layout,
            wanted: {const SeriesId('series-0')},
            brightness: Brightness.dark,
            textScale: 1.6,
          ),
        );
        expect(tester.takeException(), isNull);
        if (layout == HomeLayout.readingFocus) {
          expect(_key('home-reading-feature:series-2'), findsOneWidget);
        } else {
          expect(
            tester.getTopLeft(_key('home-show-reading')).dx,
            tester.getTopLeft(_key('home-show-want-to-read')).dx,
          );
        }
        await tester.ensureVisible(_key('home-show-want-to-read'));
        expect(_key('home-show-want-to-read').hitTestable(), findsOneWidget);
        await tester.ensureVisible(_key('home-show-recent-added'));
        expect(_key('home-show-recent-added').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'focus mode still offers library and collection access before the first read',
    (tester) async {
      var opened = false;
      await tester.pumpWidget(
        _app(
          summarizeSeries([_entry('A', 'unread')]),
          wanted: {const SeriesId('A')},
          layout: HomeLayout.readingFocus,
          onLibrary: () => opened = true,
        ),
      );
      expect(_key('home-reading-feature:A'), findsNothing);
      expect(_key('home-want-to-read:A'), findsOneWidget);
      expect(_key('home-recent-added:A'), findsOneWidget);
      await tester.tap(_key('home-open-library'));
      expect(opened, isTrue);
    },
  );

  if (capture) {
    for (final mode in ['light', 'dark', 'narrow']) {
      testWidgets('capture $mode home with synthetic library', (tester) async {
        tester.view.physicalSize = mode == 'narrow'
            ? const Size(360, 1100)
            : const Size(1040, 1320);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final data = summarizeSeries([
          _entry(
            'mountain',
            'mountain-vol-2',
            seriesTitle: '山间列车',
            volumeTitle: '第 2 卷',
            readDay: 5,
            pageIndex: 16,
          ),
          _entry(
            'rain',
            'rain-vol-1',
            seriesTitle: '雨后的街角',
            volumeTitle: '第 1 卷',
            readDay: 3,
            pageIndex: 7,
            addedDay: 4,
          ),
          _entry(
            'galaxy',
            'galaxy-vol-1',
            seriesTitle: '银河漫游',
            volumeTitle: '第 1 卷',
            readDay: 2,
            pageIndex: 26,
            addedDay: 3,
          ),
          _entry('lights', 'lights-vol-1', seriesTitle: '灯火之间', addedDay: 5),
          _entry('summer', 'summer-vol-1', seriesTitle: '远方的夏天', addedDay: 2),
        ]);
        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: _app(
              data,
              wanted: {const SeriesId('lights'), const SeriesId('summer')},
              brightness: mode == 'dark' ? Brightness.dark : Brightness.light,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final boundary =
            boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final bitmap = await boundary.toImage(pixelRatio: 1);
          final bytes = await bitmap.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '/private/tmp/manjian-books-home-$mode.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          bitmap.dispose();
        });
      });
    }
  }
}
