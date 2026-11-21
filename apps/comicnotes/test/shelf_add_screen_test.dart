import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/publication_status.dart';
import 'package:comicnotes/features/library/shelf_add_screen.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'empty shelf opens whole library picker, sorts ongoing series and follows future volumes',
    (tester) async {
      _largeView(tester);
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      final alpha = _series('a', 'Alpha', PublicationStatus.ongoing);
      final beta = _series('b', 'Beta', PublicationStatus.ongoing);
      catalog.add(_book(alpha, 'a1'));
      catalog.add(_book(beta, 'b1'));
      catalog.add(
        _book(_series('c', 'Completed', PublicationStatus.completed), 'c1'),
      );
      catalog.add(
        _book(_series('u', 'Unknown', PublicationStatus.unknown), 'u1'),
      );
      final shelf = Shelf(id: const ShelfId('ongoing'), title: '追更书架');
      catalog.saveShelf(shelf);
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      await tester.tap(find.text('追更书架'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, '添加作品到此书架'));
      await tester.pumpAndSettle();
      expect(find.byType(ShelfAddScreen), findsOneWidget);
      expect(find.byType(CNCheckboxListTile), findsNWidgets(4));
      await _choose(tester, 'shelf-add-publication-filter', '连载中');
      await _choose(tester, 'shelf-add-sort', '书名降序');
      expect(_rowKeys(tester), [
        'shelf-add-row:series:b',
        'shelf-add-row:series:a',
      ]);
      await tester.tap(find.text('选择当前结果'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
      await tester.pumpAndSettle();
      expect(catalog.seriesOnShelf(shelf.id).map((s) => s.id.value).toSet(), {
        'a',
        'b',
      });
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      expect(
        tester
            .widgetList<PublicationStatusBadge>(
              find.byType(PublicationStatusBadge),
            )
            .every((badge) => badge.status == PublicationStatus.ongoing),
        isTrue,
      );
      catalog.add(_book(alpha, 'a2', number: 2));
      expect(
        catalog
            .entriesOnShelf(shelf.id)
            .map((e) => e.document.id.value)
            .toSet(),
        {'a1', 'a2', 'b1'},
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'single-book filters select only matching files and cancel preserves shelf',
    (tester) async {
      _largeView(tester);
      final ongoing = _series('s', '连载作品', PublicationStatus.ongoing);
      final catalog = MemoryLibraryCatalog([
        _book(ongoing, 'unread', number: 1),
        _book(ongoing, 'read', number: 2, read: true),
        _book(_series('u', '未知作品', PublicationStatus.unknown), 'unknown'),
      ]);
      final shelf = Shelf(id: const ShelfId('books'), title: '选读');
      catalog.saveShelf(shelf);
      await tester.pumpWidget(_host(catalog, shelf, singleBooks: true));
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await _choose(tester, 'shelf-add-publication-filter', '连载中');
      await _choose(tester, 'shelf-add-reading-filter', '未读');
      expect(_rowKeys(tester), ['shelf-add-row:book:unread']);
      await tester.tap(find.text('选择当前结果'));
      await tester.pump();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(catalog.entriesOnShelf(shelf.id), isEmpty);

      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      await _choose(tester, 'shelf-add-publication-filter', '连载中');
      await _choose(tester, 'shelf-add-reading-filter', '未读');
      await tester.tap(find.text('选择当前结果'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
      await tester.pumpAndSettle();
      expect(catalog.documentsOnShelf(shelf.id), {const DocumentId('unread')});
      expect(catalog.seriesOnShelf(shelf.id), isEmpty);
      catalog.add(_book(ongoing, 'later', number: 3));
      expect(catalog.entriesOnShelf(shelf.id), hasLength(1));
      expect(
        catalog.browseDocument(const DocumentId('read'))!.progress!.pageIndex,
        9,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('adds only selected artbooks across series', (tester) async {
    _largeView(tester);
    final alpha = _series('a', 'Alpha', PublicationStatus.ongoing);
    final beta = _series('b', 'Beta', PublicationStatus.completed);
    final catalog = MemoryLibraryCatalog([
      _book(alpha, 'a-main'),
      _book(alpha, 'a-art', type: PublicationType.artbook),
      _book(beta, 'b-main'),
      _book(beta, 'b-art', type: PublicationType.artbook),
      _book(beta, 'b-reference', type: PublicationType.fanbook),
    ]);
    final shelf = Shelf(id: const ShelfId('artbooks'), title: '画集收藏');
    catalog.saveShelf(shelf);
    await tester.pumpWidget(_host(catalog, shelf));
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    const section = 'shelf-add-section-filter';
    expect(find.byKey(const ValueKey(section)), findsNothing);
    await tester.tap(find.text('单本'));
    await tester.pumpAndSettle();
    expect(_rowKeys(tester), hasLength(5));

    await _choose(tester, section, '画集');
    expect(_rowKeys(tester), [
      'shelf-add-row:book:a-art',
      'shelf-add-row:book:b-art',
    ]);
    await _choose(tester, section, '全部类别');
    expect(_rowKeys(tester), hasLength(5));
    await _choose(tester, section, '画集');
    await tester.tap(find.text('选择当前结果'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
    await tester.pumpAndSettle();

    expect(catalog.seriesOnShelf(shelf.id), isEmpty);
    expect(catalog.documentsOnShelf(shelf.id), {
      const DocumentId('a-art'),
      const DocumentId('b-art'),
    });
    expect(
      {
        for (final entry in catalog.entriesOnShelf(shelf.id))
          entry.document.id: entry.series.id,
      },
      {const DocumentId('a-art'): alpha.id, const DocumentId('b-art'): beta.id},
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow picker scrolls filters and lazy rows while confirm stays above keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(360, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      final catalog = MemoryLibraryCatalog([
        for (var index = 0; index < 40; index++)
          _book(
            _series(
              '$index',
              '作品 ${index.toString().padLeft(2, '0')}',
              PublicationStatus.ongoing,
            ),
            'book-$index',
          ),
      ]);
      final shelf = Shelf(id: const ShelfId('small'), title: '小窗口书架');
      catalog.saveShelf(shelf);
      await tester.pumpWidget(_host(catalog, shelf));
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CNCheckboxListTile).evaluate().length, lessThan(40));
      final content = find.byKey(const ValueKey('shelf-add-content'));
      final scrollable = find
          .descendant(of: content, matching: find.byType(Scrollable))
          .first;
      final confirm = find.byKey(const ValueKey('shelf-add-confirm'));
      final initialConfirmRect = tester.getRect(confirm);
      expect(confirm.hitTestable(), findsOneWidget);
      final lastRow = find.byKey(const ValueKey('shelf-add-row:series:39'));
      await tester.scrollUntilVisible(lastRow, 200, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(lastRow.hitTestable(), findsOneWidget);
      expect(tester.getRect(confirm), initialConfirmRect);
      expect(tester.takeException(), isNull);

      final search = find.byKey(const ValueKey('shelf-add-search'));
      await tester.scrollUntilVisible(search, -200, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(search);
      await tester.enterText(search, '作品 39');
      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(confirm.hitTestable(), findsOneWidget);
      expect(tester.getRect(confirm).bottom, lessThanOrEqualTo(480 - 220));
      final keyboardConfirmRect = tester.getRect(confirm);
      await tester.scrollUntilVisible(lastRow, 100, scrollable: scrollable);
      await tester.pumpAndSettle();
      await tester.tap(lastRow);
      await tester.pump();
      expect(tester.widget<CNCheckboxListTile>(lastRow).value, isTrue);
      expect(tester.getRect(confirm), keyboardConfirmRect);
      expect(tester.takeException(), isNull);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(catalog.seriesOnShelf(shelf.id).map((s) => s.id.value), ['39']);
      expect(find.byType(ShelfAddScreen), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mixed selection survives searching and failure; existing memberships stay disabled',
    (tester) async {
      _largeView(tester);
      final alpha = _series('a', 'Alpha', PublicationStatus.ongoing);
      final beta = _series('b', 'Beta', PublicationStatus.completed);
      final catalog = _FailingCatalog([
        _book(alpha, 'a1'),
        _book(beta, 'b1'),
        _book(_series('x', 'Existing', PublicationStatus.unknown), 'x1'),
      ]);
      final shelf = Shelf(id: const ShelfId('mixed'), title: '混合书架');
      catalog.saveShelf(shelf, initialSeries: const SeriesId('x'));
      await tester.pumpWidget(_host(catalog, shelf));
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      final existing = tester.widget<CNCheckboxListTile>(
        find.byKey(const ValueKey('shelf-add-row:series:x')),
      );
      expect(existing.value, isTrue);
      expect(existing.onChanged, isNull);
      await tester.tap(find.byKey(const ValueKey('shelf-add-row:series:a')));
      await tester.tap(find.text('单本'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('shelf-add-search')),
        'Beta',
      );
      await tester.pump();
      expect(_rowKeys(tester), ['shelf-add-row:book:b1']);
      await tester.tap(find.text('选择当前结果'));
      await tester.pump();
      expect(find.textContaining('含 1 项被筛选隐藏'), findsOneWidget);
      catalog.fail = true;
      await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
      await tester.pump();
      expect(find.textContaining('已选项目仍然保留'), findsOneWidget);
      expect(catalog.entriesOnShelf(shelf.id).single.document.id.value, 'x1');
      catalog.fail = false;
      await tester.tap(find.byKey(const ValueKey('shelf-add-confirm')));
      await tester.pumpAndSettle();
      expect(catalog.seriesOnShelf(shelf.id).map((s) => s.id.value).toSet(), {
        'x',
        'a',
      });
      expect(catalog.documentsOnShelf(shelf.id), {const DocumentId('b1')});
      expect(tester.takeException(), isNull);
    },
  );
}

Widget _host(LibraryCatalog catalog, Shelf shelf, {bool singleBooks = false}) =>
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ShelfAddScreen(
                  catalog: catalog,
                  shelf: shelf,
                  entries: catalog.browseEntries,
                  singleBooks: singleBooks,
                ),
              ),
            ),
            child: const Text('添加'),
          ),
        ),
      ),
    );

Future<void> _choose(WidgetTester tester, String key, String label) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

List<String> _rowKeys(WidgetTester tester) => tester
    .widgetList<CNCheckboxListTile>(find.byType(CNCheckboxListTile))
    .map((tile) => (tile.key! as ValueKey<String>).value)
    .toList();

void _largeView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1240, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Series _series(String id, String title, PublicationStatus status) =>
    Series(id: SeriesId(id), title: title, publicationStatus: status);

LibraryEntry _book(
  Series series,
  String id, {
  int number = 1,
  bool read = false,
  PublicationType type = PublicationType.volume,
}) => LibraryEntry(
  series: series,
  publication: Publication(
    id: PublicationId(id),
    seriesId: series.id,
    title: '第 $number 卷',
    type: type,
    number: number,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 10,
    createdAt: DateTime.utc(2026, 11, number),
  ),
  progress: read
      ? DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: 9,
          completed: true,
          updatedAt: DateTime.utc(2026, 11, 9),
        )
      : null,
);

class _FailingCatalog extends MemoryLibraryCatalog {
  _FailingCatalog(super.entries);
  bool fail = false;

  @override
  void updateShelfMembership(
    ShelfId shelfId, {
    Iterable<SeriesId> series = const [],
    Iterable<DocumentId> documents = const [],
    required bool included,
  }) {
    if (fail) throw StateError('simulated write failure');
    super.updateShelfMembership(
      shelfId,
      series: series,
      documents: documents,
      included: included,
    );
  }
}
