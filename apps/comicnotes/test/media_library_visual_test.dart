import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_crop_preview.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/media_library_screen.dart';
import 'package:comicnotes/features/library/series_backdrop.dart';
import 'package:comicnotes/features/library/series_background_artwork.dart';
import 'package:comicnotes/features/library/series_background_store.dart';
import 'package:comicnotes/features/library/series_cinematic_hero.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_volume_rail.dart';
import 'package:comicnotes/features/library/series_volume_row.dart';
import 'package:comicnotes/features/library/series_workspace_metadata.dart';
import 'package:comicnotes/features/library/series_workspace_notes.dart';
import 'package:comicnotes/features/library/series_workspace_shell.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart'
    show
        CNCheckedMenuItem,
        CNCompactWindowToolbar,
        CNNativeGlass,
        CNPalette,
        CNPosterCard,
        CNProgressBar,
        CNSkin,
        CNSpace,
        CNWindowGlassScope;
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

// These are actual application captures, with an isolated in-memory library.
// To export them, set MANJIAN_UI_CAPTURE_DIR to a caller-owned temporary folder.
// Normal test runs create no screenshots or checked-in golden files.
const _mainTitle = '山海来信';
const _mainAuthor = '林间绘舍';
const _description =
    '从北方的群山出发，沿着海岸线送出一封迟到的信。\n'
    '年轻的邮差和守灯人穿过四季，在陌生的小城里收集关于故乡的故事。\n\n'
    '每一次停留，都是一次新的相遇。';
const _captureSize = Size(1400, 1000);
const _homeCaptureSize = Size(1400, 800);
const _fontFamily = '.AppleSystemUIFont';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_loadPreviewFonts);

  testWidgets(
    'window glass reaches the home, library and work pages independently',
    (tester) async {
      const channel = MethodChannel('comicnotes/window-background-material');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final previousAvailability = CNNativeGlass.available;
      final previousPolicy = CNNativeGlass.systemAllowsGlass.value;
      CNNativeGlass.available = true;
      CNNativeGlass.systemAllowsGlass.value = true;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        CNNativeGlass.available = previousAvailability;
        CNNativeGlass.systemAllowsGlass.value = previousPolicy;
      });
      final changes = <bool>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'setWindowBackgroundMaterial');
        final enabled = call.arguments as bool;
        changes.add(enabled);
        return enabled;
      });

      final fixture = await _mount(
        tester,
        ThemeMode.light,
        startupPage: AppStartupPage.home,
      );
      final home = find.byType(LibraryHome);
      bool windowGlass(Finder page) =>
          CNWindowGlassScope.isEnabled(tester.element(page));
      double pageFillAlpha(Finder page) => tester
          .widget<ColoredBox>(
            find.descendant(of: page, matching: find.byType(ColoredBox)).first,
          )
          .color
          .a;

      expect(windowGlass(home), isFalse);
      expect(pageFillAlpha(home), 1);
      fixture.preferences.setLiquidGlassBackground(true);
      await tester.pumpAndSettle();
      expect(changes, [true]);
      expect(fixture.preferences.value.liquidGlass, isFalse);
      expect(windowGlass(home), isTrue);
      expect(pageFillAlpha(home), closeTo(.94, .001));
      expect(
        Theme.of(tester.element(home)).scaffoldBackgroundColor,
        Colors.transparent,
      );
      fixture.preferences.setTheme(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(pageFillAlpha(home), closeTo(.90, .001));
      fixture.preferences.setTheme(ThemeMode.light);
      await tester.pumpAndSettle();

      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      final library = find.byType(MediaLibraryScreen);
      expect(windowGlass(library), isTrue);
      expect(pageFillAlpha(library), 0);
      await _tap(tester, find.byKey(const ValueKey('media-poster-preview-0')));
      final detail = find.byType(SeriesWorkspaceShell);
      expect(windowGlass(detail), isTrue);

      CNNativeGlass.systemAllowsGlass.value = false;
      await tester.pumpAndSettle();
      expect(changes, [true, false]);
      expect(windowGlass(detail), isFalse);
      expect(Theme.of(tester.element(detail)).scaffoldBackgroundColor.a, 1);
      expect(fixture.preferences.value.liquidGlassBackground, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'portrait dock follows all skins and reflows across the content breakpoint',
    (tester) async {
      final fixture = await _mount(tester, ThemeMode.light);
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('media-poster-preview-0')));
      final surface = find.byType(SeriesReadingBackdrop);
      final cover = find.byType(SeriesPortraitCover);
      final feather = find.byKey(
        const ValueKey('series-poster-artwork-feather'),
      );
      final dock = find.byKey(const ValueKey('series-poster-reading'));
      final scroll = find.byKey(const PageStorageKey('series-reading-scroll'));
      await _settleCovers(tester);

      for (final theme in [ThemeMode.light, ThemeMode.dark]) {
        fixture.preferences.setTheme(theme);
        for (final skin in CNSkin.values) {
          fixture.preferences.setSkin(skin);
          await tester.pumpAndSettle();
          final material = tester.widget<Material>(dock);
          final palette = CNPalette.of(tester.element(dock));
          final painted = Color.alphaBlend(material.color!, palette.canvas);
          expect(material.color!.a, closeTo(.78, .01));
          final luminance = painted.computeLuminance();
          final foreground = palette.textPrimary.computeLuminance();
          expect(
            (math.max(luminance, foreground) + .05) /
                (math.min(luminance, foreground) + .05),
            greaterThanOrEqualTo(4.5),
            reason: '$skin $theme dock text',
          );
          expect(tester.takeException(), isNull, reason: '$skin $theme');
        }
      }

      for (final width in [for (var w = 1440; w >= 760; w -= 20) w]) {
        tester.view.physicalSize = Size(width.toDouble(), 820);
        await tester.pumpAndSettle();
        final isWide = tester.getSize(surface).width >= 980;
        expect(
          find.byType(SeriesPosterColumn),
          isWide ? findsOneWidget : findsNothing,
        );
        expect(
          find.descendant(of: scroll, matching: dock),
          isWide ? findsNothing : findsOneWidget,
        );
        if (isWide) {
          final contentWidth = tester.getSize(surface).width;
          final columnWidth = (contentWidth * .32).clamp(320.0, 456.0);
          expect(
            tester.getSize(find.byType(SeriesPosterColumn)).width,
            columnWidth - 36,
          );
          expect(tester.getSize(cover).width, tester.getSize(dock).width);
          expect(tester.getRect(feather), tester.getRect(cover));
          expect(tester.getRect(feather).bottom, tester.getRect(dock).top);
        }
        expect(tester.takeException(), isNull, reason: '$width px');
      }
      final bookmark = fixture.catalog.entries
          .singleWhere(
            (entry) =>
                entry.document.id == const DocumentId('preview-0-volume-3'),
          )
          .progress;
      await _tap(tester, find.byTooltip('标记与批处理'));
      await _tap(tester, find.text('标记全部为已读'));
      final entries = fixture.catalog.entries.where(
        (entry) => entry.series.id == const SeriesId('preview-0'),
      );
      expect(entries.every((entry) => entry.isRead), isTrue);
      final current = entries
          .singleWhere(
            (entry) =>
                entry.document.id == const DocumentId('preview-0-volume-3'),
          )
          .progress;
      expect(current?.pageIndex, bookmark?.pageIndex);
      expect(current?.updatedAt, bookmark?.updatedAt);
      expect(
        find.descendant(of: dock, matching: find.text('10/10')),
        findsOneWidget,
      );
      expect(fixture.openCount, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'portrait dock marks only selected reading-grid volumes across a resize',
    (tester) async {
      final fixture = await _mount(
        tester,
        ThemeMode.light,
        withDocumentsDirectory: true,
      );
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('media-poster-preview-0')));

      final dock = find.byKey(const ValueKey('series-poster-reading'));
      final posterColumn = find.byType(SeriesPosterColumn);
      final scroll = find.byKey(const PageStorageKey('series-reading-scroll'));
      final grid = find.descendant(
        of: scroll,
        matching: find.byKey(const ValueKey('series-reading-volume-grid')),
      );
      final selectionCount = find.text('已选 2 项');
      Finder inScroll(Finder target) =>
          find.descendant(of: scroll, matching: target);
      Finder volumeRow(int volume) => find.descendant(
        of: grid,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is SeriesVolumeRow &&
              widget.entry.document.id ==
                  DocumentId('preview-0-volume-$volume'),
        ),
      );
      Finder volumeCover(int volume) => find.descendant(
        of: volumeRow(volume),
        matching: find.byKey(const ValueKey('series-gallery-cover')),
      );

      Iterable<LibraryEntry> seriesEntries() => fixture.catalog.entries.where(
        (entry) => entry.series.id == const SeriesId('preview-0'),
      );
      Set<DocumentId> readIds() => {
        for (final entry in seriesEntries())
          if (entry.isRead) entry.document.id,
      };
      Map<DocumentId, (int, PageId?, DateTime, bool)?> savedPositions() => {
        for (final entry in seriesEntries())
          entry.document.id: switch (entry.progress) {
            final progress? => (
              progress.pageIndex,
              progress.pageId,
              progress.updatedAt,
              progress.completed,
            ),
            null => null,
          },
      };
      const third = DocumentId('preview-0-volume-3');
      const fourth = DocumentId('preview-0-volume-4');
      final initialReadIds = readIds();
      final initialPositions = savedPositions();
      expect(initialPositions[third]?.$1, 83);
      expect(initialReadIds, isNot(contains(third)));
      expect(initialReadIds, isNot(contains(fourth)));
      expect(posterColumn, findsOneWidget);
      expect(find.descendant(of: scroll, matching: dock), findsNothing);

      await _tap(
        tester,
        find.descendant(of: dock, matching: find.byTooltip('标记与批处理')),
      );
      expect(find.text('标记本卷为已读'), findsOneWidget);
      expect(find.text('标记全部为已读'), findsOneWidget);
      await _tap(tester, find.text('多选卷册'));
      expect(inScroll(find.text('已选 0 项')), findsOneWidget);
      expect(inScroll(find.byTooltip('退出多选')), findsOneWidget);

      await _tap(tester, volumeCover(3));
      await _tap(tester, volumeCover(4));

      void expectSelectedVolumes() {
        expect(inScroll(selectionCount), findsOneWidget);
        expect(
          find.descendant(of: dock, matching: selectionCount),
          findsNothing,
        );
        expect(tester.widget<SeriesVolumeRow>(volumeRow(3)).selected, isTrue);
        expect(tester.widget<SeriesVolumeRow>(volumeRow(4)).selected, isTrue);
        expect(tester.widget<SeriesVolumeRow>(volumeRow(5)).selected, isFalse);
      }

      expectSelectedVolumes();
      for (final label in ['批量修改卷名', '批量裁剪封面']) {
        final action = inScroll(
          find.byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == label,
          ),
        );
        expect(tester.widget<IconButton>(action).onPressed, isNotNull);
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        expect(action.hitTestable(), findsOneWidget);
      }

      tester.view.physicalSize = const Size(900, 1000);
      await tester.pumpAndSettle();
      expect(posterColumn, findsNothing);
      expect(find.descendant(of: scroll, matching: dock), findsOneWidget);
      expectSelectedVolumes();
      expect(inScroll(find.byTooltip('退出多选')), findsOneWidget);
      await _tap(tester, inScroll(find.text('标记所选为已读')));

      expect(inScroll(selectionCount), findsNothing);
      expect(inScroll(find.byTooltip('退出多选')), findsNothing);
      expect(readIds(), {...initialReadIds, third, fourth});
      expect(savedPositions(), initialPositions);
      expect(
        find.descendant(of: dock, matching: find.textContaining('下一卷 · 第 5 卷')),
        findsOneWidget,
      );
      expect(fixture.openCount, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'resource gallery fills the available desktop width',
    (tester) async {
      final fixture = await _mount(tester, ThemeMode.light);
      fixture.preferences.setSeriesVolumeLayout(
        SeriesVolumeLayout.galleryLarge,
      );
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('media-poster-preview-0')));
      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-resources')),
      );

      for (final (viewport, expectedColumns) in [(1460.0, 6), (1060.0, 5)]) {
        tester.view.physicalSize = Size(viewport, 1000);
        await tester.pumpAndSettle();
        final workspace = tester.getRect(find.byType(SeriesWorkspaceShell));
        final scroll = tester.getRect(
          find.byKey(const PageStorageKey('series-resources-scroll')),
        );
        final overview = tester.getRect(
          find.byKey(const ValueKey('series-resource-overview')),
        );
        final covers = find.byKey(const ValueKey('series-gallery-cover'));
        final first = tester.getRect(covers.first);
        final row = [
          for (var index = 0; index < covers.evaluate().length; index++)
            if (tester.getTopLeft(covers.at(index)).dy == first.top)
              tester.getRect(covers.at(index)),
        ];

        expect(scroll.right, closeTo(workspace.right, .5));
        expect(
          overview.left - scroll.left,
          closeTo(scroll.right - overview.right, .5),
        );
        expect(row, hasLength(expectedColumns));
        expect(first.left, closeTo(overview.left, .5));
        expect(row.last.right, closeTo(overview.right, .5));
        expect(first.width, lessThanOrEqualTo(192 * 1.15));
        expect(tester.takeException(), isNull);
        await _settleCovers(tester);
        await _capture(
          tester,
          fixture.boundary,
          'gallery-width-${viewport.toInt()}.png',
        );
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'resource cards reflow from one to four columns and center single layouts',
    (tester) async {
      final fixture = await _mount(tester, ThemeMode.light);
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('media-poster-preview-0')));
      await _tap(
        tester,
        find.byKey(const ValueKey('series-workspace-page-resources')),
      );

      final pane = find.byKey(const ValueKey('series-detail-scrollbar'));
      final scroll = find.byKey(
        const PageStorageKey('series-resources-scroll'),
      );
      final overview = find.byKey(const ValueKey('series-resource-overview'));
      final rows = find.byType(SeriesVolumeRow);

      void expectColumns(int columns) {
        expect(tester.getRect(scroll), tester.getRect(pane));
        final first = tester.getRect(rows.first);
        final firstRow = [
          for (var index = 0; index < rows.evaluate().length; index++)
            if (tester.getRect(rows.at(index)).top == first.top)
              tester.getRect(rows.at(index)),
        ];
        expect(firstRow, hasLength(columns));
        final overviewBounds = tester.getRect(overview);
        expect(first.left, closeTo(overviewBounds.left, .5));
        expect(firstRow.last.right, closeTo(overviewBounds.right, .5));
        for (final card in firstRow) {
          expect(card.width, closeTo(first.width, .5));
        }
      }

      for (final (width, columns) in [
        (480.0, 1),
        (900.0, 2),
        (1200.0, 3),
        (1460.0, 4),
      ]) {
        tester.view.physicalSize = Size(width, 1000);
        await tester.pumpAndSettle();
        expectColumns(columns);
      }
      final first = tester.getRect(rows.first);
      final ninth = tester.getRect(rows.at(8));
      final tenth = tester.getRect(rows.at(9));
      expect(ninth.left, closeTo(first.left, .5));
      expect(tenth.top, closeTo(ninth.top, .5));
      expect(tenth.width, closeTo(first.width, .5));

      await _tap(tester, find.byTooltip('多选'));
      final selectedId = tester
          .widget<SeriesVolumeRow>(rows.at(3))
          .entry
          .document
          .id;
      final selectedRow = find.byKey(ValueKey(selectedId));
      await _tap(tester, selectedRow);
      expect(find.text('已选 1 项'), findsOneWidget);
      tester.view.physicalSize = const Size(900, 1000);
      await tester.pumpAndSettle();
      expectColumns(2);
      expect(find.text('已选 1 项'), findsOneWidget);
      expect(
        tester
            .widget<SeriesVolumeRow>(
              find.descendant(of: selectedRow, matching: rows),
            )
            .selected,
        isTrue,
      );
      await _tap(tester, find.byTooltip('退出多选'));

      tester.view.physicalSize = const Size(1460, 1000);
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expectColumns(2);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pumpAndSettle();
      final paneBounds = tester.getRect(pane);

      for (final layout in [
        SeriesVolumeLayout.comfortable,
        SeriesVolumeLayout.compact,
      ]) {
        fixture.preferences.setSeriesVolumeLayout(layout);
        await tester.pumpAndSettle();
        final scrollBounds = tester.getRect(scroll);
        expect(scrollBounds.width, lessThan(paneBounds.width));
        expect(scrollBounds.center.dx, closeTo(paneBounds.center.dx, .5));
        expect(
          tester.getTopLeft(rows.at(1)).dy,
          greaterThan(tester.getTopLeft(rows.at(0)).dy),
        );
      }
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final (theme, label) in [
    (ThemeMode.dark, 'dark'),
    (ThemeMode.light, 'light'),
  ]) {
    testWidgets(
      '$label desktop toolbar stays usable at 480px with large text',
      (tester) async {
        final windows = defaultTargetPlatform == TargetPlatform.windows;
        final nativeControls = CNCompactWindowToolbar.available;
        CNCompactWindowToolbar.available = !windows;
        addTearDown(() => CNCompactWindowToolbar.available = nativeControls);
        final fixture = await _mount(tester, theme);
        await _tap(tester, librarySectionManagement);
        final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
        final title = find.byKey(const ValueKey('library-window-title'));
        final search = find.byKey(const ValueKey('library-search-button'));
        final browse = find.byKey(const ValueKey('library-browse-controls'));
        expect(tester.widget<Text>(title).data, '漫画');
        expect(
          tester.getCenter(search).dx,
          greaterThan(tester.getRect(browse).right),
        );
        await _capture(
          tester,
          fixture.boundary,
          'all-books-$label${windows ? '-windows' : ''}.png',
        );

        tester.view.physicalSize = const Size(480, 820);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(toolbar).contains(tester.getCenter(title)),
          isTrue,
        );
        expect(search.hitTestable(), findsOneWidget);
        expect(libraryDestination('媒体库').hitTestable(), findsOneWidget);
        expect(find.byTooltip('书库选项').hitTestable(), findsOneWidget);
        await _tap(tester, search);
        expect(
          find.byKey(const ValueKey('global-search-field')).hitTestable(),
          findsOneWidget,
        );
        expect(tester.widget<Text>(title).data, '搜索');
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );

    testWidgets(
      '$label workspace renders four real pages without opening documents',
      (tester) async {
        final fixture = await _mount(tester, theme);
        await tapLibraryDestination(tester, '媒体库');
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.byKey(const ValueKey('media-poster-preview-0')),
        );
        await _settleCovers(tester);

        expect(find.byType(SeriesPosterColumn), findsOneWidget);
        expect(find.byType(SeriesCinematicHero), findsNothing);
        final cover = find.byKey(const ValueKey('series-cinematic-artwork'));
        final reading = find.byKey(const ValueKey('series-poster-reading'));
        final information = find.byKey(
          const ValueKey('series-poster-information'),
        );
        final heading = find.byKey(
          const ValueKey('series-volume-list-heading'),
        );
        final scroll = find.byKey(
          const PageStorageKey('series-reading-scroll'),
        );
        final grid = find.descendant(
          of: scroll,
          matching: find.byType(SliverGrid),
        );
        expect(cover, findsOneWidget);
        expect(
          find.descendant(
            of: cover,
            matching: find.byKey(
              const ValueKey('series-poster-artwork-feather'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('series-poster-ambient-glow')),
          findsOneWidget,
        );
        expect(reading, findsOneWidget);
        expect(information, findsOneWidget);
        expect(heading, findsOneWidget);
        expect(grid, findsOneWidget);
        expect(find.byType(SeriesVolumeRail), findsNothing);

        final read = find.descendant(
          of: reading,
          matching: find.widgetWithText(FilledButton, '继续阅读'),
        );
        final synopsis = find.descendant(
          of: information,
          matching: find.textContaining('从北方的群山出发'),
        );
        expect(read.hitTestable(), findsOneWidget);
        expect(synopsis, findsOneWidget);
        expect(
          find.descendant(
            of: information,
            matching: find.text(_mainTitle, findRichText: true),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: information, matching: find.text(_mainAuthor)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: reading,
            matching: find.textContaining(RegExp(r'(^| · )84 / 180$')),
          ),
          findsOneWidget,
        );
        final progress = find.descendant(
          of: reading,
          matching: find.byType(LinearProgressIndicator),
        );
        expect(
          tester.widget<LinearProgressIndicator>(progress).value,
          closeTo(84 / 180, .0001),
        );
        for (final label in ['总进度', '已读卷', '2 条']) {
          expect(
            find.descendant(of: reading, matching: find.text(label)),
            findsOneWidget,
          );
        }

        final coverBounds = tester.getRect(cover);
        final readingBounds = tester.getRect(reading);
        final informationBounds = tester.getRect(information);
        expect(
          coverBounds.top - tester.getTopLeft(scroll).dy,
          inInclusiveRange(0, CNSpace.xl),
        );
        expect(
          readingBounds.top - coverBounds.bottom,
          inInclusiveRange(-CNSpace.md, CNSpace.xs),
        );
        expect(informationBounds.left, greaterThan(coverBounds.right));
        expect(
          tester.getBottomLeft(synopsis).dy,
          lessThan(tester.getTopLeft(heading).dy),
        );
        expect(find.text('9.2'), findsOneWidget);
        expect(find.text('社区评分'), findsNothing);
        expect(find.text('2026 年'), findsOneWidget);
        final date = DateTime.utc(2026, 11, 18).toLocal();
        final lastRead = tester.widget<Text>(
          find.textContaining('${date.month}/${date.day} '),
        );
        expect(lastRead.semanticsLabel, startsWith('上次阅读 '));
        expect(find.byTooltip('复制链接'), findsNothing);
        expect(find.byTooltip('更多操作'), findsOneWidget);
        final volumeDelegate = tester.widget<SliverGrid>(grid).delegate;
        expect(volumeDelegate, isA<SliverChildBuilderDelegate>());
        expect(volumeDelegate.estimatedChildCount, 10);
        final galleryCovers = find.descendant(
          of: grid,
          matching: find.byKey(const ValueKey('series-gallery-cover')),
        );
        expect(galleryCovers, findsWidgets);
        final firstVolume = tester.getRect(galleryCovers.first);
        expect(firstVolume.left, closeTo(informationBounds.left, .5));
        expect(firstVolume.top, greaterThan(tester.getRect(heading).bottom));
        expect(find.descendant(of: scroll, matching: cover), findsNothing);
        expect(find.descendant(of: scroll, matching: reading), findsNothing);
        expect(
          find.descendant(of: scroll, matching: find.byType(Scrollbar)),
          findsNothing,
        );

        // A shorter wide window leaves enough material to scroll and still
        // has room for the whole fixed poster and its controls.
        final originalSize = tester.view.physicalSize;
        tester.view.physicalSize = Size(originalSize.width, 640);
        await tester.pumpAndSettle();
        await _settleCovers(tester, minimumCovers: 2);
        final fixedCover = tester.getRect(cover);
        final fixedReading = tester.getRect(reading);
        expect(
          fixedReading.bottom,
          lessThanOrEqualTo(tester.getRect(scroll).bottom),
        );
        final rightScroll = tester.widget<CustomScrollView>(scroll).controller!;
        await tester.drag(scroll, const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(rightScroll.offset, greaterThan(0));
        expect(tester.getRect(cover), fixedCover);
        expect(tester.getRect(reading), fixedReading);
        expect(read.hitTestable(), findsOneWidget);
        rightScroll.jumpTo(rightScroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await _settleCovers(tester, minimumCovers: 2);
        for (final label in ['我的感受', '最近的笔记']) {
          final activity = find.descendant(
            of: scroll,
            matching: find.text(label),
          );
          expect(activity, findsOneWidget);
          expect(tester.getRect(activity).left, greaterThan(fixedCover.right));
        }
        expect(tester.getRect(reading), fixedReading);
        await _capture(
          tester,
          fixture.boundary,
          'workspace-poster-scrolled-$label.png',
        );
        rightScroll.jumpTo(0);
        tester.view.physicalSize = originalSize;
        await tester.pumpAndSettle();
        expect(fixture.openCount, 0);
        expect(fixture.metadata.calls, 0);
        expect(tester.takeException(), isNull);
        await _captureWorkspacePages(tester, fixture, '$label-wide');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      '$label detail restores a separate landscape background without changing its cover',
      (tester) async {
        final fixture = await _mount(tester, theme, withCustomBackground: true);
        final originalCover = fixture.catalog
            .findSeries(const SeriesId('preview-0'))!
            .coverUri;
        await tapLibraryDestination(tester, '媒体库');
        await tester.pumpAndSettle();
        Future<void> openSeries() async {
          await _tap(
            tester,
            find.byKey(const ValueKey('media-poster-preview-0')),
          );
          await _settleBackground(tester, fixture.backgroundUri!);
          await _settleCovers(tester);
        }

        await openSeries();
        final readingViewport = find.byType(SeriesReadingBackdrop);
        final artwork = find.descendant(
          of: readingViewport,
          matching: find.byType(SeriesBackgroundArtwork),
        );
        final artworkAspect = tester.getSize(artwork).aspectRatio;
        expect(
          artworkAspect,
          greaterThan(tester.getSize(readingViewport).aspectRatio),
        );
        final synopsis = find.byType(SeriesSynopsis);
        final read = find.widgetWithText(FilledButton, '继续阅读');
        final surface = find.byKey(
          const ValueKey('series-desktop-banner-surface'),
        );
        final footer = find.byKey(
          const ValueKey('series-desktop-banner-footer'),
        );
        final overview = find.byKey(const ValueKey('series-banner-overview'));
        final progressPanel = find.byKey(
          const ValueKey('series-banner-progress'),
        );
        expect(
          find.byKey(const ValueKey('series-cinematic-artwork')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('series-poster-ambient-glow')),
          findsNothing,
        );
        expect(read.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('series-author-link')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('series-publisher')), findsOneWidget);
        expect(find.text('9.2'), findsOneWidget);
        final progress = find.descendant(
          of: progressPanel,
          matching: find.textContaining('84 / 180'),
        );
        expect(progress, findsOneWidget);
        expect(
          find.descendant(of: progressPanel, matching: find.text('简体中文版')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<CNProgressBar>(
                find.descendant(
                  of: progressPanel,
                  matching: find.byType(CNProgressBar),
                ),
              )
              .value,
          closeTo(84 / 180, .0001),
        );
        expect(
          find.descendant(of: overview, matching: find.text('奇幻')),
          findsOneWidget,
        );
        expect(
          tester.getRect(overview).top - tester.getRect(read).bottom,
          inInclusiveRange(CNSpace.xs, CNSpace.md),
        );
        expect(
          tester.getTopLeft(read).dx,
          greaterThan(tester.getCenter(readingViewport).dx),
        );
        expect(
          tester.getTopLeft(progressPanel).dx,
          greaterThan(tester.getTopRight(overview).dx),
        );
        expect(
          tester.getTopLeft(overview).dy,
          closeTo(tester.getTopLeft(progressPanel).dy, .1),
        );
        expect(
          tester.getSize(overview).height,
          closeTo(tester.getSize(progressPanel).height, .1),
        );
        final facts = find.byKey(const ValueKey('series-reading-facts'));
        final title = find.descendant(
          of: footer,
          matching: find.text(_mainTitle, findRichText: true),
        );
        final surfaceBounds = tester.getRect(surface);
        expect(
          surfaceBounds.top,
          closeTo(tester.getRect(readingViewport).top, .1),
        );
        expect(
          tester.getRect(footer).bottom,
          closeTo(surfaceBounds.bottom, .1),
        );
        expect(
          tester.getRect(overview).top - surfaceBounds.bottom,
          closeTo(CNSpace.xxs, .1),
        );
        for (final item in [title, facts, read]) {
          final bounds = tester.getRect(item);
          expect(surfaceBounds.contains(bounds.topLeft), isTrue);
          expect(surfaceBounds.contains(bounds.bottomRight), isTrue);
          expect(bounds.center.dy, closeTo(tester.getCenter(read).dy, 2));
        }
        expect(
          tester.getBottomLeft(facts).dy,
          lessThan(tester.getTopLeft(overview).dy),
        );
        expect(
          tester
              .widget<SeriesCinematicHero>(find.byType(SeriesCinematicHero))
              .layout,
          SeriesReadingLayout.horizontal,
        );
        final revealSynopsis = find.descendant(
          of: synopsis,
          matching: find.byTooltip('展开简介'),
        );
        final previewText = find.descendant(
          of: synopsis,
          matching: find.byType(Text),
        );
        final collapsedHeight = tester.getSize(overview).height;
        final collapsedProgressBounds = tester.getRect(progressPanel);
        expect(collapsedHeight, lessThan(72));
        expect(find.text('展开简介'), findsNothing);
        expect(tester.widget<Text>(previewText).maxLines, 2);
        final preview = _description.split('\n\n').first;
        expect(tester.widget<Text>(previewText).data, preview);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: previewText, matching: find.byType(RichText)),
        );
        final lastCharacter = paragraph
            .getBoxesForSelection(
              TextSelection(
                baseOffset: preview.length - 1,
                extentOffset: preview.length,
              ),
            )
            .single;
        expect(
          tester.getRect(revealSynopsis).left,
          closeTo(
            tester.getRect(previewText).left + lastCharacter.right + 4,
            1,
          ),
        );
        expect(revealSynopsis.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(revealSynopsis).bottom,
          lessThanOrEqualTo(tester.getRect(previewText).bottom),
        );
        await tester.tap(revealSynopsis);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(previewText).data, _description);
        expect(tester.getSize(overview).height, greaterThan(collapsedHeight));
        expect(tester.getRect(progressPanel), collapsedProgressBounds);
        await tester.tap(find.byTooltip('收起简介'));
        await tester.pumpAndSettle();
        expect(tester.getSize(overview).height, closeTo(collapsedHeight, .1));
        expect(tester.getRect(progressPanel), collapsedProgressBounds);
        expect(
          tester.getTopLeft(synopsis).dy,
          greaterThan(tester.getBottomLeft(artwork).dy),
        );
        expect(
          fixture.catalog.findSeries(const SeriesId('preview-0'))!.coverUri,
          originalCover,
        );
        await _capture(
          tester,
          fixture.boundary,
          'series-custom-background-$label.png',
        );

        if (theme == ThemeMode.light) {
          final wideSize = tester.view.physicalSize;
          tester.view.physicalSize = const Size(1120, 800);
          tester.platformDispatcher.textScaleFactorTestValue = 1.5;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<SeriesCinematicHero>(find.byType(SeriesCinematicHero))
                .layout,
            SeriesReadingLayout.horizontal,
          );
          expect(
            tester.getRect(progressPanel).top - tester.getRect(overview).bottom,
            closeTo(CNSpace.sm, .1),
          );
          expect(read.hitTestable(), findsOneWidget);
          expect(revealSynopsis.hitTestable(), findsOneWidget);
          tester.view.physicalSize = wideSize;
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          await tester.pumpAndSettle();
        }

        if (theme == ThemeMode.dark) {
          // Close and reopen the real route: the preference must be restored
          // from the series store rather than an in-memory route field.
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(find.byType(MediaLibraryScreen), findsOneWidget);
          await openSeries();
          await _tap(
            tester,
            find.byKey(const ValueKey('series-workspace-page-metadata')),
          );
          await _tap(
            tester,
            find.byKey(const ValueKey('series-metadata-manage-background')),
          );
          expect(find.text('恢复自动'), findsOneWidget);
          await _settleCovers(tester, minimumCovers: 1);
          await _capture(tester, fixture.boundary, 'artwork-picker-dark.png');
          await tester.tap(find.text('恢复自动'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('应用背景'));
          await tester.runAsync(() async {
            for (var attempt = 0; attempt < 200; attempt++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              // Advance the dialog's reverse transition as well as real I/O.
              await tester.pump(const Duration(milliseconds: 16));
              if (find.text('恢复自动').evaluate().isEmpty) return;
            }
            fail('The background reset did not complete');
          });
          await _tap(
            tester,
            find.byKey(const ValueKey('series-workspace-page-reading')),
          );
          await _settleCovers(tester);
          expect(
            tester
                .widget<SeriesReadingBackdrop>(
                  find.byType(SeriesReadingBackdrop),
                )
                .backgroundSelection
                ?.uri,
            isNull,
          );
          final saved = await tester.runAsync(() async {
            final store = SeriesBackgroundStore(fixture.directory);
            try {
              return await store.load(const SeriesId('preview-0'));
            } finally {
              await store.dispose();
            }
          });
          expect(saved, isNull);
        }
        if (theme == ThemeMode.light) {
          await _tap(
            tester,
            find.byKey(const ValueKey('series-workspace-page-metadata')),
          );
          await _settleCovers(tester, minimumCovers: 1);
          expect(
            find.byKey(const ValueKey('series-metadata-manage-background')),
            findsOneWidget,
          );
          await _capture(
            tester,
            fixture.boundary,
            'workspace-metadata-background-light.png',
          );
          await _tap(
            tester,
            find.byKey(const ValueKey('series-metadata-manage-background')),
          );
          await _settleCovers(tester, minimumCovers: 1);
          await _capture(tester, fixture.boundary, 'artwork-picker-light.png');
          final frameBackground = find.text('框选背景…');
          await tester.ensureVisible(frameBackground);
          await tester.pumpAndSettle();
          await tester.tap(frameBackground);
          await tester.pump();
          final cropPreview = find.byType(CoverCropPreview);
          final ready = await tester.runAsync(() async {
            for (var attempt = 0; attempt < 150; attempt++) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              await tester.pump(const Duration(milliseconds: 16));
              if (cropPreview.evaluate().isNotEmpty) return true;
            }
            return false;
          });
          expect(ready, isTrue);
          expect(
            tester.widget<CoverCropPreview>(cropPreview).aspectRatio,
            closeTo(artworkAspect, .0001),
          );
          await _tap(tester, find.text('取消'));
          await _tap(tester, find.text('关闭'));
        }
        expect(
          fixture.catalog.findSeries(const SeriesId('preview-0'))!.coverUri,
          originalCover,
        );
        expect(fixture.openCount, 0);
        expect(fixture.metadata.calls, 0);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  for (final (theme, size, scale, label) in [
    (ThemeMode.light, const Size(520, 1000), 1.0, 'light-narrow'),
    (ThemeMode.dark, const Size(520, 1000), 1.5, 'dark-narrow-large-text'),
    (ThemeMode.light, const Size(930, 800), 1.0, 'light-compact-desktop'),
    (ThemeMode.light, const Size(1100, 1000), 2.0, 'light-wide-large-text'),
  ]) {
    testWidgets(
      '$label workspace keeps all four pages reachable and within the window',
      (tester) async {
        final windows = defaultTargetPlatform == TargetPlatform.windows;
        final fixture = await _mount(tester, theme);
        await tapLibraryDestination(tester, '媒体库');
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.byKey(const ValueKey('media-poster-preview-0')),
        );
        // Resize the actual open route so the sidebar-to-tabs transition and
        // inherited platform text scaling are exercised together.
        tester.view.physicalSize = size;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(
          MediaQuery.textScalerOf(
            tester.element(find.byType(SeriesWorkspaceShell)),
          ).scale(14),
          closeTo(14 * scale, .01),
        );
        if (size.width < 800) {
          expect(
            find.byKey(const ValueKey('series-workspace-tabs')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('series-workspace-sidebar')),
            findsNothing,
          );
        } else {
          expect(
            find.byKey(const ValueKey('series-workspace-sidebar')),
            findsOneWidget,
          );
        }
        await _captureWorkspacePages(
          tester,
          fixture,
          windows ? '$label-windows' : label,
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }

  for (final (theme, label) in [
    (ThemeMode.light, 'light'),
    (ThemeMode.dark, 'dark'),
  ]) {
    testWidgets(
      'iPad reading navigation shares the sidebar and artwork ($label)',
      (tester) async {
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
        addTearDown(tester.view.resetPadding);
        final fixture = await _mount(
          tester,
          theme,
          withCustomBackground: true,
          viewport: const Size(1180, 820),
        );
        await tapLibraryDestination(tester, '媒体库');
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.byKey(const ValueKey('media-poster-preview-0')),
        );
        await _settleBackground(tester, fixture.backgroundUri!);
        await _settleCovers(tester);

        final workspace = find.byType(SeriesWorkspaceShell);
        final back = find.byTooltip(
          MaterialLocalizations.of(tester.element(workspace)).backButtonTooltip,
        );
        final menu = find.byTooltip('更多操作');
        final backdrop = find.byType(SeriesReadingBackdrop);
        final sidebar = find.byKey(const ValueKey('series-workspace-sidebar'));
        final tabs = find.byKey(const ValueKey('series-workspace-tabs'));

        void checkReading(Finder navigation, double top) {
          expect(tester.getRect(backdrop).top, top);
          expect(
            find.descendant(of: navigation, matching: back).hitTestable(),
            findsOneWidget,
          );
          expect(
            find.descendant(of: backdrop, matching: menu).hitTestable(),
            findsOneWidget,
          );
          expect(tester.getSize(back), const Size.square(44));
          expect(tester.getSize(menu), const Size.square(44));
          expect(
            tester.getRect(menu).left,
            greaterThanOrEqualTo(tester.getRect(find.text(_mainTitle)).right),
          );
          expect(tester.takeException(), isNull);
        }

        checkReading(sidebar, 24);
        await _capture(
          tester,
          fixture.boundary,
          'ipad-reading-wide-$label.png',
        );
        await _tap(tester, find.byTooltip('展开作品侧栏'));
        checkReading(sidebar, 24);

        tester.view.physicalSize = const Size(768, 1024);
        await tester.pumpAndSettle();
        await _settleCovers(tester);
        expect(tester.getRect(tabs).top, 24);
        checkReading(tabs, tester.getRect(tabs).bottom);
        await _capture(
          tester,
          fixture.boundary,
          'ipad-reading-portrait-$label.png',
        );
        tester.view.physicalSize = const Size(390, 870);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        checkReading(tabs, tester.getRect(tabs).bottom);

        final menuPosition = tester.getTopLeft(menu);
        final readingScroll = find.byKey(
          const PageStorageKey('series-reading-scroll'),
        );
        await tester.drag(readingScroll, const Offset(0, -320));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CustomScrollView>(readingScroll).controller!.offset,
          greaterThan(0),
        );
        expect(tester.getTopLeft(menu), menuPosition);
        await _tap(tester, menu);
        final classic = find.text('经典详情');
        expect(classic, findsOneWidget);
        await tester.ensureVisible(classic);
        await tester.pumpAndSettle();
        expect(classic.hitTestable(), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await _tap(
          tester,
          find.byKey(const ValueKey('series-workspace-page-metadata')),
        );
        expect(find.byType(SeriesWorkspaceMetadata), findsOneWidget);
        expect(menu.hitTestable(), findsOneWidget);
        await _tap(tester, back);
        expect(find.byType(MediaLibraryScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'the original home remains a separate destination from the media library ($label)',
      (tester) async {
        final fixture = await _mount(
          tester,
          theme,
          startupPage: AppStartupPage.home,
          viewport: _homeCaptureSize,
        );
        expect(find.byType(LibraryHome), findsOneWidget);
        expect(find.byType(MediaLibraryScreen), findsNothing);
        fixture.preferences
          ..setShowHomeComicTitles(false)
          ..setHomeProgressStyle(HomeProgressStyle.percentage);
        final now = DateTime.now();
        fixture.readingStatistics.save(
          ReadingTimeSession(
            id: 'home-preview-current-week',
            localDay: readingLocalDay(now),
            target: const ReadingActivityTarget(
              documentId: 'preview-0-volume-3',
              publicationId: 'preview-0-volume-3',
              seriesId: 'preview-0',
              documentTitle: '第 3 卷',
              seriesTitle: _mainTitle,
            ),
            startedAt: now.subtract(const Duration(minutes: 43)),
            updatedAt: now,
            elapsedMilliseconds: const Duration(minutes: 43).inMilliseconds,
          ),
        );
        await tester.pumpAndSettle();
        await _settleCovers(tester);
        final viewport = tester.getRect(
          find.byKey(const ValueKey('library-home-scroll')),
        );
        final firstCovers = <Rect>[];
        for (final (section, id) in [
          ('reading', 'preview-0'),
          ('want-to-read', 'preview-5'),
          ('recent-added', 'preview-0'),
        ]) {
          expect(
            find.byKey(ValueKey('home-show-$section')).hitTestable(),
            findsOneWidget,
          );
          final poster = find.byKey(ValueKey('home-$section:$id'));
          expect(poster, findsOneWidget);
          final posterBounds = tester.getRect(poster);
          firstCovers.add(posterBounds);
          if (section == 'recent-added') {
            final artwork = find.descendant(
              of: poster,
              matching: find.byType(ComicCover),
            );
            expect(
              tester.getRect(artwork).intersect(viewport).height,
              greaterThanOrEqualTo(96),
              reason:
                  'The recent shelf should show cover artwork above the fold',
            );
          } else {
            expect(
              posterBounds.bottom,
              lessThanOrEqualTo(viewport.bottom),
              reason: '$section should show a complete poster in the capture',
            );
          }
        }
        expect(firstCovers[1].left, closeTo(firstCovers[0].left, .5));
        expect(firstCovers[2].left, closeTo(firstCovers[0].left, .5));
        expect(
          find.byKey(const ValueKey('home-want-to-read:preview-0')),
          findsNothing,
        );
        final activity = find.byKey(const ValueKey('home-activity-summary'));
        final weekly = find.byKey(const ValueKey('home-weekly-reading'));
        final notes = find.byKey(const ValueKey('home-recent-notes'));
        expect(activity, findsOneWidget);
        final activityBounds = tester.getRect(activity);
        expect(activityBounds.left, greaterThan(firstCovers[1].right));
        expect(activityBounds.top, closeTo(firstCovers[1].top, .5));
        expect(
          viewport.right - activityBounds.right,
          closeTo(firstCovers.first.left - viewport.left, .5),
        );
        expect(
          tester.getRect(notes).top,
          closeTo(tester.getRect(weekly).top, .5),
        );
        expect(
          tester.getRect(notes).left,
          greaterThan(tester.getRect(weekly).right),
        );
        expect(
          find.descendant(
            of: weekly,
            matching: find.text(
              formatReadingTime(
                fixture.readingStatistics.summary(now: now).week,
              ),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('home-note:preview-note-lighthouse')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('home-note:preview-bookmark')),
          findsNothing,
        );
        final resume = find.byKey(const ValueKey('home-reading:preview-0'));
        expect(
          find.descendant(of: resume, matching: find.text(_mainTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: resume, matching: find.byType(CNProgressBar)),
          findsOneWidget,
        );
        await _capture(tester, fixture.boundary, 'home-$label.png');

        tester.view.physicalSize = const Size(900, 1210);
        await tester.pumpAndSettle();
        final wantedRail = find.byKey(
          const ValueKey('home-shelf-want-to-read'),
        );
        expect(
          tester.getRect(activity).top,
          greaterThan(tester.getRect(wantedRail).bottom),
        );
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        await tester.pumpAndSettle();
        expect(
          tester.getRect(notes).top,
          greaterThan(tester.getRect(weekly).bottom),
        );
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = _homeCaptureSize;
        await tester.pumpAndSettle();

        await tapLibraryDestination(tester, '媒体库');
        await tester.pumpAndSettle();
        expect(find.byType(MediaLibraryScreen), findsOneWidget);
        expect(find.byType(LibraryHome), findsNothing);
        await _tap(tester, find.text('主页'));
        expect(find.byType(LibraryHome), findsOneWidget);
        expect(find.byType(MediaLibraryScreen), findsNothing);
        expect(fixture.openCount, 0);
        expect(fixture.metadata.calls, 0);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'media library card fields toggle independently from the toolbar',
    (tester) async {
      await _mount(tester, ThemeMode.light);
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      final display = find.byTooltip('卡片显示');
      final sizes = find.byTooltip('媒体库封面尺寸');
      final actions = find.byKey(const ValueKey('library-window-actions'));
      expect(find.descendant(of: actions, matching: display), findsOneWidget);
      expect(
        tester.getCenter(display).dx,
        greaterThan(tester.getCenter(sizes).dx),
      );

      final tile = find.byKey(const ValueKey('media-poster-preview-0'));
      Finder within(Finder matching) =>
          find.descendant(of: tile, matching: matching);
      final details = within(find.text('馆藏 10 卷 · 2026'));
      final title = within(find.text(_mainTitle));
      final progress = within(find.byType(CNProgressBar));
      final progressText = within(find.textContaining('阅读中'));
      final read = within(find.byKey(const ValueKey('media-read-preview-0')));
      final bookmark = within(
        find.byKey(const ValueKey('media-wanted-preview-0')),
      );
      final rating = within(find.text('9.2'));
      final originalHeight = tester.getSize(tile).height;
      for (final field in [title, details, rating, progress, progressText]) {
        expect(field, findsOneWidget);
      }
      expect(tester.widget<Text>(title).maxLines, 1);
      expect(
        tester.getTopLeft(progressText).dy - tester.getBottomLeft(progress).dy,
        inInclusiveRange(0.0, 4.0),
      );
      expect(
        tester.getRect(read).left,
        greaterThanOrEqualTo(tester.getRect(progressText).right),
      );
      expect(tester.getSize(read), const Size.square(32));
      expect(read.hitTestable(), findsOneWidget);

      final menu = find.byWidgetPredicate(
        (widget) => widget is PopupMenuButton<MediaLibraryCardField>,
      );
      Iterable<CNCheckedMenuItem<MediaLibraryCardField>> items() => tester
          .widget<PopupMenuButton<MediaLibraryCardField>>(menu)
          .itemBuilder(tester.element(menu))
          .cast<CNCheckedMenuItem<MediaLibraryCardField>>();
      expect(items().map((item) => item.checked), everyElement(isTrue));

      Future<void> toggle(MediaLibraryCardField field) async {
        await _tap(tester, display);
        await _tap(tester, find.text(field.label).hitTestable().last);
      }

      await toggle(MediaLibraryCardField.title);
      expect(title, findsNothing);
      expect(details, findsOneWidget);
      await toggle(MediaLibraryCardField.year);
      expect(within(find.text('馆藏 10 卷')), findsOneWidget);
      await toggle(MediaLibraryCardField.volumeCount);
      expect(within(find.text('馆藏 10 卷')), findsNothing);
      expect(rating, findsOneWidget);
      await toggle(MediaLibraryCardField.year);
      expect(within(find.text('2026')), findsOneWidget);
      await toggle(MediaLibraryCardField.year);
      await toggle(MediaLibraryCardField.rating);
      expect(rating, findsNothing);
      expect(progress, findsOneWidget);
      await toggle(MediaLibraryCardField.readingProgress);
      expect(progress, findsNothing);
      expect(progressText, findsNothing);
      expect(bookmark.hitTestable(), findsOneWidget);
      await toggle(MediaLibraryCardField.wantToReadBookmark);
      expect(bookmark, findsNothing);
      expect(items().map((item) => item.checked), everyElement(isFalse));
      expect(tester.getSize(tile).height, lessThan(originalHeight));
      expect(tester.widget<IconButton>(read).onPressed, isNotNull);
      expect(read.hitTestable(), findsOneWidget);
      final card = within(find.byType(CNPosterCard));
      expect(tester.widget<CNPosterCard>(card).semanticLabel, _mainTitle);
      await _tap(tester, card);
      expect(find.byType(SeriesPosterColumn), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'light media library renders real filters and poster cards',
    (tester) async {
      final fixture = await _mount(tester, ThemeMode.light);
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      expect(find.byType(MediaLibraryScreen), findsOneWidget);
      expect(find.text('12 部作品'), findsOneWidget);

      final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
      final actions = find.byKey(const ValueKey('library-window-actions'));
      final count = find.byKey(const ValueKey('library-window-count'));
      final sort = find.byKey(const ValueKey('media-sort'));
      final filters = find.byKey(const ValueKey('media-toggle-filters'));
      final sizes = find.byTooltip('媒体库封面尺寸');
      final search = find.byKey(const ValueKey('media-search'));
      expect(find.descendant(of: toolbar, matching: count), findsOneWidget);
      expect(find.byKey(const ValueKey('library-search-button')), findsNothing);
      expect(find.descendant(of: toolbar, matching: search), findsNothing);
      for (final control in [sort, filters, sizes]) {
        expect(find.descendant(of: actions, matching: control), findsOneWidget);
      }
      expect(tester.getCenter(sort).dx, lessThan(tester.getCenter(filters).dx));
      expect(
        tester.getCenter(filters).dx,
        lessThan(tester.getCenter(sizes).dx),
      );
      expect(find.byKey(const ValueKey('media-tag-奇幻')), findsNothing);
      await tester.enterText(search, '不存在的作品');
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(count).data, '0 部作品');
      await _tap(tester, find.byTooltip('清除搜索'));
      expect(tester.widget<Text>(count).data, '12 部作品');
      final posters = find.byType(CNPosterCard);
      expect(
        tester.getTopLeft(posters.at(0)).dy,
        tester.getTopLeft(posters.at(1)).dy,
      );
      expect(
        tester.getSize(posters.at(0)).width,
        tester.getSize(posters.at(1)).width,
      );
      await _settleCovers(tester);
      await _capture(tester, fixture.boundary, 'media-library-light.png');
      final posterPosition = tester.getTopLeft(posters.first);
      final popover = find.byKey(const ValueKey('media-filter-popover'));
      final tag = find.byKey(const ValueKey('media-tag-奇幻'));
      await _tap(tester, filters);
      expect(tester.getRect(popover).top, tester.getRect(filters).bottom + 8);
      expect(tester.getRect(popover).right, tester.getRect(filters).right);
      expect(tester.getTopLeft(posters.first), posterPosition);
      expect(find.byType(ModalBarrier).hitTestable(), findsNothing);

      final moreYears = find.byKey(const ValueKey('media-more-years'));
      final olderYear = find.byKey(const ValueKey('media-year-2020'));
      expect(olderYear, findsNothing);
      await _tap(tester, moreYears);
      expect(find.descendant(of: popover, matching: olderYear), findsOneWidget);
      await _tap(tester, moreYears);
      expect(olderYear, findsNothing);

      final mountedPopover = tester.element(popover);
      final preview1 = find.byKey(const ValueKey('media-poster-preview-1'));
      final recentYear = find.byKey(const ValueKey('media-year-2026'));
      final completed = find.byKey(const ValueKey('media-status-completed'));
      final clear = find.byKey(const ValueKey('media-clear-filters'));
      expect(preview1, findsOneWidget);
      expect(find.text('应用'), findsNothing);
      expect(find.text('取消'), findsNothing);
      await _tap(tester, tag);
      expect(tester.widget<Text>(count).data, '5 部作品');
      expect(preview1, findsNothing);
      expect(tester.element(popover), same(mountedPopover));
      await _settleCovers(tester);
      await _capture(
        tester,
        fixture.boundary,
        'media-library-filters-light.png',
      );
      await _tap(tester, recentYear);
      expect(tester.widget<Text>(count).data, '2 部作品');
      await _tap(tester, completed);
      expect(tester.widget<Text>(count).data, '1 部作品');
      expect(tester.element(popover), same(mountedPopover));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popover, findsNothing);
      expect(tester.widget<IconButton>(filters).focusNode!.hasFocus, isTrue);
      expect(tester.widget<Text>(count).data, '1 部作品');
      await _tap(tester, filters);
      await _tap(tester, filters);
      expect(popover, findsNothing);
      await _tap(tester, filters);
      await _tap(tester, clear);
      expect(tester.widget<Text>(count).data, '12 部作品');
      expect(tester.widget<TextButton>(clear).onPressed, isNull);
      await _tap(tester, tag);
      final inputPoint =
          tester.getRect(search).centerLeft + const Offset(48, 0);
      expect(tester.getRect(popover).contains(inputPoint), isFalse);
      await tester.tapAt(inputPoint);
      await tester.pumpAndSettle();
      expect(popover, findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(tester.widget<Text>(count).data, '5 部作品');
      await _tap(tester, filters);
      await _tap(tester, clear);
      await _tap(tester, sort);
      await _tap(tester, find.byKey(const ValueKey('media-sort-rating')));
      expect(tester.widget<Text>(count).data, '12 部作品');
      expect(search.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('media-category-all')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('media-poster-preview-0')),
        findsOneWidget,
      );
      await _tap(tester, sizes);
      await _tap(tester, find.text('小封面'));
      expect(sizes.hitTestable(), findsOneWidget);

      tester.view.physicalSize = const Size(850, 320);
      await tester.pumpAndSettle();
      await _tap(tester, filters);
      expect(tester.getRect(popover).bottom, lessThanOrEqualTo(320 - 12));
      await _tap(tester, moreYears);
      await _tap(tester, olderYear);
      expect(tester.widget<Text>(count).data, '1 部作品');
      expect(find.descendant(of: popover, matching: olderYear), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(popover, findsNothing);
      expect(fixture.openCount, 0);
      expect(fixture.metadata.calls, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<_VisualFixture> _mount(
  WidgetTester tester,
  ThemeMode theme, {
  AppStartupPage startupPage = AppStartupPage.library,
  bool withCustomBackground = false,
  bool withDocumentsDirectory = false,
  Size viewport = _captureSize,
}) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final directory = Directory.systemTemp.createTempSync('manjian-ui-preview-');
  addTearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  final fixture = _VisualFixture(directory, theme);
  fixture.preferences.setStartupPage(startupPage);
  addTearDown(fixture.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });
  await tester.runAsync(fixture.seed);
  if (withCustomBackground) await tester.runAsync(fixture.seedBackground);
  await tester.pumpWidget(
    RepaintBoundary(
      key: fixture.boundary,
      child: ComicNotesApp(
        documentsDirectory: withCustomBackground || withDocumentsDirectory
            ? '${directory.path}/documents'
            : null,
        catalog: fixture.catalog,
        annotationStore: fixture.notes,
        sources: fixture.sources,
        appPreferences: fixture.preferences,
        personalReviews: fixture.reviews,
        readingStatistics: fixture.readingStatistics,
        openDocument: (id) async {
          fixture.openCount++;
          throw const ComicDocumentException(
            'Preview navigation must not read document contents',
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _captureWorkspacePages(
  WidgetTester tester,
  _VisualFixture fixture,
  String suffix,
) async {
  final originalDocuments = fixture.catalog.entries
      .map((entry) => entry.document.id)
      .toList();
  for (final page in SeriesWorkspacePage.values) {
    final navigation = find.byKey(
      ValueKey('series-workspace-page-${page.name}'),
    );
    await _tap(tester, navigation);
    await _settleCovers(
      tester,
      minimumCovers: page == SeriesWorkspacePage.activity ? 0 : 1,
    );
    expect(navigation.hitTestable(), findsOneWidget);
    expect(find.byType(SeriesWorkspaceShell), findsOneWidget);
    final bounds = tester.getRect(find.byType(SeriesWorkspaceShell));
    final window = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.top, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(window.width));
    expect(bounds.bottom, lessThanOrEqualTo(window.height));
    final resources = find.byKey(const ValueKey('series-resource-overview'));
    final metadata = find.byKey(const ValueKey('series-metadata-local'));
    final noteSearch = find.byKey(const ValueKey('series-notes-search'));
    switch (page) {
      case SeriesWorkspacePage.reading:
        final viewport = tester.getSize(find.byType(SeriesReadingBackdrop));
        final scroll = find.byKey(
          const PageStorageKey('series-reading-scroll'),
        );
        expect(scroll, findsOneWidget);
        expect(tester.widget(scroll), isA<CustomScrollView>());
        expect(
          find.byType(SeriesPosterColumn),
          viewport.width >= 980 ? findsOneWidget : findsNothing,
        );
        expect(find.byType(SeriesCinematicHero), findsNothing);
        expect(
          find.byKey(const ValueKey('series-poster-information')),
          findsOneWidget,
        );
        expect(find.byType(SeriesVolumeRail), findsNothing);
        expect(
          find.descendant(of: scroll, matching: find.byType(SliverGrid)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: scroll,
            matching: find.byKey(const ValueKey('series-poster-reading')),
          ),
          viewport.width >= 980 ? findsNothing : findsOneWidget,
        );
        expect(find.textContaining('从北方的群山出发'), findsOneWidget);
        expect(resources, findsNothing);
        expect(metadata, findsNothing);
        expect(noteSearch, findsNothing);
        expect(
          find.byKey(const ValueKey('series-volume-batch-tools')),
          findsNothing,
        );
      case SeriesWorkspacePage.resources:
        expect(find.byType(SeriesCinematicHero), findsNothing);
        expect(find.byType(SeriesVolumeRail), findsNothing);
        expect(resources, findsOneWidget);
        expect(metadata, findsNothing);
        expect(noteSearch, findsNothing);
        expect(
          find.byKey(const ValueKey('series-volume-batch-tools')),
          findsOneWidget,
        );
      case SeriesWorkspacePage.metadata:
        expect(find.byType(SeriesWorkspaceMetadata), findsOneWidget);
        expect(metadata, findsOneWidget);
        expect(
          find.byKey(const ValueKey('series-metadata-references')),
          findsOneWidget,
        );
        expect(find.text('编辑资料'), findsOneWidget);
        expect(find.byType(SeriesCinematicHero), findsNothing);
        expect(resources, findsNothing);
        expect(noteSearch, findsNothing);
      case SeriesWorkspacePage.activity:
        expect(find.byType(SeriesWorkspaceNotes), findsOneWidget);
        expect(noteSearch, findsOneWidget);
        expect(
          find.byKey(const ValueKey('series-note-preview-note-lighthouse')),
          findsOneWidget,
        );
        expect(find.text('3 小时 26 分钟'), findsOneWidget);
        expect(find.byType(SeriesCinematicHero), findsNothing);
        expect(resources, findsNothing);
        expect(metadata, findsNothing);
    }
    expect(
      fixture.openCount,
      0,
      reason: 'Switching to ${page.label} is read-only',
    );
    expect(fixture.metadata.calls, 0);
    expect(tester.takeException(), isNull, reason: '$suffix / ${page.label}');
    await _capture(
      tester,
      fixture.boundary,
      'workspace-${page.name}-$suffix.png',
    );
  }
  expect(
    fixture.catalog.entries.map((entry) => entry.document.id),
    originalDocuments,
  );
}

Future<void> _settleBackground(WidgetTester tester, Uri expected) async {
  final backdrop = find.byType(SeriesReadingBackdrop);
  Uri? selection() =>
      tester.widget<SeriesReadingBackdrop>(backdrop).backgroundSelection?.uri;
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 100 && selection() != expected; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await tester.pump();
    }
  });
  expect(selection(), expected);
}

Future<void> _settleCovers(WidgetTester tester, {int minimumCovers = 5}) async {
  // File reads and codec callbacks need real async time under widget tests.
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 120; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      final images = find
          .byType(RawImage)
          .evaluate()
          .map((element) => element.renderObject);
      final covers = find.byType(ComicCover).evaluate().length;
      if (covers >= minimumCovers &&
          images.length >= covers &&
          images.every(
            (image) => image is RenderImage && image.image != null,
          )) {
        return;
      }
    }
    fail('The preview covers did not finish decoding');
  });
  await tester.pumpAndSettle();
  await _applySystemFontFallback(tester);
}

Future<void> _applySystemFontFallback(WidgetTester tester) async {
  // In native apps, a null font family uses the system font. The widget-test
  // engine instead resolves it to its built-in Ahem face, which registering
  // another font under the same name cannot replace. Supply only that missing
  // fallback on the real paragraphs, then lay out the actual UI again. Child
  // spans retain their own explicit families (including icon fonts), styles,
  // recognizers and semantics; no text or application widget is substituted.
  for (final paragraph
      in tester.allRenderObjects.whereType<RenderParagraph>()) {
    final span = paragraph.text;
    if (span is! TextSpan || span.style?.fontFamily != null) continue;
    paragraph.text = TextSpan(
      text: span.text,
      children: span.children,
      style: (span.style ?? const TextStyle()).copyWith(
        fontFamily: _fontFamily,
      ),
      recognizer: span.recognizer,
      mouseCursor: span.mouseCursor,
      onEnter: span.onEnter,
      onExit: span.onExit,
      semanticsLabel: span.semanticsLabel,
      semanticsIdentifier: span.semanticsIdentifier,
      locale: span.locale,
      spellOut: span.spellOut,
    );
  }
  await tester.pump();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final destination = Platform.environment['MANJIAN_UI_CAPTURE_DIR'];
  if (destination == null || destination.trim().isEmpty) return;
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(destination)..createSync(recursive: true);
      File('${directory.path}${Platform.pathSeparator}$name').writeAsBytesSync(
        bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadPreviewFonts() async {
  final custom = Platform.environment['MANJIAN_UI_FONT_PATH'];
  final candidates = [
    if (custom != null && custom.trim().isNotEmpty) custom,
    '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    '/System/Library/Fonts/PingFang.ttc',
    '/System/Library/Fonts/STHeiti Light.ttc',
    r'C:\Windows\Fonts\msyh.ttc',
  ];
  final path = candidates.where((path) => File(path).existsSync()).firstOrNull;
  if (path == null) {
    final capture = Platform.environment['MANJIAN_UI_CAPTURE_DIR'];
    if (capture != null && capture.trim().isNotEmpty) {
      fail('Set MANJIAN_UI_FONT_PATH to a Chinese font before exporting PNGs');
    }
  } else {
    final bytes = ByteData.sublistView(File(path).readAsBytesSync());
    // Load the actual Material, Linux, design-system and Cupertino families.
    // Fontless native controls receive the same family during the final render
    // pass because the engine's built-in Ahem default cannot be re-registered.
    for (final family in [
      _fontFamily,
      'Roboto',
      'sans-serif',
      'Arial',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
    ]) {
      final font = FontLoader(family)..addFont(Future.value(bytes));
      await font.load();
    }
  }
  for (final asset in {
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    'packages/cupertino_icons/CupertinoIcons':
        'packages/cupertino_icons/assets/CupertinoIcons.ttf',
  }.entries) {
    await (FontLoader(asset.key)..addFont(rootBundle.load(asset.value))).load();
  }
}

class _VisualFixture {
  _VisualFixture(this.directory, ThemeMode theme) {
    final database = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(database);
    store = DiscoveryStore(database);
    final registry = SourceRegistry([const LocalStorageSource()]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: (_) async {},
    );
    sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: importer,
      describeSources: () => const [],
      discovery: ComicDiscovery(
        store: store,
        registry: registry,
        catalog: catalog,
        importer: importer,
        metadata: metadata,
      ),
    );
    preferences
      ..setTheme(theme)
      ..setLiquidGlass(false)
      ..setStartupPage(AppStartupPage.library)
      ..setSeriesDetailStyle(SeriesDetailStyle.cinematic)
      ..setSeriesCinematicVolumeLayout(SeriesVolumeLayout.galleryMedium)
      ..setSeriesDescriptionPosition(SeriesInfoPosition.aboveVolumes)
      ..setSeriesResourceOverviewPosition(SeriesInfoPosition.belowVolumes)
      ..setMediaLibraryCoverWidth(160);
  }

  final Directory directory;
  final GlobalKey boundary = GlobalKey();
  final AppPreferencesStore preferences = AppPreferencesStore();
  final _NoNetworkMetadata metadata = _NoNetworkMetadata();
  final MemoryAnnotationStore notes = MemoryAnnotationStore();
  final PersonalReviewStore reviews = PersonalReviewStore(null);
  final ReadingStatisticsStore readingStatistics = ReadingStatisticsStore();
  late final SqliteLibraryCatalog catalog;
  late final DiscoveryStore store;
  late final SourcesController sources;
  int openCount = 0;
  Uri? backgroundUri;

  Future<void> seedBackground() async {
    await Directory('${directory.path}/documents').create();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const size = Size(1600, 900);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 900), [
          const Color(0xFF9DB9B2),
          const Color(0xFF264F5B),
        ]),
    );
    canvas.drawCircle(
      const Offset(1260, 205),
      84,
      Paint()..color = const Color(0xFFF0D2A0),
    );
    for (var layer = 0; layer < 4; layer++) {
      final base = 450.0 + layer * 115;
      final mountain = Path()..moveTo(0, base);
      for (var point = 0; point <= 8; point++) {
        mountain.lineTo(
          point * 240,
          base - 130 + ((point + layer * 2) % 3) * 100,
        );
      }
      mountain
        ..lineTo(1600, 900)
        ..lineTo(0, 900)
        ..close();
      canvas.drawPath(
        mountain,
        Paint()
          ..color = Color.lerp(
            const Color(0xFF80A6A3),
            const Color(0xFF1D424D),
            layer / 3,
          )!,
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(1600, 900);
    final backgrounds = SeriesBackgroundStore(directory);
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      backgroundUri = await backgrounds.importBytes(
        const SeriesId('preview-0'),
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      await backgrounds.dispose();
      image.dispose();
      picture.dispose();
    }
  }

  Future<void> seed() async {
    const titles = [
      _mainTitle,
      '长夜邮局',
      '星河旅人',
      '雨巷拾光',
      '风起海岸',
      '迷雾列车',
      '青空书店',
      '月下航线',
      '旧城新梦',
      '远方日记',
      '林间回声',
      '冬日灯塔',
    ];
    const tags = [
      ['奇幻', '冒险', '治愈'],
      ['悬疑', '日常'],
      ['科幻', '奇幻', '冒险'],
      ['青春', '日常'],
      ['旅行', '治愈'],
      ['奇幻', '悬疑'],
      ['日常', '治愈'],
      ['奇幻', '旅行'],
      ['青春', '城市'],
      ['旅行', '日常'],
      ['奇幻', '自然'],
      ['治愈', '城市'],
    ];
    for (var index = 0; index < titles.length; index++) {
      final id = SeriesId('preview-$index');
      final volumeCount = index == 0 ? 10 : 1;
      final covers = <Uri>[];
      for (var volume = 1; volume <= volumeCount; volume++) {
        final cover = File('${directory.path}/cover-$index-$volume.png');
        await _drawCover(cover, titles[index], index, volume);
        covers.add(cover.uri);
      }
      final date = DateTime.utc(2026, 11, 18 - index);
      final series = Series(
        id: id,
        title: titles[index],
        author: index == 0 ? _mainAuthor : const ['浅川', '青禾', '小舟'][index % 3],
        description: index == 0 ? _description : '一段关于相遇、远行与日常微光的原创故事。',
        coverUri: covers.first,
        publicationStatus: index % 3 == 1
            ? PublicationStatus.completed
            : PublicationStatus.ongoing,
        createdAt: date,
        updatedAt: date,
      );
      for (var volume = 1; volume <= volumeCount; volume++) {
        final documentId = DocumentId('preview-$index-volume-$volume');
        final read = index == 0 && volume <= 2 || index == 4 || index == 8;
        final reading = index == 0 && volume == 3 || index == 2 || index == 6;
        catalog.add(
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId(documentId.value),
              seriesId: id,
              title: '第 $volume 卷',
              number: volume,
              sortOrder: volume,
              releaseDate: DateTime.utc(2026 - index % 7, 3, volume),
              coverUri: covers[volume - 1],
            ),
            document: Document(
              id: documentId,
              format: DocumentFormat.cbz,
              title: '${titles[index]} · 第 $volume 卷',
              pageCount: 180,
              createdAt: date,
              updatedAt: date,
            ),
            edition: '简体中文版',
            editionIsManual: true,
            progress: read || reading
                ? DocumentProgress(
                    documentId: documentId,
                    pageIndex: read ? 179 : 83,
                    completed: read,
                    updatedAt: DateTime.utc(2026, 11, read ? 15 : 18),
                  )
                : null,
          ),
        );
      }
      // Use the same explicit local status edit as a real user. Otherwise
      // metadata without serialization evidence correctly adopts "unknown".
      catalog.saveSeries(series, lockFields: const {'publication_status'});
      store.applyMetadata(id.value, {
        'id': 910000 + index,
        'name': series.title,
        'name_cn': series.title,
        'author': series.author,
        'summary': series.description,
        'aliases': <String>[],
        'tags': tags[index],
        'score': 9.2 - index * .13,
        'votes': 1280 + index * 83,
        'releaseDate': '${2026 - index % 7}-03-01',
        'publisher': '青岸书房',
      });
      expect(
        catalog.findSeries(id)?.publicationStatus,
        series.publicationStatus,
      );
      if (index == 0 || index == 5 || index == 9) {
        catalog.setWantToRead(id, true);
      }
    }
    const mainId = SeriesId('preview-0');
    const mainDocument = DocumentId('preview-0-volume-3');
    final savedAt = DateTime.utc(2026, 11, 18, 14);
    for (final (id, page, title, body) in [
      ('lighthouse', 83, '灯塔亮起的这一刻', '安静的留白让海风有了声音。想再看一遍这里的分镜。'),
      ('letter', 46, '一封没有寄出的信', '回头看才发现，邮差一直替别人保存着自己的想念。'),
    ]) {
      notes.save(
        Annotation(
          id: 'preview-note-$id',
          documentId: mainDocument,
          pageId: '${mainDocument.value}-page-$page',
          pageIndex: page,
          publicationId: const PublicationId('preview-0-volume-3'),
          source: const AnnotationSourceSnapshot(
            seriesId: mainId,
            seriesTitle: _mainTitle,
            publicationTitle: '第 3 卷',
            format: 'cbz',
          ),
          kind: AnnotationKind.pageNote,
          title: title,
          body: body,
          createdAt: savedAt.subtract(Duration(minutes: 83 - page)),
          updatedAt: savedAt.subtract(Duration(minutes: 83 - page)),
        ),
      );
    }
    notes.save(
      Annotation(
        id: 'preview-bookmark',
        documentId: mainDocument,
        pageId: '${mainDocument.value}-page-112',
        pageIndex: 112,
        kind: AnnotationKind.bookmark,
        title: '下一次从这片海开始',
        body: '',
        createdAt: savedAt,
        updatedAt: savedAt,
      ),
    );
    reviews.save(
      ReviewTarget.series(mainId),
      rating: 9,
      comment: '喜欢它缓慢而温柔的节奏。每一卷都像收到一封远方的来信。',
      expectedRevision: 0,
    );
    readingStatistics.save(
      ReadingTimeSession(
        id: 'preview-reading-time',
        localDay: '2026-11-18',
        target: const ReadingActivityTarget(
          documentId: 'preview-0-volume-3',
          publicationId: 'preview-0-volume-3',
          seriesId: 'preview-0',
          documentTitle: '第 3 卷',
          seriesTitle: _mainTitle,
        ),
        startedAt: savedAt.subtract(const Duration(hours: 3, minutes: 26)),
        updatedAt: savedAt,
        elapsedMilliseconds: const Duration(
          hours: 3,
          minutes: 26,
        ).inMilliseconds,
      ),
    );
  }

  void dispose() {
    sources.dispose();
    preferences.dispose();
    reviews.dispose();
    readingStatistics.dispose();
    catalog.close();
  }
}

class _NoNetworkMetadata implements SeriesMetadataProvider {
  int calls = 0;

  Never _unexpected() {
    calls++;
    throw StateError('Visual fixtures must only use saved metadata');
  }

  @override
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false}) =>
      _unexpected();
  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) =>
      _unexpected();
  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) => _unexpected();
}

/// Original geometric artwork for this test; no downloaded or product assets.
Future<void> _drawCover(File file, String title, int index, int volume) async {
  const palettes = [
    [Color(0xFF173D4C), Color(0xFF429D99), Color(0xFFF3D19B)],
    [Color(0xFF392E56), Color(0xFF907693), Color(0xFFE8B888)],
    [Color(0xFF102945), Color(0xFF5D6CA8), Color(0xFFDBB8D6)],
    [Color(0xFF2F4E53), Color(0xFF6A9F9D), Color(0xFFECDBC4)],
    [Color(0xFF234E66), Color(0xFF86BFC3), Color(0xFFF1D5A2)],
    [Color(0xFF45444D), Color(0xFF979987), Color(0xFFE4CAA0)],
  ];
  final palette = palettes[index % palettes.length];
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const bounds = Rect.fromLTWH(0, 0, 480, 720);
  canvas.drawRect(
    bounds,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(420, 720), [
        palette[0],
        palette[1],
      ]),
  );
  final accent = Paint()..color = palette[2];
  canvas.drawCircle(Offset(325 - volume * 5, 132), 66, accent);

  if (index % 3 == 1) {
    for (var building = 0; building < 8; building++) {
      final height = 130.0 + (building * 47 + volume * 19) % 170;
      final left = building * 68.0 - 12;
      canvas.drawRect(
        Rect.fromLTWH(left, 390 - height, 54, height + 320),
        Paint()..color = Color.lerp(palette[0], palette[1], building / 14)!,
      );
      for (var row = 0; row < 6; row++) {
        for (var column = 0; column < 2; column++) {
          if ((row + column + building) % 3 == 0) continue;
          canvas.drawRect(
            Rect.fromLTWH(
              left + 11 + column * 23,
              408 - height + row * 28,
              8,
              12,
            ),
            Paint()..color = palette[2].withValues(alpha: .65),
          );
        }
      }
    }
  } else {
    for (var layer = 0; layer < 4; layer++) {
      final y = 190.0 + layer * 88;
      final path = Path()..moveTo(-30, y + 140);
      for (var peak = 0; peak < 6; peak++) {
        path.lineTo(
          peak * 110.0 - 30,
          y + ((peak + layer + volume) % 2 == 0 ? -45 : 65),
        );
      }
      path
        ..lineTo(510, 720)
        ..lineTo(-30, 720)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = Color.lerp(palette[1], palette[0], .18 + layer * .21)!,
      );
    }
    if (index % 3 == 2) {
      for (var star = 0; star < 34; star++) {
        final x = (star * 97 + 23) % 470 + 5.0;
        final y = (star * 59 + volume * 9) % 240 + 20.0;
        canvas.drawCircle(
          Offset(x, y),
          star % 4 == 0 ? 2 : 1,
          Paint()..color = Colors.white.withValues(alpha: .7),
        );
      }
      canvas.drawArc(
        const Rect.fromLTWH(120, 45, 310, 190),
        -.5,
        math.pi * 1.3,
        false,
        Paint()
          ..color = palette[2].withValues(alpha: .45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }
  canvas.drawRect(
    const Rect.fromLTWH(0, 430, 480, 290),
    Paint()
      ..shader = ui.Gradient.linear(
        const Offset(0, 430),
        const Offset(0, 720),
        [palette[0].withValues(alpha: 0), palette[0]],
      ),
  );

  void label(String value, Offset position, double size, {double spacing = 0}) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          fontFamily: _fontFamily,
          fontSize: size,
          fontWeight: FontWeight.w500,
          letterSpacing: spacing,
          color: const Color(0xFFF4F1E6),
          height: 1.2,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 400);
    painter.paint(canvas, position);
    painter.dispose();
  }

  label(title, const Offset(38, 508), 58, spacing: 2);
  label('一本关于远方与相遇的故事', const Offset(42, 593), 18, spacing: 2);
  canvas.drawLine(
    const Offset(42, 639),
    const Offset(438, 639),
    Paint()
      ..color = palette[2].withValues(alpha: .55)
      ..strokeWidth = 1,
  );
  label('青岸书房  /  原创绘本', const Offset(42, 656), 13, spacing: 2);
  label(volume.toString().padLeft(2, '0'), const Offset(382, 650), 28);

  final picture = recorder.endRecording();
  final image = await picture.toImage(480, 720);
  picture.dispose();
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await file.writeAsBytes(
      png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}
