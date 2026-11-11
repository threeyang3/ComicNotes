import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_home.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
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
        containsAll(['全部', '欲读清单', '已下载', '本地导入']),
      );
      expect(destinations.map((e) => e.label), isNot(contains('最近阅读')));
      expect(destinations.map((e) => e.label), isNot(contains('正在阅读')));
      expect(destinations.map((e) => e.label), isNot(contains('已读完')));
      expect(destinations.map((e) => e.label), isNot(contains('未读')));
      final library = tester.widget<CNSidebarSection>(
        find.byWidgetPredicate((w) => w is CNSidebarSection && w.title == '书库'),
      );
      expect(library.children.whereType<CNSidebarItem>().first.label, '全部');
      await _section(tester, '全部');
      expect(find.byType(LibraryHome), findsNothing);
      expect(find.byTooltip('筛选阅读状态'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sidebar collapses to icons and keeps shelves in one menu', (
    tester,
  ) async {
    _viewport(tester);
    final catalog = MemoryLibraryCatalog([book('a')]);
    catalog.saveShelf(Shelf(id: const ShelfId('favorite'), title: 'Favorite'));
    await tester.pumpWidget(ComicNotesApp(catalog: catalog));

    await tester.tap(find.byTooltip('收起侧栏'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(CNSidebar)).width, 64);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CNSidebarItem && widget.compact,
      ),
      findsWidgets,
    );
    expect(find.byType(CNSidebarSection), findsNothing);
    expect(find.text('Favorite'), findsNothing);
    expect(find.byTooltip('书架'), findsOneWidget);
    expect(find.byTooltip('主页'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('collapsed-shelf-menu')));
    await tester.pumpAndSettle();
    final shelfMenuItem = find.text('Favorite').last;
    expect(shelfMenuItem, findsOneWidget);
    await tester.tap(shelfMenuItem);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('展开侧栏'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byType(CNSidebar)).width,
      greaterThanOrEqualTo(180),
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CNSidebarItem && widget.label == 'Favorite',
      ),
      findsOneWidget,
    );
    expect(find.byType(CNSidebarSection), findsWidgets);
    expect(tester.takeException(), isNull);
  });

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
      await tester.tap(find.text('单本'));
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
    await tester.tap(find.byTooltip('筛选阅读状态'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已读完'));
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
      await tester.tap(find.byTooltip('筛选阅读状态'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.ancestor(
          of: find.text('已读完'),
          matching: find.byWidgetPredicate((w) => w is CNCheckedMenuItem),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('系列'));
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
