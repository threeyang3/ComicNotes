import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/library/author_filter.dart';
import 'package:comicnotes/features/library/author_filter_button.dart';
import 'package:comicnotes/features/library/library_table.dart';
import 'package:comicnotes/features/library/publication_status.dart';
import 'package:comicnotes/features/library/shelf_add_screen.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/library_navigation.dart';

void main() {
  test(
    'author matching keeps credit lines intact and composes with status',
    () {
      final a = _series('a', 'A', '  Writer   A  ');
      final b = _series('b', 'B', 'writer a');
      final combined = _series('c', 'C', 'Writer A / Artist B');
      final comma = _series('d', 'D', 'Lastname, Firstname');
      final missing = _series('e', 'E', null);
      final filter = LibraryAuthorFilter(['WRITER A']);
      expect(filter.includes(a), isTrue);
      expect(filter.includes(b), isTrue);
      expect(filter.includes(combined), isFalse);
      expect(LibraryAuthorFilter(['Lastname']).includes(comma), isFalse);
      expect(LibraryAuthorFilter(['']).includes(missing), isTrue);
      expect(LibraryAuthorFilter(['']).includes(a), isFalse);
      expect(a.author, '  Writer   A  ');

      final options = libraryAuthorOptions([a, a, b, combined, comma, missing]);
      expect(
        options.firstWhere((item) => item.key == 'writer a').seriesCount,
        2,
      );
      expect(
        options.firstWhere((item) => item.key == 'writer a').label,
        'Writer A',
      );
      expect(options.last.label, '未填写作者');
      final entries = [
        _entry(a, 'a-unread'),
        _entry(a, 'a-read', read: true),
        _entry(b, 'b-unread'),
        _entry(combined, 'combined'),
      ];
      expect(
        filterLibraryEntries(
          entries,
          '全部',
          author: filter,
          reading: LibraryReadingFilter.unread,
          publication: LibraryPublicationFilter.ongoing,
        ).map((entry) => entry.document.id.value),
        ['a-unread', 'b-unread'],
      );
    },
  );

  testWidgets(
    'author chooser supports search, multiple selections and cancel',
    (tester) async {
      _view(tester);
      final series = [
        _series('a', 'A', '作者甲'),
        _series('b', 'B', '作者乙'),
        _series('u', 'U', null),
      ];
      var selected = const LibraryAuthorFilter.all();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, refresh) => LibraryAuthorFilterButton(
                filter: selected,
                series: series,
                onChanged: (value) => refresh(() => selected = value),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('筛选作者'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('author-filter-search')),
        '甲',
      );
      await tester.pump();
      expect(find.byType(CNCheckboxListTile), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('author-option:作者甲')));
      await tester.enterText(
        find.byKey(const ValueKey('author-filter-search')),
        '乙',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('author-option:作者乙')));
      await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
      await tester.pumpAndSettle();
      expect(selected.keys, {'作者甲', '作者乙'});

      await tester.tap(find.byTooltip('筛选作者'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空选择'));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(selected.keys, {'作者甲', '作者乙'});
      await tester.tap(find.byTooltip('清除作者筛选'));
      await tester.pumpAndSettle();
      expect(selected.isAll, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('author chooser remains usable with a narrow keyboard viewport', (
    tester,
  ) async {
    _view(tester, const Size(360, 480));
    var selected = const LibraryAuthorFilter.all();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryAuthorFilterButton(
            filter: selected,
            series: [for (var i = 0; i < 40; i++) _series('$i', '$i', '作者 $i')],
            onChanged: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('筛选作者'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('author-filter-search')),
      '作者 39',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('author-option:作者 39')),
      60,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('author-filter-content')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('author-option:作者 39')));
    await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
    await tester.pumpAndSettle();
    expect(selected.keys, {'作者 39'});
    expect(tester.takeException(), isNull);
  });

  for (final singleBooks in [false, true]) {
    testWidgets('library author filter combines with status ($singleBooks)', (
      tester,
    ) async {
      _view(tester);
      final a = _series('a', '作者甲的连载作品', '作者甲');
      final b = _series('b', '作者乙的连载作品', '作者乙');
      final c = _series('c', '作者甲的完结作品', '作者甲', completed: true);
      final catalog = MemoryLibraryCatalog([
        _entry(a, 'a-unread'),
        _entry(a, 'a-read', read: true),
        _entry(b, 'b-unread'),
        _entry(c, 'c-unread'),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      if (singleBooks) {
        await tester.tap(find.byTooltip('切换到单本'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      final filter = find.byKey(const ValueKey('library-table-filters'));
      Future<void> openFilters() async {
        await tester.tap(filter);
        await tester.pumpAndSettle();
      }

      Future<void> applyFilters() async {
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
      }

      await openFilters();
      await tester.tap(find.byKey(const ValueKey('author-preset-作者甲')));
      await tester.pumpAndSettle();
      await applyFilters();
      _expectDocuments(tester, singleBooks, ['a-unread', 'a-read', 'c-unread']);
      await openFilters();
      await tester.tap(
        find.byKey(const ValueKey('publication-preset-ongoing')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reading-preset-unread')));
      await tester.pumpAndSettle();
      await applyFilters();
      _expectDocuments(tester, singleBooks, ['a-unread']);
      expect(find.byTooltip('筛选（3）'), findsOneWidget);

      await openFilters();
      await tester.tap(find.text('查找作者'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('author-filter-search')),
        findsOneWidget,
      );
      await tester.tap(find.text('清空选择'));
      await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
      await tester.pumpAndSettle();
      await applyFilters();
      _expectDocuments(tester, singleBooks, ['a-unread', 'b-unread']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'desktop gallery keeps surviving cards when author and status change',
    (tester) async {
      _view(tester, const Size(1470, 850));
      final semantics = tester.ensureSemantics();
      final catalog = MemoryLibraryCatalog([
        for (var i = 0; i < 32; i++)
          _entry(
            _series(
              'series-${i.toString().padLeft(2, '0')}',
              '作品 $i',
              i == 4 || i == 6 ? '目标作者' : '其他作者',
            ),
            'book-$i',
            createdAt: DateTime.utc(2026, 11, 1),
          ),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      final grid = find.byType(GridView);
      final filter = find.byKey(const ValueKey('library-table-filters'));
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: tester.getCenter(grid));
      addTearDown(pointer.removePointer);
      Future<void> openFilters() async {
        await tester.tap(filter, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
      }

      Future<void> applyFilters() async {
        await tester.tap(find.text('应用筛选'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      final cards = find.byType(CNPosterCard);
      final original = tester.state(
        find.byWidgetPredicate((w) => w is CNPosterCard && w.title == '作品 4'),
      );
      await openFilters();
      await tester.tap(find.byKey(const ValueKey('author-preset-目标作者')));
      await applyFilters();
      expect(
        tester.widgetList<CNPosterCard>(cards).map((card) => card.title),
        unorderedEquals(['作品 4', '作品 6']),
      );
      expect(
        tester.state(
          find.byWidgetPredicate((w) => w is CNPosterCard && w.title == '作品 4'),
        ),
        same(original),
      );

      await openFilters();
      await tester.tap(
        find.byKey(const ValueKey('publication-preset-completed')),
      );
      await applyFilters();
      expect(find.text('没有符合作者条件的漫画'), findsOneWidget);
      await openFilters();
      await tester.tap(find.text('清除筛选'));
      await tester.pumpAndSettle();
      expect(find.text('32 个系列'), findsOneWidget);

      await tester.drag(grid, const Offset(0, -1100));
      await tester.pumpAndSettle();
      await openFilters();
      await tester.tap(find.byKey(const ValueKey('author-preset-目标作者')));
      await applyFilters();
      expect(cards, findsNWidgets(2));

      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      _expectDocuments(tester, false, ['book-4', 'book-6']);
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      _expectDocuments(tester, true, ['book-4', 'book-6']);
      await tester.tap(find.byTooltip('切换到画廊视图'));
      await tester.pumpAndSettle();
      expect(cards, findsNWidgets(2));
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets(
    'filtering to a work with an unusable cover URI still shows the work',
    (tester) async {
      _view(tester, const Size(900, 640));
      final malformed = _series(
        'z-95',
        '作品 Z',
        '目标作者',
        cover: Uri.parse('file:///cover.png?invalid'),
      );
      final catalog = MemoryLibraryCatalog([
        for (var i = 0; i < 40; i++)
          _entry(_series('a-$i', '作品 $i', '其他作者'), 'book-$i'),
        _entry(malformed, 'malformed-cover'),
      ]);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('library-table-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('author-preset-目标作者')));
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.widgetWithText(CNPosterCard, '作品 Z'), findsOneWidget);
    },
  );

  testWidgets(
    'detail author opens matching works without reading comic files',
    (tester) async {
      _view(tester);
      final catalog = MemoryLibraryCatalog([
        _entry(_series('a', '作品甲', '同一作者'), 'a'),
        _entry(_series('b', '作品乙', '同一作者'), 'b'),
        _entry(_series('c', '作品丙', '其他作者'), 'c'),
      ]);
      var opens = 0;
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          openDocument: (_) async {
            opens++;
            throw StateError(
              'author browsing should use catalog metadata only',
            );
          },
        ),
      );
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('作品甲').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('series-author-link')));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(find.text('作品甲'), findsOneWidget);
      expect(find.text('作品乙'), findsOneWidget);
      expect(find.text('作品丙'), findsNothing);
      expect(opens, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'shelf picker selects author and status without broadening selection',
    (tester) async {
      _view(tester);
      final a = _series('a', '作者甲的连载作品', '作者甲');
      final b = _series('b', '作者乙的连载作品', '作者乙');
      final catalog = MemoryLibraryCatalog([
        _entry(a, 'a-unread'),
        _entry(a, 'a-read', read: true),
        _entry(b, 'b-unread'),
      ]);
      final shelf = Shelf(id: const ShelfId('selected'), title: '选读');
      catalog.saveShelf(shelf);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ShelfAddScreen(
                      catalog: catalog,
                      shelf: shelf,
                      entries: catalog.browseEntries,
                      singleBooks: true,
                      readingFilter: LibraryReadingFilter.unread,
                      publicationFilter: LibraryPublicationFilter.ongoing,
                    ),
                  ),
                ),
                child: const Text('添加'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await _chooseAuthor(tester, '作者甲');
      expect(
        find.byKey(const ValueKey('shelf-add-row:book:a-unread')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('shelf-add-row:book:a-read')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('shelf-add-row:book:b-unread')),
        findsNothing,
      );
      await tester.tap(find.text('选择当前结果'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
      await tester.pumpAndSettle();
      expect(catalog.documentsOnShelf(shelf.id), {
        const DocumentId('a-unread'),
      });
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'iPad author link filters with status and never opens the row',
    (tester) async {
      _view(tester, const Size(390, 720));
      final directory = Directory.systemTemp.createTempSync(
        'manjian-author-ipad-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final deps = (await tester.runAsync(
        () => openAppDependencies(isolatedTestDirectory: directory),
      ))!;
      deps.preparations.setWindowHidden(true);
      deps.nutstoreSync.setPollingPaused(true);
      addTearDown(() async {
        deps.sources.dispose();
        deps.downloadQueue.dispose();
        deps.preparations.dispose();
        deps.readingProgressSync.dispose();
        deps.nutstoreSync.dispose();
        deps.baiduImportUpload.dispose();
        deps.accounts.dispose();
        deps.agentSettings.dispose();
        deps.readingStatistics.dispose();
        deps.personalReviews.dispose();
        deps.appPreferences.dispose();
        deps.readerPreferences.dispose();
        deps.contentSearch?.dispose();
        await deps.personalData?.store.dispose();
        deps.database.dispose();
      });
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      });
      final a = _series('a', '甲的连载', '同一作者');
      final b = _series('b', '甲的完结', '同一作者', completed: true);
      final c = _series('c', '乙的连载', '其他作者');
      for (final entry in [
        _entry(a, 'a-unread'),
        _entry(a, 'a-read', read: true),
        _entry(b, 'b-unread'),
        _entry(c, 'c-unread'),
      ]) {
        deps.catalog.add(entry);
      }
      var opens = 0;
      deps.preparations.addListener(() {
        if (deps.preparations.isReading) opens++;
      });
      await tester.pumpWidget(IPadComicNotesApp(dependencies: deps));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('打开导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CNSidebarItem, '漫画'));
      await tester.pumpAndSettle();
      final poster = find.byKey(ValueKey('media-poster-${a.id.value}'));
      await tester.scrollUntilVisible(
        poster.hitTestable(),
        140,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('media-library-scroll')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(poster.hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('series-author-link')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到列表视图'));
      await tester.pumpAndSettle();
      _expectDocuments(tester, true, ['a-unread', 'a-read', 'b-unread']);

      final filter = find.byKey(const ValueKey('library-table-filters'));
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('publication-preset-ongoing')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reading-preset-unread')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();
      _expectDocuments(tester, true, ['a-unread']);

      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.text('查找作者'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空选择'));
      await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();
      _expectDocuments(tester, true, ['a-unread', 'c-unread']);
      expect(opens, 0);
      expect(
        deps.catalog.browseDocument(const DocumentId('a-unread'))!.progress,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS}),
  );
}

Series _series(
  String id,
  String title,
  String? author, {
  bool completed = false,
  Uri? cover,
}) => Series(
  id: SeriesId(id),
  title: title,
  author: author,
  coverUri: cover,
  publicationStatus: completed
      ? PublicationStatus.completed
      : PublicationStatus.ongoing,
);

LibraryEntry _entry(
  Series series,
  String id, {
  bool read = false,
  DateTime? createdAt,
}) => LibraryEntry(
  series: series,
  publication: Publication(
    id: PublicationId(id),
    seriesId: series.id,
    title: id,
  ),
  document: Document(
    id: DocumentId(id),
    createdAt: createdAt,
    format: DocumentFormat.cbz,
    pageCount: 20,
  ),
  progress: read
      ? DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: 19,
          completed: true,
          updatedAt: DateTime.utc(2026, 11, 9),
        )
      : null,
);

void _view(WidgetTester tester, [Size size = const Size(1280, 900)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _chooseAuthor(WidgetTester tester, String author) async {
  await tester.tap(find.byTooltip('筛选作者'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.byKey(ValueKey('author-option:${libraryAuthorKey(author)}')),
  );
  await tester.tap(find.byKey(const ValueKey('author-filter-apply')));
  await tester.pumpAndSettle();
}

void _expectDocuments(
  WidgetTester tester,
  bool singleBooks,
  List<String> expected,
) {
  final entries = singleBooks
      ? tester
            .widget<LibraryTable<LibraryEntry>>(
              find.byType(LibraryTable<LibraryEntry>),
            )
            .items
      : tester
            .widget<LibraryTable<SeriesSummary>>(
              find.byType(LibraryTable<SeriesSummary>),
            )
            .items
            .expand((summary) => summary.documents);
  expect(
    entries.map((entry) => entry.document.id.value),
    unorderedEquals(expected),
  );
}
