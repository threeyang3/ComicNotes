import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/series_resource_overview_panel.dart';
import 'package:comicnotes/features/library/shelf_grid.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart' show OfflineFiles;
import 'package:comicnotes_sources/testing/fake_remote_storage_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  void viewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  MemoryLibraryCatalog catalog({SourceId? firstRemoteSource}) {
    final series = Series(
      id: const SeriesId('display-series'),
      title: '布局验证作品',
      description: '这是一段需要保留的作品简介。',
    );
    return MemoryLibraryCatalog([
      for (var number = 1; number <= 23; number++)
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId('v$number'),
            seriesId: series.id,
            title: '第 $number 卷',
            number: number,
          ),
          document: Document(
            id: DocumentId('d$number'),
            format: DocumentFormat.cbz,
            pageCount: 20,
          ),
          replica: number == 1 && firstRemoteSource != null
              ? DocumentReplica(
                  id: const DocumentReplicaId('first-remote'),
                  documentId: const DocumentId('d1'),
                  sourceId: firstRemoteSource,
                  locator: SourceLocator('/first.cbz'),
                  kind: DocumentReplicaKind.remote,
                )
              : null,
        ),
    ]);
  }

  testWidgets(
    'library list view survives restart and can be switched back to gallery',
    (tester) async {
      viewport(tester);
      final directory = Directory.systemTemp.createTempSync(
        'library-view-preferences-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      final data = catalog();
      final preferences = AppPreferencesStore(file: file)
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到画廊视图'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      final reopened = AppPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: reopened),
      );
      await tester.pumpAndSettle();
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到画廊视图'), findsOneWidget);
      await tester.tap(find.byTooltip('切换到画廊视图'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到列表视图'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      final gallery = AppPreferencesStore(file: file);
      addTearDown(gallery.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: gallery),
      );
      await tester.pumpAndSettle();
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.byTooltip('切换到列表视图'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'home size is adjusted in settings independently of the library',
    (tester) async {
      viewport(tester);
      final directory = Directory.systemTemp.createTempSync(
        'display-preferences-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      file.writeAsStringSync('{"libraryCoverWidth": 200}');
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      final data = catalog();
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      final poster = find.byKey(
        const ValueKey('home-recent-added:display-series'),
      );
      final before = tester.getSize(poster).width;
      expect(preferences.value.homeCoverWidth, 200);
      expect(find.byTooltip('主页封面尺寸'), findsNothing);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      final size = find.byKey(const ValueKey('setting-home-cover-width'));
      await tester.ensureVisible(size);
      await tester.pumpAndSettle();
      await tester.tap(size);
      await tester.pumpAndSettle();
      await tester.tap(find.text('特大').last);
      await tester.pumpAndSettle();
      expect(preferences.value.homeCoverWidth, 240);
      expect(preferences.value.libraryCoverWidth, 200);
      await tester.tap(find.text('主页').first);
      await tester.pumpAndSettle();
      expect(tester.getSize(poster).width, closeTo(before * 1.2, .01));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      expect(tester.widget<ShelfGrid>(find.byType(ShelfGrid)).coverWidth, 200);
      await tester.pumpWidget(const SizedBox.shrink());

      final restored = AppPreferencesStore(file: file);
      addTearDown(restored.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: restored),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<LibraryHome>(find.byType(LibraryHome)).coverWidth,
        240,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'home layout is selected in settings and persists across app restarts',
    (tester) async {
      viewport(tester);
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('home-layout-preferences-'),
      ))!;
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      file.writeAsStringSync('{"homeLayout":"compactList"}');
      final data = catalog();
      final preferences = AppPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: preferences),
      );
      await tester.pumpAndSettle();

      final home = find.byType(LibraryHome);
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.compactList);
      expect(find.byKey(const ValueKey('home-layout-menu')), findsNothing);

      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      final setting = find.byKey(const ValueKey('setting-homeLayout'));
      await tester.ensureVisible(setting);
      expect(
        find.descendant(of: setting, matching: find.text('紧凑列表')),
        findsOneWidget,
      );
      await tester.tap(setting);
      await tester.pumpAndSettle();
      await tester.tap(find.text('续读优先').last);
      await tester.pumpAndSettle();
      expect(preferences.value.homeLayout, HomeLayout.readingFocus);
      await tester.tap(find.text('主页').first);
      await tester.pumpAndSettle();
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      await tester.pumpWidget(const SizedBox.shrink());

      final restored = AppPreferencesStore(file: file);
      addTearDown(restored.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: data, appPreferences: restored),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'largest-edition count updates the gallery, table ordering, and preview',
    (tester) async {
      viewport(tester);
      final directory = Directory.systemTemp.createTempSync(
        'volume-count-preference-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      final preferences = AppPreferencesStore(file: file)
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      final multi = Series(id: const SeriesId('multi'), title: '多版本作品');
      final single = Series(id: const SeriesId('single'), title: '单版本作品');
      LibraryEntry volume(Series series, int number, String edition) {
        final id = '${series.id.value}-$edition-$number';
        return LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId(id),
            seriesId: series.id,
            title: '第 $number 卷',
            number: number,
          ),
          document: Document(
            id: DocumentId(id),
            format: DocumentFormat.cbz,
            pageCount: 20,
          ),
          edition: edition,
        );
      }

      await tester.pumpWidget(
        ComicNotesApp(
          appPreferences: preferences,
          catalog: MemoryLibraryCatalog([
            for (var number = 1; number <= 11; number++) ...[
              volume(multi, number, '台版'),
              volume(multi, number, '民间 · 彩版'),
            ],
            for (var number = 1; number <= 15; number++)
              volume(single, number, '日版'),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.text('共 22 卷'), findsOneWidget);
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      final multipleEditions = find.byKey(ValueKey<Object>(multi.id));
      final oneEdition = find.byKey(ValueKey<Object>(single.id));
      Finder count(String text) =>
          find.descendant(of: multipleEditions, matching: find.text(text));
      await tester.tap(find.text('库内卷数'));
      await tester.pumpAndSettle();
      expect(count('22'), findsOneWidget);
      expect(
        tester.getTopLeft(oneEdition).dy,
        lessThan(tester.getTopLeft(multipleEditions).dy),
      );
      await tester.tap(find.text('多版本作品'));
      await tester.pumpAndSettle(const Duration(milliseconds: 350));
      expect(find.text('22 卷'), findsOneWidget);

      preferences.setSeriesVolumeCountMode(
        SeriesVolumeCountMode.largestEdition,
      );
      await tester.pumpAndSettle();
      expect(count('11'), findsOneWidget);
      expect(find.text('11 卷'), findsOneWidget);
      expect(
        tester.getTopLeft(multipleEditions).dy,
        lessThan(tester.getTopLeft(oneEdition).dy),
      );
      await tester.tap(find.byTooltip('切换到画廊视图'));
      await tester.pumpAndSettle();
      expect(find.text('共 11 卷'), findsOneWidget);
      await tester.tap(find.text('主页').first);
      await tester.pumpAndSettle();
      expect(find.text('11 卷'), findsOneWidget);

      final reopened = AppPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      expect(
        reopened.value.seriesVolumeCountMode,
        SeriesVolumeCountMode.largestEdition,
      );
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      final mode = find.byKey(
        const ValueKey('setting-series-volume-count-mode'),
      );
      await tester.ensureVisible(mode);
      await tester.pumpAndSettle();
      await tester.tap(mode);
      await tester.pumpAndSettle();
      await tester.tap(find.text('累计所有版本').last);
      await tester.pumpAndSettle();
      expect(
        preferences.value.seriesVolumeCountMode,
        SeriesVolumeCountMode.allEditions,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'iPad keeps compact volume cards and reachable actions across layouts',
    (tester) async {
      viewport(tester);
      tester.view.physicalSize = const Size(810, 1080);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      final remote = FakeRemoteStorageSource();
      final data = catalog(firstRemoteSource: remote.id);
      final storage = Directory.systemTemp.createTempSync('ipad-volume-cards-');
      addTearDown(() => storage.deleteSync(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final documents = MemoryDocumentStore(
        documents: data.entries.map((entry) => entry.document),
        replicas: data.entries.map((entry) => entry.replica).nonNulls,
      );
      final offline = OfflineCoordinator(
        store: SqliteOfflineStore(database),
        documents: documents,
        replicas: documents,
        registry: SourceRegistry([remote]),
        files: OfflineFiles(storage.path),
        usage: ReplicaUsage(),
        validateImage: (_) async {},
      );
      final queue = DownloadQueue(
        store: SqliteDownloadQueueStore(database),
        offline: offline,
        readingActivity: const AlwaysStoppedAnimation(false),
        isReading: () => true,
        inspect: (_, _, _) async {},
      );
      addTearDown(queue.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: data,
          appPreferences: preferences,
          offline: offline,
          downloadQueue: queue,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNPosterCard && widget.title == '布局验证作品',
        ),
      );
      await tester.pumpAndSettle();

      final scrollView = find.descendant(
        of: find.byKey(const ValueKey('series-detail-scrollbar')),
        matching: find.byType(CustomScrollView),
      );
      expect(
        tester.getTopLeft(scrollView).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(find.byType(CNGlassAppBar).last).dy,
        ),
      );
      const document = DocumentId('d1');
      final first = find.byKey(const ValueKey(document));
      Finder inFirst(Finder target) =>
          find.descendant(of: first, matching: target);
      final more = inFirst(find.byTooltip('本卷更多操作'));
      expect(tester.getSize(first).height, lessThan(96));
      expect(tester.getSize(more), const Size.square(44));
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.tap(find.text('标为已读'));
      await tester.pumpAndSettle();
      expect(
        data.entries
            .firstWhere((entry) => entry.document.id == document)
            .isRead,
        isTrue,
      );
      expect(inFirst(find.textContaining('已读')), findsOneWidget);

      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.gallerySmall);
      await tester.pumpAndSettle();
      final cover = inFirst(find.byKey(const ValueKey('series-gallery-cover')));
      expect(cover, findsOneWidget);
      expect(inFirst(find.text('第 1 卷')), findsOneWidget);
      final poster = tester.getSize(cover);
      expect(
        poster.width / poster.height,
        closeTo(CNLayout.posterAspectRatio, .01),
      );
      expect(tester.getSize(more), const Size.square(44));
      final download = inFirst(find.byTooltip('加入队列'));
      final target = tester.getRect(download);
      expect(target.size, const Size.square(44));
      await tester.tapAt(Offset(target.left + 2, target.center.dy));
      await tester.pumpAndSettle();
      expect(queue.itemFor(document)?.state, DownloadQueueState.waiting);

      tester.view.physicalSize = const Size(360, 850);
      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.compact);
      await tester.pumpAndSettle();
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      expect(tester.getSize(more), const Size.square(44));
      expect(more.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'detail keeps the current volume when changing page size and layout',
    (tester) async {
      viewport(tester);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog(), appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNPosterCard && widget.title == '布局验证作品',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(DocumentId('d1'))), findsOneWidget);
      await tester.tap(find.byTooltip('下一组卷册'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey(DocumentId('d11'))), findsOneWidget);
      await tester.tap(find.byTooltip('卷册显示设置'));
      await tester.pumpAndSettle();
      expect(find.text('自适应卡片'), findsOneWidget);
      await tester.tap(find.text('每页 20 卷'));
      await tester.pumpAndSettle();
      expect(preferences.value.seriesVolumesPerPage, 20);
      expect(find.text('1 / 2'), findsNothing);
      expect(find.byKey(const ValueKey(DocumentId('d1'))), findsOneWidget);

      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.comfortable);
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey(DocumentId('d1')));
      final second = find.byKey(const ValueKey(DocumentId('d2')));
      expect(tester.getTopLeft(first).dx, tester.getTopLeft(second).dx);
      expect(
        tester.getBottomLeft(first).dy,
        lessThanOrEqualTo(tester.getTopLeft(second).dy),
      );
      final comfortableHeight = tester.getSize(first).height;
      preferences.setSeriesVolumeLayout(SeriesVolumeLayout.compact);
      await tester.pumpAndSettle();
      expect(tester.getSize(first).height, lessThan(comfortableHeight));
      await tester.tap(find.byTooltip('切换到卷册画廊'));
      await tester.pumpAndSettle();
      expect(
        preferences.value.seriesVolumeLayout,
        SeriesVolumeLayout.galleryMedium,
      );
      expect(find.byKey(const ValueKey('series-gallery-cover')), findsWidgets);
      await tester.tap(find.byTooltip('卷册显示设置'));
      await tester.pumpAndSettle();
      expect(find.text('紧凑列表'), findsNothing);
      await tester.tap(find.text('画廊 · 大封面'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到卷册列表'));
      await tester.pumpAndSettle();
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.compact);
      expect(find.byKey(const ValueKey('series-gallery-cover')), findsNothing);
      await tester.tap(find.byTooltip('切换到卷册画廊'));
      await tester.pumpAndSettle();
      expect(
        preferences.value.seriesVolumeLayout,
        SeriesVolumeLayout.galleryLarge,
      );
      expect(find.text('1 / 2'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('detail sections can move or hide without editing the series', (
    tester,
  ) async {
    viewport(tester);
    final preferences = AppPreferencesStore()
      ..setStartupPage(AppStartupPage.library);
    addTearDown(preferences.dispose);
    final data = catalog();
    await tester.pumpWidget(
      ComicNotesApp(catalog: data, appPreferences: preferences),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is CNPosterCard && widget.title == '布局验证作品',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('作品简介'), findsOneWidget);
    expect(find.byType(SeriesResourceOverviewPanel), findsOneWidget);
    preferences.setSeriesDescriptionPosition(SeriesInfoPosition.hidden);
    preferences.setSeriesResourceOverviewPosition(SeriesInfoPosition.hidden);
    await tester.pumpAndSettle();
    expect(find.text('作品简介'), findsNothing);
    expect(find.byType(SeriesResourceOverviewPanel), findsNothing);
    expect(
      data.findSeries(const SeriesId('display-series'))!.description,
      '这是一段需要保留的作品简介。',
    );
    preferences.setSeriesDescriptionPosition(SeriesInfoPosition.belowVolumes);
    preferences.setSeriesResourceOverviewPosition(
      SeriesInfoPosition.belowVolumes,
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('作品简介'),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('作品简介'), findsOneWidget);
    expect(find.byType(SeriesResourceOverviewPanel), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('作品简介')).dy,
      greaterThan(tester.getTopLeft(find.text('卷册列表')).dy),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
