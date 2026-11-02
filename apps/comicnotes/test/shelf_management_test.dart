import 'package:comicnotes/features/library/shelf_management.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'shelf_contents_test.dart' show book;

void main() {
  for (final persistent in [false, true]) {
    test(
      'batch exclusions preserve future volumes and survive reopen ($persistent)',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        LibraryCatalog catalog = persistent
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        catalog.add(book('a', read: true));
        catalog.add(book('b'));
        catalog.saveShelf(Shelf(id: const ShelfId('f'), title: 'Favorite'));
        catalog.saveShelf(Shelf(id: const ShelfId('other'), title: 'Other'));
        catalog.setSeriesOnShelf(const ShelfId('f'), const SeriesId('s'), true);
        catalog.addBooksToShelf(const ShelfId('f'), [const DocumentId('a')]);
        catalog.removeBooksFromShelf(const ShelfId('f'), [
          const DocumentId('a'),
        ]);
        if (persistent) catalog = SqliteLibraryCatalog(db);
        expect(
          catalog.entriesOnShelf(const ShelfId('f')).single.document.id.value,
          'b',
        );
        catalog.add(book('new'));
        expect(catalog.entriesOnShelf(const ShelfId('f')), hasLength(2));
        catalog.addBooksToShelf(const ShelfId('other'), [
          const DocumentId('a'),
          const DocumentId('b'),
          const DocumentId('a'),
        ]);
        expect(catalog.entriesOnShelf(const ShelfId('other')), hasLength(2));
        catalog.addBooksToShelf(const ShelfId('f'), [const DocumentId('a')]);
        expect(catalog.entriesOnShelf(const ShelfId('f')), hasLength(3));
        expect(
          catalog.entries
              .firstWhere((e) => e.document.id.value == 'a')
              .progress
              ?.pageIndex,
          3,
        );
        expect(catalog.entries, hasLength(3));
        catalog.deleteShelf(const ShelfId('f'));
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
      },
    );

    test(
      'rename and reorder preserve membership and stable identity ($persistent)',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        LibraryCatalog catalog = persistent
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        catalog.add(book('a'));
        for (var i = 0; i < 3; i++) {
          catalog.saveShelf(
            Shelf(id: ShelfId('$i'), title: 'Shelf $i', sortOrder: i),
          );
        }
        catalog.addBooksToShelf(const ShelfId('1'), [const DocumentId('a')]);
        final before = catalog.shelves[1];
        catalog.renameShelf(before, '  Renamed  ');
        catalog.moveShelf(before.id, -1);
        if (persistent) catalog = SqliteLibraryCatalog(db);
        expect(catalog.shelves.map((s) => s.id.value), ['1', '0', '2']);
        expect(catalog.shelves.first.title, 'Renamed');
        expect(catalog.shelves.first.createdAt, before.createdAt);
        expect(catalog.entriesOnShelf(before.id), hasLength(1));
        catalog.moveShelf(before.id, -1);
        catalog.moveShelf(before.id, 1);
        expect(catalog.shelves.map((s) => s.id.value), ['0', '1', '2']);
        expect(() => catalog.renameShelf(before, '  '), throwsArgumentError);
      },
    );
  }

  test('v10 upgrade keeps books, memberships and progress', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    var catalog = SqliteLibraryCatalog(db);
    catalog.add(book('a', read: true));
    catalog.saveShelf(
      Shelf(id: const ShelfId('f'), title: 'Favorite', sortOrder: 2),
    );
    catalog.setSeriesOnShelf(const ShelfId('f'), const SeriesId('s'), true);
    db.execute('DROP TABLE shelf_exclusions');
    db.execute('PRAGMA user_version=10');
    catalog = SqliteLibraryCatalog(db);
    expect(db.userVersion, 11);
    expect(
      catalog.entriesOnShelf(const ShelfId('f')).single.progress?.pageIndex,
      3,
    );
    expect(catalog.shelves.single.sortOrder, 2);
  });

  for (final singleBooks in [true, false]) {
    testWidgets(
      'batch select, add, remove and cancel preserve library (single=$singleBooks)',
      (tester) async {
        final catalog = MemoryLibraryCatalog([book('a'), book('b')]);
        final shelf = Shelf(id: const ShelfId('f'), title: 'Favorite');
        catalog.saveShelf(shelf);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  child: const Text('manage'),
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ShelfBatchScreen(
                        catalog: catalog,
                        entries: catalog.entries,
                        singleBooks: singleBooks,
                        currentShelf: shelf,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        Future<void> open() async {
          await tester.tap(find.text('manage'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('全选'));
          await tester.pumpAndSettle();
        }

        await open();
        await tester.tap(find.byType(DropdownButtonFormField<ShelfId>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorite').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入书架'));
        await tester.pumpAndSettle();
        expect(catalog.entriesOnShelf(shelf.id), hasLength(2));
        expect(catalog.seriesOnShelf(shelf.id), hasLength(singleBooks ? 0 : 1));
        await open();
        await tester.tap(find.text('移出当前书架'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(catalog.entriesOnShelf(shelf.id), hasLength(2));
        await tester.tap(find.text('移出当前书架'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移出'));
        await tester.pumpAndSettle();
        expect(catalog.entriesOnShelf(shelf.id), isEmpty);
        expect(catalog.entries, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
