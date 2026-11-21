import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes/features/library/single_book_view.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema_fixture.dart';

import 'fixtures/library_navigation.dart';

LibraryEntry book(
  String id, {
  String series = 's',
  bool read = false,
  bool completed = false,
  int? pageIndex,
}) => LibraryEntry(
  series: Series(id: SeriesId(series), title: 'Series $series'),
  publication: Publication(
    id: PublicationId(id),
    seriesId: SeriesId(series),
    title: 'Volume $id',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 10,
  ),
  progress: read
      ? DocumentProgress(
          documentId: DocumentId(id),
          pageIndex: pageIndex ?? (completed ? 9 : 3),
          completed: completed,
          updatedAt: DateTime.utc(2026, 11, 1),
        )
      : null,
);

void main() {
  for (final persistent in [false, true]) {
    test(
      'series and explicit files form a union; removal preserves library (sqlite=$persistent)',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        LibraryCatalog catalog = persistent
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        catalog.add(book('one', read: true));
        catalog.add(book('two'));
        catalog.saveShelf(Shelf(id: const ShelfId('fav'), title: 'Favorites'));
        const shelf = ShelfId('fav');
        catalog.setDocumentOnShelf(shelf, const DocumentId('two'), true);
        expect(catalog.entriesOnShelf(shelf).map((e) => e.document.id.value), [
          'two',
        ]);
        catalog.add(book('three'));
        expect(catalog.entriesOnShelf(shelf), hasLength(1));
        catalog.setSeriesOnShelf(shelf, const SeriesId('s'), true);
        catalog.add(book('four'));
        expect(catalog.entriesOnShelf(shelf), hasLength(4));
        if (persistent) catalog = SqliteLibraryCatalog(db);
        expect(catalog.documentsOnShelf(shelf), {const DocumentId('two')});
        catalog.setSeriesOnShelf(shelf, const SeriesId('s'), false);
        expect(catalog.entriesOnShelf(shelf).single.document.id.value, 'two');
        catalog.deleteShelf(shelf);
        expect(catalog.entries, hasLength(4));
        expect(
          catalog.entries
              .firstWhere((e) => e.document.id.value == 'one')
              .progress
              ?.pageIndex,
          3,
        );
        expect(catalog.documentsOnShelf(shelf), isEmpty);
      },
    );
  }

  test('v9 migration preserves series membership and edition', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    var catalog = SqliteLibraryCatalog(db);
    catalog.add(book('a', read: true));
    catalog.saveShelf(Shelf(id: const ShelfId('f'), title: 'Favorite'));
    catalog.setSeriesOnShelf(const ShelfId('f'), const SeriesId('s'), true);
    catalog.saveDocumentEdition(const DocumentId('a'), '台版');
    db.execute('DROP TABLE want_to_read_series');
    db.execute('DROP TABLE shelf_exclusions');
    db.execute('DROP TABLE shelf_documents');
    db.execute('DROP TABLE download_queue_items');
    db.execute('DROP TABLE comic_scan_reports');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version=9');
    catalog = SqliteLibraryCatalog(db);
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(catalog.entriesOnShelf(const ShelfId('f')).single.edition, '台版');
    expect(catalog.entries.single.progress?.pageIndex, 3);
  });

  test('smart shelves filter files before grouping and use Bangumi tags', () {
    final entries = [
      book('a', read: true),
      book('b', read: true, completed: true),
      book('c', series: 'other'),
    ];
    expect(filterLibraryEntries(entries, '最近阅读'), hasLength(2));
    expect(filterLibraryEntries(entries, '正在阅读').single.document.id.value, 'a');
    expect(filterLibraryEntries(entries, '已读完').single.document.id.value, 'b');
    expect(filterLibraryEntries(entries, '未读').single.document.id.value, 'c');
    final rereading = book('reread', read: true, completed: true, pageIndex: 4);
    expect(LibraryReadingFilter.reading.includes(rereading), isTrue);
    expect(LibraryReadingFilter.completed.includes(rereading), isTrue);
    final finalSpread = book(
      'spread',
      read: true,
      completed: true,
      pageIndex: 8,
    );
    expect(LibraryReadingFilter.reading.includes(finalSpread), isFalse);
    final romance = filterLibraryEntries(
      entries,
      'tag:恋爱',
      tagsBySeries: {
        's': {'恋爱', '校园'},
      },
    );
    expect(romance, hasLength(2));
    expect(summarizeSeries(romance), hasLength(1));
    expect(
      filterLibraryEntries(
        entries,
        'tag:科幻',
        tagsBySeries: {
          's': {'恋爱'},
        },
      ),
      isEmpty,
    );
    expect(filterLibraryEntries(entries, '全部'), hasLength(3));
  });

  testWidgets(
    'single collection does not show siblings and switching unit preserves membership',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final catalog = MemoryLibraryCatalog([book('a'), book('b')]);
      catalog.saveShelf(Shelf(id: const ShelfId('fav'), title: 'Favorite'));
      catalog.setDocumentOnShelf(
        const ShelfId('fav'),
        const DocumentId('b'),
        true,
      );
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibraryManagement(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('切换到单本'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsNWidgets(2));
      await tester.tap(find.text('Favorite'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsOneWidget);
      expect(find.text('Series s · Volume b'), findsOneWidget);
      await tester.tap(find.byTooltip('切换到系列'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsOneWidget);
      expect(catalog.entriesOnShelf(const ShelfId('fav')), hasLength(1));
      expect(catalog.entries, hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  for (final native in [false, true]) {
    testWidgets(
      'single book editor cancels, rolls back and retries across shelves (native=$native)',
      (tester) async {
        const channel = MethodChannel('comicnotes/forms');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        Object? result;
        if (native) {
          debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
          messenger.setMockMethodCallHandler(channel, (_) async => result);
          addTearDown(() {
            debugDefaultTargetPlatformOverride = null;
            messenger.setMockMethodCallHandler(channel, null);
          });
        }
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final catalog = SqliteLibraryCatalog(db);
        catalog.add(book('a'));
        catalog.add(book('b'));
        for (final (order, id) in ['fav', 'second', 'inherited'].indexed) {
          catalog.saveShelf(
            Shelf(id: ShelfId(id), title: id, sortOrder: order),
          );
        }
        catalog.setSeriesOnShelf(
          const ShelfId('fav'),
          const SeriesId('s'),
          true,
        );
        catalog.setSeriesOnShelf(
          const ShelfId('inherited'),
          const SeriesId('s'),
          true,
        );
        for (final id in ['fav', 'second']) {
          catalog.setShelfExclusion(ShelfId(id), const DocumentId('a'), true);
        }
        Map<String, Object> state() => {
          for (final table in [
            'shelf_series',
            'shelf_documents',
            'want_to_read_series',
            'shelf_exclusions',
          ])
            table: [
              for (final row in db.select(
                'SELECT * FROM $table ORDER BY rowid',
              ))
                Map<String, Object?>.from(row),
            ],
        };
        final before = state();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => editBookShelves(
                    context,
                    catalog,
                    catalog.entries.firstWhere(
                      (e) => e.document.id.value == 'a',
                    ),
                  ),
                  child: const Text('edit'),
                ),
              ),
            ),
          ),
        );
        Future<void> submit({bool cancel = false}) async {
          result = cancel
              ? null
              : {'fav': 'yes', 'second': 'yes', 'inherited': 'series'};
          await tester.tap(find.text('edit'));
          await tester.pumpAndSettle();
          if (!native) {
            expect(
              tester
                  .widget<CNCheckboxListTile>(
                    find.widgetWithText(CNCheckboxListTile, 'inherited'),
                  )
                  .onChanged,
              isNull,
            );
            await tester.tap(find.text('fav'));
            await tester.tap(find.text('second'));
            await tester.tap(find.text(cancel ? '取消' : '保存'));
            await tester.pumpAndSettle();
          }
        }

        await submit(cancel: true);
        expect(state(), before);
        db.execute(
          '''CREATE TRIGGER fail_editor BEFORE DELETE ON shelf_exclusions
        WHEN OLD.shelf_id='second' AND OLD.document_id='a'
        BEGIN SELECT RAISE(ABORT, 'editor write failed'); END''',
        );
        await submit();
        expect(state(), before);
        expect(find.text('书架操作失败，请重试。'), findsOneWidget);
        expect(tester.takeException(), isNull);
        db.execute('DROP TRIGGER fail_editor');
        await submit();
        expect(catalog.documentsOnShelf(const ShelfId('fav')), {
          const DocumentId('a'),
        });
        expect(catalog.documentsOnShelf(const ShelfId('second')), {
          const DocumentId('a'),
        });
        expect(catalog.excludedFromShelf(const ShelfId('fav')), isEmpty);
        expect(catalog.excludedFromShelf(const ShelfId('second')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('inherited')), isEmpty);
        expect(
          catalog.seriesOnShelf(const ShelfId('inherited')).single.id,
          const SeriesId('s'),
        );
        expect(catalog.entriesOnShelf(const ShelfId('fav')), hasLength(2));
        expect(
          catalog
              .entriesOnShelf(const ShelfId('second'))
              .single
              .document
              .id
              .value,
          'a',
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
