import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'shelf_contents_test.dart' show book;

void main() {
  test(
    'reading state intersects storage and manual want-to-read membership',
    () {
      final entries = [
        book('unread', series: 'next'),
        book('reading', read: true),
        book('finished', read: true, completed: true),
      ];
      expect(
        filterLibraryEntries(entries, '欲读清单'),
        isEmpty,
        reason: 'Unread entries must never populate the manual list.',
      );
      expect(
        filterLibraryEntries(
          entries,
          '欲读清单',
          wantToRead: {const SeriesId('s')},
        ).map((e) => e.document.id.value),
        ['reading', 'finished'],
      );
      expect(
        filterLibraryEntries(
          entries,
          '已下载',
          downloaded: {
            const DocumentId('reading'),
            const DocumentId('finished'),
          },
          reading: LibraryReadingFilter.completed,
        ).single.document.id.value,
        'finished',
      );
      expect(
        filterLibraryEntries(
          entries,
          '全部',
          reading: LibraryReadingFilter.unread,
        ).single.document.id.value,
        'unread',
      );
    },
  );

  testWidgets(
    'home is default; library has no duplicate reading destinations',
    (tester) async {
      _viewport(tester);
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog([book('a')])),
      );
      expect(find.byType(LibraryHome), findsOneWidget);
      final destinations = tester.widgetList<CNSidebarItem>(
        find.byType(CNSidebarItem),
      );
      expect(destinations.first.label, '主页');
      expect(destinations.map((item) => item.label), isNot(contains('搜索')));
      expect(destinations.where((e) => e.selected).single.label, '主页');
      final railScroll = find.descendant(
        of: find.byType(CNSidebar),
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(railScroll).position.maxScrollExtent,
        0,
      );
      expect(
        destinations.map((e) => e.label),
        containsAll(['全部', '画集', '欲读清单', '已下载', '本地导入']),
      );
      expect(destinations.map((e) => e.label), isNot(contains('最近阅读')));
      expect(destinations.map((e) => e.label), isNot(contains('正在阅读')));
      expect(destinations.map((e) => e.label), isNot(contains('已读完')));
      expect(destinations.map((e) => e.label), isNot(contains('未读')));
      final library = tester.widget<CNSidebarSection>(
        find.byWidgetPredicate((w) => w is CNSidebarSection && w.title == '书库'),
      );
      expect(
        library.children.whereType<CNSidebarItem>().take(2).map((e) => e.label),
        ['媒体库', '全部'],
      );
      await _section(tester, '全部');
      expect(find.byType(LibraryHome), findsNothing);
      expect(
        find.byKey(const ValueKey('library-table-filters')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'statistics and settings skip a full library read',
    (tester) async {
      _viewport(tester);
      final catalog = _CountingLibraryCatalog([
        for (var id = 0; id < 400; id++)
          book('book-$id', series: 'series-${id ~/ 20}'),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tester.pumpAndSettle();

      final readsBySection = <String, int>{};
      for (final section in ['阅读统计', '设置']) {
        final before = catalog.entryReads;
        await _section(tester, section);
        expect(
          tester
              .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
              .where((item) => item.selected)
              .single
              .label,
          section,
        );
        readsBySection[section] = catalog.entryReads - before;
      }
      expect(readsBySection, {'阅读统计': 0, '设置': 0});

      final beforeLibrary = catalog.entryReads;
      await _section(tester, '全部');
      expect(catalog.entryReads, greaterThan(beforeLibrary));
      expect(find.byType(CNPosterCard), findsWidgets);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('collapsed sidebar gives the home view its full width', (
    tester,
  ) async {
    _viewport(tester);
    final catalog = MemoryLibraryCatalog([book('a')]);
    catalog.saveShelf(Shelf(id: const ShelfId('favorite'), title: 'Favorite'));
    final preferences = AppPreferencesStore();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(catalog: catalog, appPreferences: preferences),
    );
    await tester.pumpAndSettle();
    final home = find.byKey(const ValueKey('library-home-scroll'));
    final title = find.byKey(const ValueKey('library-window-title'));
    final toolbar = find.byKey(const ValueKey('library-window-toolbar'));
    await tester.drag(
      find.byKey(const ValueKey('sidebar-resize-handle')),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    final narrowSidebarWidth = tester.getSize(find.byType(CNSidebar)).width;
    expect(narrowSidebarWidth, lessThan(180));
    final titleTop = tester.getTopLeft(title).dy;
    expect(tester.getRect(toolbar).contains(tester.getCenter(title)), isTrue);
    final expandedWidth = tester.getSize(home).width;

    await tester.tap(find.byTooltip('收起侧栏'));
    await tester.pumpAndSettle();
    expect(preferences.value.sidebarCollapsed, isTrue);
    expect(tester.getSize(home).width, greaterThan(expandedWidth));
    expect(find.byType(CNSidebar), findsNothing);
    expect(find.text('Favorite'), findsNothing);
    expect(find.byTooltip('导入漫画'), findsOneWidget);
    expect(tester.getTopLeft(title).dy, titleTop);

    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pumpAndSettle();
    expect(preferences.value.sidebarCollapsed, isFalse);
    expect(tester.getSize(home).width, expandedWidth);
    expect(tester.getSize(find.byType(CNSidebar)).width, narrowSidebarWidth);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CNSidebarItem && widget.label == 'Favorite',
      ),
      findsOneWidget,
    );
    expect(find.byType(CNSidebarSection), findsWidgets);
    await _section(tester, 'Favorite');
    expect(home, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'home sidebar follows Liquid Glass while keeping navigation and sizing',
    (tester) async {
      _viewport(tester);
      final previous = CNNativeGlass.available;
      final allowed = CNNativeGlass.systemAllowsGlass;
      final previousAllowed = allowed.value;
      CNNativeGlass.available = true;
      allowed.value = true;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        SystemChannels.platform_views,
        (_) async => null,
      );
      addTearDown(() {
        CNNativeGlass.available = previous;
        allowed.value = previousAllowed;
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });
      final preferences = AppPreferencesStore()..setLiquidGlass(false);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog([book('a')]),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();

      final sidebar = find.byType(CNSidebar);
      final glass = find.descendant(
        of: sidebar,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is AppKitView &&
              widget.viewType == 'comicnotes/glass-backdrop',
        ),
      );
      final sidebarColor = CNPalette.of(tester.element(sidebar)).sidebar;
      final solid = find.descendant(
        of: sidebar,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == sidebarColor,
        ),
      );
      expect(solid, findsOneWidget);
      expect(glass, findsNothing);
      final backgroundBounds = tester.getRect(solid);

      preferences.setLiquidGlass(true);
      await tester.pumpAndSettle();
      expect(glass, findsOneWidget);
      expect(tester.getRect(glass), backgroundBounds);
      expect(solid, findsNothing);
      await _section(tester, '全部');
      expect(find.byType(LibraryHome), findsNothing);
      expect(glass, findsOneWidget);

      allowed.value = false;
      await tester.pumpAndSettle();
      expect(glass, findsNothing);
      expect(tester.getRect(solid), backgroundBounds);
      await _section(tester, '主页');
      expect(find.byType(LibraryHome), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'icon-only sidebar keeps destinations and shelf actions usable',
    (tester) async {
      _viewport(tester);
      const shelfId = ShelfId('favorite');
      final catalog = MemoryLibraryCatalog([book('a')]);
      catalog.saveShelf(Shelf(id: shelfId, title: 'Favorite'));
      final preferences = AppPreferencesStore()
        ..setShelfIcon(shelfId.value, ShelfGlyph.star);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(catalog: catalog, appPreferences: preferences),
      );
      await tester.pumpAndSettle();

      final rail = find.byType(CNSidebar);
      final resizeHandle = find.byKey(const ValueKey('sidebar-resize-handle'));
      await tester.drag(resizeHandle, const Offset(80, 0));
      await tester.pumpAndSettle();
      final expandedWidth = tester.getSize(rail).width;
      preferences.setSidebarIconsOnly(true);
      await tester.pumpAndSettle();

      final compactWidth = tester.getSize(rail).width;
      expect(compactWidth, lessThan(expandedWidth / 2));
      expect(resizeHandle, findsNothing);
      expect(
        find.descendant(of: rail, matching: find.byType(Text)),
        findsNothing,
      );
      final favorite = find.descendant(
        of: rail,
        matching: find.byTooltip('Favorite'),
      );
      expect(
        find.descendant(
          of: favorite,
          matching: find.byIcon(CupertinoIcons.star),
        ),
        findsOneWidget,
      );
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
            .where((item) => item.selected)
            .single
            .label,
        'Favorite',
      );

      await tester.tap(find.byTooltip('管理书架'));
      await tester.pumpAndSettle();
      expect(find.text('重命名书架'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('收起侧栏'));
      await tester.pumpAndSettle();
      expect(rail, findsNothing);
      await tester.tap(find.byTooltip('展开侧栏'));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, compactWidth);
      await tester.tap(find.byTooltip('主页'));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryHome), findsOneWidget);

      preferences.setSidebarIconsOnly(false);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, expandedWidth);
      expect(resizeHandle, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'manual series list adds and removes from menus; progress does not remove it',
    (tester) async {
      _viewport(tester);
      final catalog = MemoryLibraryCatalog([
        book('a'),
        book('b'),
        book('c', series: 'other'),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await _section(tester, '欲读清单');
      expect(find.text('挑选下一部想读的作品'), findsOneWidget);
      expect(catalog.wantToReadSeriesIds, isEmpty);
      await _section(tester, '全部');
      await tester.longPress(find.byType(CNPosterCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入欲读清单'));
      await tester.pumpAndSettle();
      final selected = catalog.wantToReadSeriesIds.single;
      catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('a'),
          pageIndex: 4,
          updatedAt: DateTime.utc(2026, 11, 3),
        ),
      );
      await _section(tester, '欲读清单');
      expect(catalog.wantToReadSeriesIds, {selected});
      expect(find.byType(CNPosterCard), findsOneWidget);
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      final files = tester
          .widget<SingleBookView>(find.byType(SingleBookView))
          .entries;
      expect(files.every((e) => e.series.id == selected), isTrue);
      expect(files, hasLength(selected.value == 's' ? 2 : 1));
      await tester.longPress(find.byType(CNPosterCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('移出欲读清单'));
      await tester.pumpAndSettle();
      expect(catalog.wantToReadSeriesIds, isEmpty);
      expect(catalog.entries, hasLength(3));
      expect(
        catalog.entries
            .firstWhere((e) => e.document.id.value == 'a')
            .progress
            ?.pageIndex,
        4,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('finished titles remain available through a library filter', (
    tester,
  ) async {
    _viewport(tester);
    final catalog = MemoryLibraryCatalog([
      book('a', read: true),
      book('b', series: 'done', read: true, completed: true),
      book('c', series: 'next'),
    ]);
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));
    await _section(tester, '全部');
    await tester.tap(find.byKey(const ValueKey('library-table-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reading-preset-completed')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    expect(find.byType(CNPosterCard), findsOneWidget);
    expect(find.text('Series done'), findsOneWidget);
    expect(catalog.entries, hasLength(3));
    await _section(tester, '主页');
    await _section(tester, '全部');
    expect(find.byType(CNPosterCard), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'storage reading filter remains scoped in detail and want-to-read refreshes',
    (tester) async {
      _viewport(tester);
      LibraryEntry local(String id, {required bool completed}) {
        final base = book(id, read: true, completed: completed);
        return LibraryEntry(
          series: base.series,
          publication: base.publication,
          document: base.document,
          progress: base.progress,
          replica: DocumentReplica(
            id: DocumentReplicaId('import-$id'),
            documentId: base.document.id,
            sourceId: const SourceId('local'),
            locator: SourceLocator('/synthetic/$id.cbz'),
            kind: DocumentReplicaKind.managedLocal,
          ),
        );
      }

      final catalog = MemoryLibraryCatalog([
        local('done', completed: true),
        local('reading', completed: false),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await _section(tester, '本地导入');
      await tester.tap(find.byKey(const ValueKey('library-table-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reading-preset-completed')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsOneWidget);
      await tester.tap(find.text('Series s'));
      await tester.pumpAndSettle();
      final header = tester.widget<SeriesDetailHeader>(
        find.byType(SeriesDetailHeader),
      );
      expect(header.summary.documents.map((e) => e.document.id.value), [
        'done',
      ]);
      expect(header.wantToRead, isFalse);
      await tester.tap(find.byTooltip('加入欲读清单'));
      await tester.pumpAndSettle();
      expect(catalog.wantToReadSeriesIds, {const SeriesId('s')});
      expect(
        tester
            .widget<SeriesDetailHeader>(find.byType(SeriesDetailHeader))
            .wantToRead,
        isTrue,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _section(tester, '欲读清单');
      expect(find.byType(CNPosterCard), findsOneWidget);
      await tester.longPress(find.byType(CNPosterCard));
      await tester.pumpAndSettle();
      expect(find.text('移出欲读清单'), findsOneWidget);
      expect(catalog.entries, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1100, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _section(WidgetTester tester, String label) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is CNSidebarItem && w.label == label),
  );
  await tester.pumpAndSettle();
}

class _CountingLibraryCatalog extends MemoryLibraryCatalog {
  _CountingLibraryCatalog(super.seed);

  int entryReads = 0;

  @override
  List<LibraryEntry> get entries {
    entryReads++;
    return super.entries;
  }
}
