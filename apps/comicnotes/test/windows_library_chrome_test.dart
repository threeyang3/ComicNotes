import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

const _chrome = MethodChannel('comicnotes/window-chrome');
const _toolbar = ValueKey('library-window-toolbar');
const _drag = ValueKey('library-window-drag-region');
const _pageTitle = ValueKey('library-page-title');

void main() {
  testWidgets(
    'Windows keeps the integrated toolbar around popups and restores the caption for full pages',
    (tester) async {
      final calls = await _mountWindowsWorkspace(tester);

      List<bool> integrationChanges() => [
        for (final call in calls)
          if (call.method == 'setIntegratedTitlebar')
            (call.arguments as Map)['enabled'] as bool,
      ];

      final toolbar = find.byKey(_toolbar);
      final globalControls = find.descendant(
        of: toolbar,
        matching: find.byKey(
          const ValueKey('library-global-titlebar-controls'),
        ),
      );
      expect(
        find.descendant(of: globalControls, matching: find.byType(IconButton)),
        findsNWidgets(3),
      );
      expect(
        find.descendant(of: toolbar, matching: libraryDestination('媒体库')),
        findsNothing,
      );
      expect(librarySidebarItem('网盘来源'), findsNothing);
      final drag = find.byKey(_drag);
      final title = find.byKey(_pageTitle);
      expect(integrationChanges(), [true]);
      expect(tester.widget<Text>(title).data, '主页');
      expect(find.byKey(const ValueKey('library-window-title')), findsNothing);
      expect(
        tester.getTopLeft(title).dy,
        greaterThan(tester.getRect(toolbar).bottom),
      );

      final window = tester.getRect(toolbar);
      final dragRegion = tester.getRect(drag);
      expect(dragRegion.right, window.right - 138);
      expect(dragRegion.width, greaterThan(40));
      expect(
        calls.lastWhere((call) => call.method == 'updateDragRegion').arguments,
        {
          'left': dragRegion.left,
          'top': dragRegion.top,
          'width': dragRegion.width,
          'height': dragRegion.height,
        },
      );

      final import = find.descendant(
        of: toolbar,
        matching: find.byKey(const ValueKey('library-import-menu')),
      );
      await tester.tap(import);
      await tester.pumpAndSettle();
      expect(find.text('临时打开本地漫画…'), findsOneWidget);
      expect(integrationChanges(), [true]);
      expect(tester.getRect(drag), dragRegion);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      final search = find.descendant(
        of: toolbar,
        matching: find.byKey(const ValueKey('library-search-button')),
      );
      final sidebarToggle = find.byKey(const ValueKey('sidebar-collapse'));
      final sidebarCenter = tester.getCenter(sidebarToggle);
      final importCenter = tester.getCenter(import);
      final searchCenter = tester.getCenter(search);
      expect(importCenter.dy, closeTo(sidebarCenter.dy, 1));
      expect(searchCenter.dy, closeTo(sidebarCenter.dy, 1));
      expect(importCenter.dx - sidebarCenter.dx, greaterThan(0));
      expect(
        searchCenter.dx - importCenter.dx,
        closeTo(importCenter.dx - sidebarCenter.dx, 1),
      );
      expect(searchCenter.dx, lessThan(dragRegion.left));
      await tester.tap(search);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(title).data, '搜索');
      final field = find.byType(GlobalSearchField);
      expect(tester.getRect(field).top, greaterThan(window.bottom));
      expect(find.descendant(of: toolbar, matching: field), findsNothing);

      final navigator = Navigator.of(tester.element(toolbar));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final home = find.byType(LibraryHome);
      final homeElement = tester.element(home);
      navigator.push<void>(
        PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          pageBuilder: (_, _, _) => const Scaffold(body: Text('作品详情')),
        ),
      );
      await tester.pumpAndSettle();
      expect(integrationChanges(), [true, false]);
      expect(find.text('作品详情'), findsOneWidget);
      expect(toolbar, findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(integrationChanges(), [true, false, true]);
      expect(drag, findsOneWidget);
      expect(tester.element(home), same(homeElement));
      expect(calls.last.method, 'updateDragRegion');

      tester.view.physicalSize = const Size(420, 650);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(import.hitTestable(), findsOneWidget);
      expect(search.hitTestable(), findsOneWidget);
      expect(tester.getRect(drag).width, greaterThan(0));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows online comics keeps the integrated caption and restores the library drag region',
    (tester) async {
      final calls = await _mountWindowsWorkspace(tester);

      List<bool> integrationChanges() => [
        for (final call in calls)
          if (call.method == 'setIntegratedTitlebar')
            (call.arguments as Map)['enabled'] as bool,
      ];

      void expectPublishedDragRegion(Rect region) {
        expect(
          calls
              .lastWhere((call) => call.method == 'updateDragRegion')
              .arguments,
          {
            'left': region.left,
            'top': region.top,
            'width': region.width,
            'height': region.height,
          },
        );
      }

      final libraryDrag = find.byKey(_drag);
      final homeRegion = tester.getRect(libraryDrag);
      await tapLibrarySidebar(tester, '在线漫画');
      await tester.pumpAndSettle();

      expect(integrationChanges(), [true]);
      final onlineDrag = find.byKey(
        const ValueKey('web-comic-window-drag-region'),
      );
      final caption = find.byKey(
        const ValueKey('web-comic-window-caption-space'),
      );
      final dragRegion = tester.getRect(onlineDrag);
      final captionRegion = tester.getRect(caption);
      expect(dragRegion.width, greaterThan(0));
      expect(dragRegion.top, homeRegion.top);
      expect(dragRegion.right, captionRegion.left);
      expect(captionRegion.width, 138);
      expect(captionRegion.right, tester.getSize(find.byType(Scaffold)).width);
      expectPublishedDragRegion(dragRegion);

      final backTooltip = MaterialLocalizations.of(
        tester.element(onlineDrag),
      ).backButtonTooltip;
      final back = find.byTooltip(backTooltip).hitTestable();
      expect(back, findsOneWidget);
      expect(tester.getRect(back).right, lessThanOrEqualTo(dragRegion.left));
      await tester.tap(find.byTooltip('阅读历史'));
      await tester.pumpAndSettle();
      expect(find.text('阅读历史'), findsOneWidget);
      expect(integrationChanges(), [true]);
      expectPublishedDragRegion(tester.getRect(onlineDrag));
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(tester.getRect(onlineDrag), dragRegion);
      expectPublishedDragRegion(dragRegion);

      tester.view.physicalSize = const Size(420, 720);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.getRect(onlineDrag).width, greaterThan(32));
      expect(tester.getRect(caption).right, 420);
      for (final tooltip in ['阅读历史', '打开作品链接', '导入书源']) {
        expect(find.byTooltip(tooltip).hitTestable(), findsOneWidget);
      }
      expect(back, findsOneWidget);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      tester.view.physicalSize = const Size(1000, 720);
      await tester.pumpAndSettle();
      await tester.tap(back);
      await tester.pumpAndSettle();

      expect(integrationChanges(), [true]);
      expect(onlineDrag, findsNothing);
      expect(tester.getRect(libraryDrag), homeRegion);
      expectPublishedDragRegion(homeRegion);

      await tapLibrarySidebar(tester, '在线收藏');
      await tester.pumpAndSettle();
      expect(find.text('还没有在线收藏'), findsOneWidget);
      expectPublishedDragRegion(tester.getRect(onlineDrag));
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(integrationChanges(), [true]);
      expectPublishedDragRegion(homeRegion);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows groups destinations in the sidebar and preserves narrow navigation',
    (tester) async {
      final preferences = AppPreferencesStore()
        ..setStartupPage(AppStartupPage.home);
      addTearDown(preferences.dispose);
      await _mountWindowsWorkspace(
        tester,
        preferences: preferences,
        withSources: true,
      );
      final sidebar = find.byType(LibrarySidebar);
      final items = find.descendant(
        of: sidebar,
        matching: find.byType(CNSidebarItem),
      );
      expect(
        tester.widgetList<CNSidebarItem>(items).map((item) => item.label),
        [
          '主页',
          '媒体库',
          '漫画',
          '在线漫画',
          '在线收藏',
          '画集',
          '轻小说',
          '题材标签',
          '欲读清单',
          '文件',
          '笔记',
          '阅读统计',
          '网盘来源',
          '设置',
        ],
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('library-shelves-toggle')))
            .bottom,
        lessThan(tester.getRect(librarySidebarItem('阅读统计')).top),
      );
      for (final label in ['媒体库', '题材标签', '阅读统计', '网盘来源', '设置']) {
        await tapLibrarySidebar(tester, label);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(find.byKey(_pageTitle)).data, label);
        final active = tester.widget<CNSidebarItem>(librarySidebarItem(label));
        expect(active.selected, isTrue);
        final typography = active.labelStyle!;
        expect(typography.fontFamily, 'Microsoft YaHei UI');
        expect(typography.fontSize, 14);
        expect(typography.fontWeight, FontWeight.w400);
      }

      await tapLibrarySidebar(tester, '主页');
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(420, 650);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pumpAndSettle();
      expect(sidebar, findsNothing);
      await tester.tap(find.byTooltip('展开侧栏'));
      await tester.pumpAndSettle();
      expect(sidebar, findsOneWidget);
      preferences.setSidebarIconsOnly(true);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('compact-sidebar-阅读统计')));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.byKey(_pageTitle)).data, '阅读统计');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows fallback still exposes the original toolbar destinations',
    (tester) async {
      await _mountWindowsWorkspace(tester, integrated: false);
      expect(find.byKey(_drag), findsNothing);
      expect(librarySidebarItem('媒体库'), findsNothing);
      expect(libraryDestination('媒体库'), findsOneWidget);
      await tapLibraryDestination(tester, '媒体库');
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('library-window-title'));
      expect(tester.widget<Text>(title).data, '媒体库');
      await tapLibrarySidebar(tester, '在线漫画');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('web-comic-window-drag-region')),
        findsNothing,
      );
      expect(find.byTooltip('阅读历史').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(title).data, '媒体库');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Windows aligns Manga page actions with the trailing content edge',
    (tester) async {
      await _mountWindowsWorkspace(tester);
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();

      final title = find.byKey(_pageTitle);
      final count = find.byKey(const ValueKey('library-page-count'));
      final search = find.byKey(const ValueKey('media-search'));
      final categories = find.byKey(const ValueKey('media-category-group'));
      final group = find.byKey(const ValueKey('library-page-actions'));
      final sort = find.byKey(const ValueKey('media-sort'));
      final actions = [
        sort,
        find.byKey(const ValueKey('media-toggle-filters')),
        find.byTooltip('卡片显示'),
      ];
      void expectTrailingActions() {
        expect(
          tester.getRect(group).right,
          closeTo(tester.getRect(categories).right, 1),
        );
        expect(
          tester.getRect(group).bottom,
          lessThan(tester.getRect(search).top),
        );
        for (final action in actions) {
          expect(
            find.descendant(of: group, matching: action).hitTestable(),
            findsOneWidget,
          );
        }
      }

      final titleText = tester.widget<Text>(title);
      expect(titleText.data, '漫画');
      expect(titleText.style?.fontFamily, 'Microsoft YaHei UI');
      expect(titleText.style?.fontSize, 20);
      expect(titleText.style?.fontWeight, FontWeight.w600);
      final countStyle = tester.widget<Text>(count).style;
      expect(countStyle?.fontFamily, 'Microsoft YaHei UI');
      expect(countStyle?.fontSize, 13);
      expect(
        tester.getRect(count).left,
        greaterThan(tester.getRect(title).right),
      );
      expect(
        tester.getCenter(count).dy,
        closeTo(tester.getCenter(title).dy, 1),
      );
      expectTrailingActions();

      tester.view.physicalSize = const Size(580, 650);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(group).top,
        greaterThan(tester.getRect(count).bottom),
      );
      expectTrailingActions();
      await tester.tap(sort);
      await tester.pumpAndSettle();
      expect(find.text('最近加入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

Future<List<MethodCall>> _mountWindowsWorkspace(
  WidgetTester tester, {
  AppPreferencesStore? preferences,
  bool withSources = false,
  bool integrated = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 720);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_chrome, (call) async {
    calls.add(call);
    if (integrated &&
        call.method == 'setIntegratedTitlebar' &&
        (call.arguments as Map)['enabled'] == true) {
      return {'height': 36.0, 'topInset': 0.0, 'trailingInset': 138.0};
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_chrome, null));
  final appPreferences =
      preferences ??
      (AppPreferencesStore()..setStartupPage(AppStartupPage.home));
  if (preferences == null) addTearDown(appPreferences.dispose);
  final catalog = MemoryLibraryCatalog();
  final sources = withSources
      ? SourcesController(
          registry: SourceRegistry([]),
          catalog: catalog,
          importer: AddRemotePublication(
            catalog: catalog,
            validateFirstPage: (_) async {},
          ),
          describeSources: () => [],
        )
      : null;
  if (sources != null) addTearDown(sources.dispose);
  await tester.pumpWidget(
    ComicNotesApp(
      catalog: catalog,
      appPreferences: appPreferences,
      sources: sources,
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}
