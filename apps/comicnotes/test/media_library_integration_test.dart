import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_volume_editions.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/library/series_workspace_notes.dart';
import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes/features/library/shelf_grid.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';
import 'package:image/image.dart' as img;

const _seriesId = SeriesId('cinematic-library-series');
const _title = '海与群星';

LibraryEntry _entry(
  int number, {
  String edition = '台版',
  bool read = false,
  String? displayTitle,
  PublicationType type = PublicationType.volume,
}) {
  final id = DocumentId('$edition-$number');
  return LibraryEntry(
    series: Series(
      id: _seriesId,
      title: _title,
      author: '林远 · 陈望',
      description: '穿过群岛与灯塔，记录漫长旅程里每一次相遇。',
    ),
    publication: Publication(
      id: PublicationId('volume-$number'),
      seriesId: _seriesId,
      title: displayTitle ?? '第 $number 卷',
      hasDisplayTitle: displayTitle != null,
      number: number,
      sortOrder: number,
      type: type,
    ),
    document: Document(
      id: id,
      format: DocumentFormat.cbz,
      title: '$_title $number',
      fingerprint: 'fixture-${id.value}',
      pageCount: 20,
    ),
    edition: edition,
    editionIsManual: true,
    progress: read
        ? DocumentProgress(
            documentId: id,
            pageId: PageId('${id.value}-7'),
            pageIndex: 7,
            updatedAt: DateTime.utc(2026, 11, 18),
          )
        : null,
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  // Leave room for the detail screen's floating app bar.
  await Scrollable.ensureVisible(tester.element(finder), alignment: .3);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _style(WidgetTester tester, String label) async {
  await _tap(tester, find.byKey(const ValueKey('series-display-settings')));
  await _tap(tester, find.text(label));
}

Future<void> _workspacePage(WidgetTester tester, SeriesWorkspacePage page) =>
    _tap(tester, find.byKey(ValueKey('series-workspace-page-${page.name}')));

Finder _volume(String id) => find.byKey(ValueKey(DocumentId(id)));

SeriesEditionFilter _selectedEdition(WidgetTester tester) => tester
    .widget<SeriesEditionFilterMenu>(find.byType(SeriesEditionFilterMenu))
    .selected;

void main() {
  testWidgets(
    'media browsing keeps the original home and library destinations independent',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final original = [_entry(1), _entry(3, read: true)];
      final catalog = MemoryLibraryCatalog(original)
        ..setWantToRead(_seriesId, true);
      final preferences = AppPreferencesStore()..setLibraryCoverWidth(200);
      addTearDown(preferences.dispose);
      var opens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opens++;
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();

      final home = find.byType(LibraryHome);
      Finder sidebar(String label) => find.descendant(
        of: find.byType(LibrarySidebar),
        matching: find.text(label),
      );
      expect(preferences.value.startupPage, AppStartupPage.home);
      expect(home, findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.coverShelves);

      preferences
        ..setHomeLayout(HomeLayout.readingFocus)
        ..setHomeCoverWidth(128);
      await tester.pumpAndSettle();
      final recentPoster = find.byKey(
        const ValueKey('home-recent-added:cinematic-library-series'),
      );
      final originalPosterWidth = tester.getSize(recentPoster).width;
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      expect(tester.widget<LibraryHome>(home).coverWidth, 128);

      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      expect(home, findsNothing);
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
      expect(
        find.descendant(of: toolbar, matching: find.text('媒体库')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('library-search-button')), findsNothing);
      expect(find.byKey(const ValueKey('media-library-title')), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        find.descendant(of: toolbar, matching: find.byTooltip('媒体库封面尺寸')),
        findsOneWidget,
      );
      final mediaPoster = find.byKey(
        const ValueKey('media-poster-cinematic-library-series'),
      );
      final originalMediaWidth = tester.getSize(mediaPoster).width;
      await _tap(tester, find.byTooltip('媒体库封面尺寸'));
      await _tap(
        tester,
        find.ancestor(
          of: find.text('特大封面'),
          matching: find.byType(CheckedPopupMenuItem<double>),
        ),
      );
      expect(preferences.value.mediaLibraryCoverWidth, 240);
      expect(
        tester.getSize(mediaPoster).width,
        greaterThan(originalMediaWidth),
      );

      await _tap(tester, sidebar('主页'));
      expect(home, findsOneWidget);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<LibraryHome>(home).layout, HomeLayout.readingFocus);
      expect(tester.widget<LibraryHome>(home).coverWidth, 128);
      expect(
        tester.getSize(recentPoster).width,
        closeTo(originalPosterWidth, .01),
      );
      expect(
        find.byKey(
          const ValueKey('home-reading-feature:cinematic-library-series'),
        ),
        findsOneWidget,
      );
      for (final label in ['继续阅读', '欲读清单', '最近加入']) {
        expect(
          find.descendant(of: home, matching: find.text(label)),
          findsWidgets,
        );
      }

      await _tap(tester, sidebar('漫画'));
      expect(home, findsNothing);
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      await _tap(tester, librarySectionManagement);
      expect(find.byType(MediaLibraryScreen), findsNothing);
      expect(tester.widget<ShelfGrid>(find.byType(ShelfGrid)).coverWidth, 200);
      expect(preferences.value.homeLayout, HomeLayout.readingFocus);
      expect(preferences.value.homeCoverWidth, 128);
      expect(preferences.value.libraryCoverWidth, 200);
      expect(preferences.value.mediaLibraryCoverWidth, 240);
      expect(catalog.entries, original);
      expect(opens, 0, reason: 'Browsing destinations must not open comics');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'workspace separates reading and management while retaining volume state',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final original = [
        for (var i = 1; i <= 14; i++) _entry(i, read: i == 3),
        _entry(3, edition: '日版'),
      ];
      final catalog = MemoryLibraryCatalog(original);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDescriptionPosition(SeriesInfoPosition.hidden);
      addTearDown(preferences.dispose);
      var opens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opens++;
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );
      expect(preferences.value.seriesDetailStyle, SeriesDetailStyle.classic);
      expect(find.byType(SeriesWorkspaceShell), findsNothing);
      expect(find.byType(SeriesCinematicHero), findsNothing);
      await _style(tester, '沉浸详情');
      expect(preferences.value.seriesDetailStyle, SeriesDetailStyle.cinematic);
      expect(find.byType(SeriesWorkspaceShell), findsOneWidget);
      expect(find.byType(SeriesCinematicHero), findsOneWidget);
      expect(find.byType(SeriesVolumeRail), findsOneWidget);
      expect(find.byType(SeriesDetailCoverRail), findsNothing);
      final backdrop = find.byKey(
        const ValueKey('series-cinematic-background'),
      );
      final readingScroll = find.byKey(
        const PageStorageKey('series-reading-scroll'),
      );
      expect(tester.getRect(backdrop), tester.getRect(readingScroll));
      expect(
        find.descendant(
          of: find.byType(SeriesReadingBackdrop),
          matching: find.byType(SeriesVolumeRail),
        ),
        findsOneWidget,
      );
      tester.view.physicalSize = const Size(1200, 680);
      await tester.pumpAndSettle();
      final readingBounds = tester.getRect(readingScroll);
      final reading = tester.widget<CustomScrollView>(readingScroll);
      final pastHeader = reading.controller!.position.maxScrollExtent;
      expect(pastHeader, greaterThan(0));
      reading.controller!.jumpTo(pastHeader);
      await tester.pumpAndSettle();
      expect(find.text('最近的笔记').hitTestable(), findsOneWidget);
      expect(tester.getRect(backdrop), readingBounds);
      reading.controller!.jumpTo(0);
      tester.view.physicalSize = const Size(1200, 1000);
      await tester.pumpAndSettle();
      final synopsis = find.textContaining('穿过群岛');
      expect(synopsis, findsNothing);
      preferences.setSeriesDescriptionPosition(SeriesInfoPosition.aboveVolumes);
      await tester.pumpAndSettle();
      expect(synopsis.hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(synopsis).dy,
        lessThan(
          tester.getTopLeft(find.widgetWithText(FilledButton, '继续阅读')).dy,
        ),
      );
      expect(
        find.byKey(const ValueKey('series-resource-overview')),
        findsNothing,
        reason: 'The default resource panel belongs on the resources page',
      );
      expect(
        find.byKey(const ValueKey('series-volume-batch-tools')),
        findsNothing,
      );
      expect(find.byTooltip('多选'), findsNothing);
      expect(find.byKey(const ValueKey('series-notes-search')), findsNothing);
      expect(find.byKey(const ValueKey('series-volume-tools')), findsNothing);
      expect(find.text('全部卷册'), findsOneWidget);
      await _tap(tester, find.byTooltip('更多操作'));
      await _tap(tester, find.text('画廊 · 小封面'));
      expect(
        preferences.value.seriesCinematicVolumeLayout,
        SeriesVolumeLayout.gallerySmall,
      );
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.adaptive);
      expect(
        tester
            .widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail))
            .itemWidth,
        104,
      );

      await _tap(tester, find.text('全部卷册'));
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(find.byType(SeriesWorkspaceNotes), findsNothing);
      expect(
        find.byKey(const ValueKey('series-resource-overview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('series-volume-batch-tools')),
        findsOneWidget,
      );
      expect(find.byTooltip('多选'), findsOneWidget);

      await _tap(
        tester,
        find.byKey(const ValueKey('series-edition-filter-menu')),
      );
      await _tap(tester, find.byKey(const ValueKey('series-edition-tag-台版')));
      await _tap(tester, find.text('应用'));
      expect(_selectedEdition(tester), SeriesEditionFilter.byTags(['台版']));
      expect(_volume('台版-1'), findsOneWidget);
      expect(_volume('日版-3'), findsNothing);
      await _tap(tester, find.byTooltip('卷册排序'));
      await _tap(tester, find.text('卷号降序'));
      expect(_volume('台版-14'), findsOneWidget);
      expect(_volume('台版-1'), findsNothing);
      await _tap(tester, find.byTooltip('卷册排序'));
      await _tap(tester, find.text('卷号升序'));
      expect(_volume('台版-1'), findsOneWidget);
      await _tap(tester, find.byTooltip('多选'));
      await _tap(tester, find.text('全选筛选结果'));
      expect(find.text('已选 14 项'), findsOneWidget);
      await _tap(tester, find.byTooltip('退出多选'));
      await _tap(tester, find.byTooltip('下一组卷册'));
      expect(_volume('台版-11'), findsOneWidget);
      expect(_volume('台版-1'), findsNothing);

      await _workspacePage(tester, SeriesWorkspacePage.metadata);
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(find.byType(SeriesWorkspaceNotes), findsNothing);
      expect(find.text('编辑资料'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('series-resource-overview')),
        findsNothing,
      );
      await _workspacePage(tester, SeriesWorkspacePage.activity);
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(
        tester
            .widget<SeriesWorkspaceNotes>(find.byType(SeriesWorkspaceNotes))
            .compact,
        isFalse,
      );
      expect(find.byKey(const ValueKey('series-notes-search')), findsOneWidget);

      await _workspacePage(tester, SeriesWorkspacePage.reading);
      expect(find.byType(SeriesCinematicHero), findsOneWidget);
      expect(
        tester
            .widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail))
            .itemCount,
        4,
      );
      expect(
        tester
            .widget<SeriesVolumeRail>(find.byType(SeriesVolumeRail))
            .itemWidth,
        104,
      );
      expect(
        find.byKey(const ValueKey('series-cinematic-page-range')),
        findsOneWidget,
      );
      expect(_volume('台版-11'), findsOneWidget);
      expect(_volume('台版-1'), findsNothing);
      expect(_volume('日版-3'), findsNothing);

      await _workspacePage(tester, SeriesWorkspacePage.resources);
      expect(_volume('台版-11'), findsOneWidget);
      expect(_selectedEdition(tester), SeriesEditionFilter.byTags(['台版']));
      await _style(tester, '经典详情');
      expect(find.byType(SeriesWorkspaceShell), findsNothing);
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(find.byType(SeriesDetailCoverRail), findsOneWidget);
      expect(preferences.value.seriesVolumeLayout, SeriesVolumeLayout.adaptive);
      expect(
        find.byKey(
          const ValueKey(('series-volume-caption', DocumentId('台版-11'))),
        ),
        findsNothing,
      );
      expect(_volume('台版-11'), findsOneWidget);
      expect(_volume('日版-3'), findsNothing);
      expect(catalog.entries, original);
      expect(opens, 0, reason: 'Changing styles or pages must not open comics');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'reading home aligns publication sections and range with the volume title',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final catalog = MemoryLibraryCatalog([
        for (var i = 1; i <= 12; i++) _entry(i),
        _entry(3, edition: '日版'),
        _entry(30, displayTitle: '人物资料', type: PublicationType.fanbook),
      ]);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.widgetWithText(CNPosterCard, _title));

      final heading = find.byKey(const ValueKey('series-volume-list-heading'));
      final main = find.byKey(
        const ValueKey('series-publication-section-main'),
      );
      final reference = find.byKey(
        const ValueKey('series-publication-section-reference'),
      );
      final edition = find.byKey(const ValueKey('series-reading-edition-menu'));
      final range = find.byKey(const ValueKey('series-cinematic-page-range'));
      final menu = find.byKey(const ValueKey('series-group-menu'));
      final all = find.widgetWithText(TextButton, '全部卷册');
      final row = [heading, main, reference, edition, range, menu, all];
      final headingCenter = tester.getCenter(heading);
      for (var index = 1; index < row.length; index++) {
        expect(tester.getCenter(row[index]).dy, closeTo(headingCenter.dy, 1));
        expect(
          tester.getTopLeft(row[index]).dx,
          greaterThanOrEqualTo(tester.getTopRight(row[index - 1]).dx),
        );
      }

      expect(tester.widget<Text>(range).data, '第 1–10 卷');
      await _tap(tester, menu);
      await _tap(tester, find.text('第 11–12 卷'));
      expect(tester.widget<Text>(range).data, '第 11–12 卷');
      expect(_volume('台版-11'), findsOneWidget);
      expect(_volume('台版-1'), findsNothing);

      tester.view.physicalSize = const Size(420, 920);
      await tester.pumpAndSettle();
      await _tap(tester, menu);
      await _tap(tester, find.text('第 1–10 卷'));
      expect(tester.widget<Text>(range).data, '第 1–10 卷');
      await _tap(tester, reference);
      expect(find.text('人物资料'), findsOneWidget);
      expect(_volume('台版-1'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'reading home adapts captions to their actual lines without changing covers',
    (tester) async {
      _viewport(tester, const Size(1200, 1120));
      const longTitle = '漫长夜航之后旅人们终于看见地平线上的灯塔';
      final catalog = MemoryLibraryCatalog([
        for (var i = 1; i <= 10; i++) _entry(i),
        _entry(11, displayTitle: longTitle),
        _entry(12),
      ]);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: preferences),
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );

      Finder caption(String name, int number) =>
          find.byKey(ValueKey((name, DocumentId('台版-$number'))));
      Finder title(int number) => caption('series-volume-caption', number);
      Finder position(int number) => caption('series-volume-position', number);
      Finder edition(int number) => find.descendant(
        of: _volume('台版-$number'),
        matching: find.byType(EditionTag),
      );
      Finder cover(int number) => find.descendant(
        of: _volume('台版-$number'),
        matching: find.byKey(const ValueKey('series-gallery-cover')),
      );
      double captionGap(int number) =>
          tester.getTopLeft(position(number)).dy -
          tester.getBottomLeft(title(number)).dy;
      final rail = find.byType(SeriesVolumeRail);
      final originalHeight = tester.getSize(rail).height;
      final coverSize = tester.getSize(cover(1));
      expect(captionGap(1), greaterThan(8));
      expect(
        preferences.value.seriesVolumeCaptionLayout,
        SeriesVolumeCaptionLayout.aligned,
      );

      Future<void> choose(SeriesVolumeCaptionLayout layout) async {
        await _tap(tester, find.byTooltip('更多操作'));
        await _tap(tester, find.text(layout.label));
        expect(preferences.value.seriesVolumeCaptionLayout, layout);
      }

      await choose(SeriesVolumeCaptionLayout.adaptive);
      expect(captionGap(1), closeTo(3, .1));
      expect(tester.getSize(rail).height, lessThan(originalHeight));
      expect(tester.getSize(cover(1)), coverSize);

      final forward = find.byTooltip('向右浏览卷册');
      await _tap(tester, forward);
      final railScroll = tester.state<ScrollableState>(
        find.descendant(of: rail, matching: find.byType(Scrollable)),
      );
      expect(railScroll.position.pixels, greaterThan(0));
      await _tap(tester, find.byTooltip('向左浏览卷册'));
      expect(railScroll.position.pixels, 0);

      await _tap(tester, find.text('全部卷册'));
      await _tap(tester, find.byTooltip('下一组卷册'));
      await _workspacePage(tester, SeriesWorkspacePage.reading);
      expect(title(11), findsOneWidget);
      final longParagraph = tester.renderObject<RenderParagraph>(title(11));
      final lineTops = longParagraph
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: longTitle.length),
          )
          .map((box) => box.top)
          .toSet();
      expect(lineTops, hasLength(2));
      expect(captionGap(11), closeTo(3, .1));
      expect(captionGap(12), closeTo(3, .1));
      expect(
        tester.getTopLeft(position(12)).dy,
        lessThan(tester.getTopLeft(position(11)).dy),
      );

      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pumpAndSettle();
      expect(
        tester.renderObject<RenderParagraph>(title(11)).didExceedMaxLines,
        isTrue,
      );
      for (final number in [11, 12]) {
        expect(captionGap(number), closeTo(3, .1));
        expect(
          tester.getTopLeft(edition(number)).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(position(number)).dy),
        );
        expect(
          tester.getBottomLeft(edition(number)).dy,
          lessThanOrEqualTo(tester.getBottomLeft(_volume('台版-$number')).dy),
        );
      }
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      await choose(SeriesVolumeCaptionLayout.aligned);
      expect(captionGap(12), greaterThan(8));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'workspace metadata uses the existing series editor without opening a file',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final original = [_entry(1), _entry(3, read: true)];
      final catalog = MemoryLibraryCatalog(original);
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.library)
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      final opened = <DocumentId>[];
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: preferences,
          openDocument: (id) async {
            opened.add(id);
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );
      await _workspacePage(tester, SeriesWorkspacePage.metadata);
      await _tap(tester, find.text('编辑资料'));
      expect(find.text('编辑系列'), findsOneWidget);
      expect(find.byType(Form), findsOneWidget);
      const description = '把沿途的灯塔与相遇，写进新的作品简介。';
      await tester.enterText(
        find.widgetWithText(TextFormField, '简介（可选）'),
        description,
      );
      await _tap(tester, find.widgetWithText(FilledButton, '保存'));
      // The shared editor releases its controllers after the dialog animation.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final edited = catalog.findSeries(_seriesId)!;
      expect(edited.description, description);
      expect(edited.title, _title);
      expect(edited.author, original.first.series.author);
      expect(
        catalog.entries.map((entry) => entry.document.id),
        original.map((entry) => entry.document.id),
      );
      expect(find.text('编辑资料'), findsOneWidget);
      expect(find.textContaining(description), findsOneWidget);
      expect(find.byType(SeriesCinematicHero), findsNothing);
      expect(find.byType(SeriesVolumeRail), findsNothing);
      expect(opened, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('workspace notes open the original document and annotated page', (
    tester,
  ) async {
    _viewport(tester, const Size(1200, 1000));
    final catalog = MemoryLibraryCatalog([
      _entry(1, read: true),
      _entry(3, read: true),
      _entry(3, edition: '日版'),
    ]);
    final preferences = AppPreferencesStore()
      ..setStartupPage(AppStartupPage.library)
      ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
    addTearDown(preferences.dispose);
    const documentId = DocumentId('台版-1');
    const pageId = PageId('台版-1-12');
    final note = Annotation(
      id: 'workspace-original-page',
      documentId: documentId,
      pageId: pageId,
      pageIndex: 12,
      kind: AnnotationKind.pageNote,
      body: '从作品记录回到当时作笔记的这一页。',
      createdAt: DateTime.utc(2026, 11, 18),
      updatedAt: DateTime.utc(2026, 11, 18),
    );
    final notes = MemoryAnnotationStore([note]);
    final opened = <DocumentId>[];
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        annotationStore: notes,
        appPreferences: preferences,
        openDocument: (id) async {
          opened.add(id);
          return _Pages(id);
        },
      ),
    );
    await tester.pumpAndSettle();
    await _tap(
      tester,
      find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
    );
    await _workspacePage(tester, SeriesWorkspacePage.activity);
    expect(opened, isEmpty, reason: 'Listing notes must not open comic files');
    await _tap(
      tester,
      find.byKey(const ValueKey('series-note-workspace-original-page')),
    );

    expect(opened, [documentId]);
    final reader = tester.widget<ComicReaderScreen>(
      find.byType(ComicReaderScreen),
    );
    expect(reader.document.id, documentId);
    expect(reader.initialPage, 12);
    expect(reader.document.pageAt(reader.initialPage).id, pageId);
    final retained = notes.forDocument(documentId).single;
    expect(retained.id, note.id);
    expect(retained.documentId, documentId);
    expect(retained.pageId, pageId);
    final progress = catalog.entries
        .singleWhere((entry) => entry.document.id == documentId)
        .progress!;
    expect(progress.pageIndex, 7);
    expect(
      progress.pageId,
      const PageId('台版-1-7'),
      reason: 'Looking up a note must not replace the saved reading position',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'media library enters the same series and resumes the same note source',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final catalog = MemoryLibraryCatalog([
        _entry(1),
        _entry(3, read: true),
        _entry(3, edition: '日版'),
      ]);
      final preferences = AppPreferencesStore()
        ..setSeriesDetailStyle(SeriesDetailStyle.cinematic);
      addTearDown(preferences.dispose);
      final notes = MemoryAnnotationStore();
      final documentId = const DocumentId('台版-3');
      notes.save(
        Annotation(
          id: 'retained-note',
          documentId: documentId,
          pageId: '${documentId.value}-7',
          pageIndex: 7,
          kind: AnnotationKind.pageNote,
          body: '仍属于原来的这一页。',
          createdAt: DateTime.utc(2026, 11, 18),
          updatedAt: DateTime.utc(2026, 11, 18),
        ),
      );
      final opened = <DocumentId>[];
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: notes,
          appPreferences: preferences,
          openDocument: (id) async {
            opened.add(id);
            return _Pages(id);
          },
        ),
      );
      await tester.pumpAndSettle();
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(opened, isEmpty);
      await _tap(
        tester,
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == _title),
      );
      expect(find.byType(SeriesCinematicHero), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SeriesDetailHeader),
          matching: find.textContaining('第 8 / 20 页'),
        ),
        findsOneWidget,
      );
      await _tap(tester, find.widgetWithText(FilledButton, '继续阅读'));
      expect(opened, [documentId]);
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      expect(
        catalog.entries
            .singleWhere((e) => e.document.id == documentId)
            .progress!
            .pageIndex,
        7,
      );
      expect(notes.forDocument(documentId).single.id.value, 'retained-note');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}

class _Pages extends ComicDocument {
  _Pages(this.id);
  @override
  final DocumentId id;
  @override
  String get fingerprint => 'fixture-${id.value}';
  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );
  @override
  late final pages = [
    for (var i = 0; i < 20; i++)
      ComicPage(
        id: PageId('${id.value}-$i'),
        index: i,
        name: '$i.png',
        size: _image.length,
        locator: SourcePageLocator(
          entryName: '$i.png',
          entryOccurrence: 0,
          archiveOrder: i,
          uncompressedSize: _image.length,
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
  Future<Uint8List> readPage(int index) async => _image;
  @override
  void close() {}
}
