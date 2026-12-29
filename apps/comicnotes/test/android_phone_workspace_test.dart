import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/library/library_window_toolbar.dart';
import 'package:comicnotes/features/notes/notes_gallery.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_page.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';
import 'remote_fixture.dart';
import 'shelf_contents_test.dart' show book;

const _android = TargetPlatformVariant({TargetPlatform.android});

void main() {
  testWidgets(
    'Android phone uses bottom destinations and system back on subpages',
    (tester) async {
      _phoneViewport(tester);
      final catalog = MemoryLibraryCatalog([book('sample')]);
      final remote = RemoteFixture(remoteArchive(count: 1));
      final sources = SourcesController(
        registry: SourceRegistry([remote]),
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        ),
        describeSources: () => [
          BrowseSourceInfo(remote.id, '测试网盘', SourceLocator('root'), ''),
        ],
      );
      addTearDown(sources.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, sources: sources, androidTablet: true),
      );
      await tester.pumpAndSettle();

      final phoneTools = find.byType(PhoneLibraryTools);
      final searchButton = find.byKey(const ValueKey('library-search-button'));
      final importButton = find.byKey(const ValueKey('library-import-menu'));
      final statistics = find.byTooltip('阅读统计');
      expect(phoneTools, findsOneWidget);
      for (final action in [searchButton, importButton, statistics]) {
        expect(
          find.descendant(of: phoneTools, matching: action).hitTestable(),
          findsOneWidget,
        );
        expect(tester.getRect(action).top, greaterThanOrEqualTo(24));
      }
      expect(find.byType(CNSidebar), findsNothing);
      expect(libraryDestination('媒体库'), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('home-title'))).data,
        '在读',
      );
      final labels = ['在读', '书库', '网盘', '笔记', '设置'];
      for (final label in labels) {
        final tab = _tab(label);
        expect(tab.hitTestable(), findsOneWidget);
        expect(tester.getRect(tab).bottom, lessThanOrEqualTo(890 - 24));
      }

      await _tap(tester, importButton);
      for (final label in [
        '临时打开本地漫画…',
        '导入本地文件…',
        '导入本地文件夹…',
        '浏览网盘漫画…',
        '手动创建条目…',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await _tap(tester, statistics);
      expect(find.byType(ReadingStatisticsPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryHome), findsOneWidget);

      await _tap(tester, searchButton);
      final searchField = find.byKey(const ValueKey('global-search-field'));
      expect(searchField.hitTestable(), findsOneWidget);
      await tester.enterText(searchField, 'sample');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(searchField, findsNothing);
      expect(find.byType(LibraryHome), findsOneWidget);

      void expectSelectedTab(String selected) {
        for (final label in labels) {
          final tab = _tab(label);
          expect(tab.hitTestable(), findsOneWidget);
          expect(
            tester.getSemantics(tab),
            isSemantics(
              label: label,
              isButton: true,
              isSelected: label == selected,
              hasTapAction: true,
            ),
          );
        }
      }

      await _tap(tester, _tab('笔记'));
      expect(find.byType(NotesGallery), findsOneWidget);
      await _tap(tester, _tab('网盘'));
      expect(find.byType(SourcesScreen), findsOneWidget);
      expect(find.text('测试网盘'), findsOneWidget);
      await _tap(tester, _tab('设置'));
      expect(find.byType(SettingsPage), findsOneWidget);
      expectSelectedTab('设置');
      await _tap(tester, _tab('网盘'));
      expect(find.byType(SourcesScreen), findsOneWidget);
      expect(find.text('测试网盘'), findsOneWidget);
      expectSelectedTab('网盘');
      await _tap(tester, _tab('设置'));
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _android,
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      'phone cloud selection stays above the navigation bar on $platform',
      (tester) async {
        _phoneViewport(tester);
        tester.view.physicalSize = const Size(390, 844);
        tester.view.padding = FakeViewPadding(
          top: 24,
          bottom: platform == TargetPlatform.iOS ? 34 : 10,
        );
        final catalog = MemoryLibraryCatalog();
        final remote = RemoteFixture(remoteArchive(count: 1));
        final sources = SourcesController(
          registry: SourceRegistry([remote]),
          catalog: catalog,
          importer: AddRemotePublication(
            catalog: catalog,
            validateFirstPage: checkImage,
          ),
          describeSources: () => [
            BrowseSourceInfo(
              remote.id,
              '测试网盘',
              SourceLocator('opaque-root'),
              '',
              providerId: 'baidu',
            ),
          ],
        );
        addTearDown(sources.dispose);
        addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
        await tester.pumpWidget(
          ComicNotesApp(
            catalog: catalog,
            sources: sources,
            iPhone: platform == TargetPlatform.iOS,
            androidTablet: platform == TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();
        await _tap(tester, _tab('网盘'));
        await _tap(tester, find.text('测试网盘'));
        await _tap(tester, find.text('Folder'));
        await _tap(tester, find.text('选择'));
        await _tap(tester, find.text('全选当前结果').hitTestable());
        final button = find.widgetWithText(FilledButton, '导入所选 1 本');
        final nav = find.byKey(const ValueKey('phone-library-tabs'));
        void expectSelectionAboveTabs() {
          expect(button.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(button).bottom,
            lessThanOrEqualTo(tester.getRect(nav).top),
          );
        }

        expectSelectionAboveTabs();
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();
        expectSelectionAboveTabs();
        expect(tester.takeException(), isNull);
        await _tap(tester, button.hitTestable());
        expect(find.text('加入书库'), findsOneWidget);
        expect(find.byType(SettingsPage), findsNothing);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  testWidgets(
    'Android tablet resize preserves the phone library section and workspace state',
    (tester) async {
      _phoneViewport(tester);
      final catalog = MemoryLibraryCatalog([book('sample')]);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, androidTablet: true),
      );
      await tester.pumpAndSettle();
      expect(_tab('网盘'), findsNothing);
      await _tap(tester, _tab('书库'));
      final title = find.byKey(const ValueKey('media-library-title'));
      expect(tester.widget<Text>(title).data, '书库');

      await _tap(tester, find.byTooltip('书库分类'));
      expect(find.widgetWithText(ListTile, '所有作品'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ListTile, '漫画'));
      expect(tester.widget<Text>(title).data, '漫画');
      final library = find.byType(LibraryScreen);
      final state = tester.state(library);

      tester.view.physicalSize = const Size(1100, 850);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone-library-tabs')), findsNothing);
      expect(tester.state(library), same(state));
      expect(tester.widget<Text>(title).data, '漫画');
      expect(
        tester.widget<CNSidebarItem>(librarySidebarItem('漫画')).selected,
        isTrue,
      );
      expect(find.byType(LibraryPageTools), findsOneWidget);

      tester.view.physicalSize = const Size(410, 890);
      await tester.pumpAndSettle();
      expect(_tab('书库').hitTestable(), findsOneWidget);
      expect(tester.state(library), same(state));
      expect(tester.widget<Text>(title).data, '漫画');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(title).data, '书库');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: _android,
  );

  testWidgets(
    'Android phone shelf actions open their forms after dismissing the categories',
    (tester) async {
      _phoneViewport(tester);
      final catalog = MemoryLibraryCatalog();
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, androidTablet: true),
      );
      await tester.pumpAndSettle();
      await _tap(tester, _tab('书库'));
      final categories = find.byTooltip('书库分类');
      await _tap(tester, categories);
      await _tap(tester, find.widgetWithText(ListTile, '新建书架'));

      final field = find.descendant(
        of: find.byType(CNDialog),
        matching: find.byType(TextFormField),
      );
      expect(field.hitTestable(), findsOneWidget);
      await tester.enterText(field, '周末阅读');
      await _tap(tester, find.widgetWithText(FilledButton, '创建'));
      final shelf = catalog.shelves.single;
      expect(shelf.title, '周末阅读');

      await _tap(tester, categories);
      await _tap(tester, find.byTooltip('管理书架 周末阅读'));
      await _tap(tester, find.text('重命名书架'));
      expect(field.hitTestable(), findsOneWidget);
      expect(tester.widget<TextFormField>(field).initialValue, '周末阅读');
      await tester.enterText(field, '睡前阅读');
      await _tap(tester, find.widgetWithText(FilledButton, '保存'));

      expect(catalog.shelves.single.id, shelf.id);
      expect(catalog.shelves.single.title, '睡前阅读');
      await _tap(tester, categories);
      expect(find.widgetWithText(ListTile, '睡前阅读'), findsOneWidget);
      expect(find.widgetWithText(ListTile, '周末阅读'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: _android,
  );
}

void _phoneViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(410, 890);
  tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetPadding);
}

Finder _tab(String label) => find.descendant(
  of: find.byKey(const ValueKey('phone-library-tabs')),
  matching: find.text(label),
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
