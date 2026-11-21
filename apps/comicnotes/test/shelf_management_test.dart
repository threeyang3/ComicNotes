import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/shelf_management.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema_fixture.dart';
import 'shelf_contents_test.dart' show book;

import 'fixtures/library_navigation.dart';

void main() {
  for (final persistent in [false, true]) {
    test(
      'shelf editors preserve file and series semantics ($persistent)',
      () async {
        final directory = await Directory.systemTemp.createTemp('shelf-edit-');
        addTearDown(() => directory.delete(recursive: true));
        final path = '${directory.path}/catalog.sqlite';
        var db = sqlite3.open(path);
        addTearDown(() => db.dispose());
        LibraryCatalog catalog = persistent
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        void reopen() {
          if (!persistent) return;
          db.dispose();
          db = sqlite3.open(path);
          catalog = SqliteLibraryCatalog(db);
        }

        _seedShelfEditors(catalog);
        catalog.saveDocumentEdition(const DocumentId('a'), '台版');
        catalog.setDocumentShelves(const DocumentId('a'), {
          const ShelfId('f'),
          const ShelfId('other'),
        });
        reopen();
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
        expect(catalog.excludedFromShelf(const ShelfId('other')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('other')), {
          const DocumentId('a'),
          const DocumentId('b'),
        });
        expect(catalog.documentsOnShelf(const ShelfId('files')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('stable')), {
          const DocumentId('a'),
        });
        expect(catalog.excludedFromShelf(const ShelfId('stable')), {
          const DocumentId('b'),
        });

        catalog.removeBooksFromShelf(const ShelfId('f'), [
          const DocumentId('a'),
        ]);
        expect(
          catalog.entriesOnShelf(const ShelfId('f')).single.document.id.value,
          'b',
        );
        expect(catalog.entriesOnShelf(const ShelfId('other')), hasLength(2));
        catalog.setDocumentShelves(const DocumentId('a'), {
          const ShelfId('f'),
          const ShelfId('other'),
        });
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
        expect(catalog.entriesOnShelf(const ShelfId('f')), hasLength(2));

        catalog.addBooksToShelf(const ShelfId('files'), [
          const DocumentId('a'),
        ]);
        catalog.setSeriesShelves(const SeriesId('s'), {
          const ShelfId('other'),
          const ShelfId('stable'),
        });
        reopen();
        expect(catalog.seriesOnShelf(const ShelfId('f')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('f')), isEmpty);
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('other')), {
          const DocumentId('a'),
          const DocumentId('b'),
        });
        expect(catalog.excludedFromShelf(const ShelfId('stable')), {
          const DocumentId('b'),
        });
        expect(
          catalog
              .entriesOnShelf(const ShelfId('files'))
              .single
              .document
              .id
              .value,
          'a',
        );
        catalog.add(book('new'));
        reopen();
        expect(catalog.entriesOnShelf(const ShelfId('other')), hasLength(3));
        expect(catalog.entriesOnShelf(const ShelfId('stable')), hasLength(2));
        expect(catalog.entriesOnShelf(const ShelfId('f')), isEmpty);
        final original = catalog.entries.firstWhere(
          (e) => e.document.id.value == 'a',
        );
        expect(original.progress?.pageIndex, 3);
        expect(original.edition, '台版');
      },
    );

    for (final singleBook in [true, false]) {
      test(
        'shelf editor rolls back across shelves and can retry (single=$singleBook, sqlite=$persistent)',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'shelf-edit-fail-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final path = '${directory.path}/catalog.sqlite';
          var db = sqlite3.open(path);
          addTearDown(() => db.dispose());
          final memory = _FailingShelfCatalog();
          LibraryCatalog catalog = persistent
              ? SqliteLibraryCatalog(db)
              : memory;
          _seedShelfEditors(catalog);
          final before = _shelfState(catalog);
          void apply() {
            if (singleBook) {
              catalog.setDocumentShelves(const DocumentId('a'), {
                const ShelfId('f'),
                const ShelfId('other'),
              });
            } else {
              catalog.setSeriesShelves(const SeriesId('s'), {
                const ShelfId('other'),
                const ShelfId('stable'),
              });
            }
          }

          if (persistent) {
            db.execute(
              '''CREATE TRIGGER fail_editor BEFORE DELETE ON shelf_exclusions
            WHEN OLD.shelf_id='other' AND OLD.document_id='a'
            BEGIN SELECT RAISE(ABORT, 'editor write failed'); END''',
            );
          } else {
            memory.failOnDocument = const DocumentId('a');
            memory.failOnShelf = const ShelfId('other');
          }
          expect(
            apply,
            persistent ? throwsA(isA<SqliteException>()) : throwsStateError,
          );
          expect(_shelfState(catalog), before);
          if (persistent) {
            db.dispose();
            db = sqlite3.open(path);
            catalog = SqliteLibraryCatalog(db);
            expect(_shelfState(catalog), before);
            db.execute('DROP TRIGGER fail_editor');
          } else {
            memory.failOnDocument = null;
          }
          apply();
          expect(catalog.excludedFromShelf(const ShelfId('other')), isEmpty);
          expect(
            catalog.documentsOnShelf(const ShelfId('f')),
            singleBook ? {const DocumentId('a')} : isEmpty,
          );
          expect(
            catalog.seriesOnShelf(const ShelfId('f')).map((s) => s.id),
            singleBook ? [const SeriesId('s')] : isEmpty,
          );
          final after = _shelfState(catalog);
          expect(after, isNot(equals(before)));
          if (persistent) {
            db.dispose();
            db = sqlite3.open(path);
            catalog = SqliteLibraryCatalog(db);
            expect(_shelfState(catalog), after);
            expect(
              db.select('PRAGMA integrity_check').single.values.single,
              'ok',
            );
          }
        },
      );
    }
  }

  for (final singleBooks in [true, false]) {
    for (final included in [true, false]) {
      final operation =
          '${included ? 'add' : 'remove'} ${singleBooks ? 'books' : 'series'}';
      test('memory batch $operation rolls back every relation on failure', () {
        final catalog = _FailingShelfCatalog();
        _seedBatch(catalog, singleBooks: singleBooks, included: included);
        final before = _shelfState(catalog);
        catalog.failOnDocument = catalog.entries.last.document.id;
        expect(
          () => _applyBatch(
            catalog,
            singleBooks: singleBooks,
            included: included,
          ),
          throwsStateError,
        );
        expect(_shelfState(catalog), before);
        catalog.failOnDocument = null;
        _applyBatch(catalog, singleBooks: singleBooks, included: included);
        _expectBatchResult(
          catalog,
          singleBooks: singleBooks,
          included: included,
        );
      });

      test(
        'SQLite batch $operation rolls back and survives closing the database',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'shelf-batch-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final path = '${directory.path}/catalog.sqlite';
          var db = sqlite3.open(path);
          var catalog = SqliteLibraryCatalog(db);
          addTearDown(() => catalog.close());
          _seedBatch(catalog, singleBooks: singleBooks, included: included);
          final before = _shelfState(catalog);
          final failedId = catalog.entries.last.document.id.value;
          final event = !included && singleBooks ? 'INSERT' : 'DELETE';
          final table = !included && !singleBooks
              ? 'shelf_documents'
              : 'shelf_exclusions';
          final row = event == 'INSERT' ? 'NEW' : 'OLD';
          db.execute('''CREATE TRIGGER fail_batch BEFORE $event ON $table
          WHEN $row.shelf_id='f' AND $row.document_id='$failedId'
          BEGIN SELECT RAISE(ABORT, 'batch write failed'); END''');
          expect(
            () => _applyBatch(
              catalog,
              singleBooks: singleBooks,
              included: included,
            ),
            throwsA(isA<SqliteException>()),
          );
          expect(_shelfState(catalog), before);
          catalog.close();
          db = sqlite3.open(path);
          catalog = SqliteLibraryCatalog(db);
          expect(_shelfState(catalog), before);
          db.execute('DROP TRIGGER fail_batch');
          _applyBatch(catalog, singleBooks: singleBooks, included: included);
          _expectBatchResult(
            catalog,
            singleBooks: singleBooks,
            included: included,
          );
          catalog.close();
          catalog = SqliteLibraryCatalog(sqlite3.open(path));
          _expectBatchResult(
            catalog,
            singleBooks: singleBooks,
            included: included,
          );
        },
      );
    }
  }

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
        catalog.updateShelfMembership(
          const ShelfId('f'),
          series: [const SeriesId('s')],
          included: true,
        );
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
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('f')), {
          const DocumentId('a'),
        });
        expect(
          catalog.seriesOnShelf(const ShelfId('f')).single.id,
          const SeriesId('s'),
        );
        catalog.removeBooksFromShelf(const ShelfId('f'), [
          const DocumentId('b'),
        ]);
        catalog.updateShelfMembership(
          const ShelfId('f'),
          series: [const SeriesId('s')],
          included: false,
        );
        expect(catalog.entriesOnShelf(const ShelfId('f')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('f')), isEmpty);
        expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
        expect(
          catalog.entries
              .firstWhere((e) => e.document.id.value == 'a')
              .progress
              ?.pageIndex,
          3,
        );
        expect(catalog.entries, hasLength(3));
        catalog.addBooksToShelf(const ShelfId('f'), [const DocumentId('a')]);
        catalog.setShelfExclusion(
          const ShelfId('f'),
          const DocumentId('b'),
          true,
        );
        catalog.deleteShelf(const ShelfId('f'));
        expect(catalog.entries, hasLength(3));
        expect(
          catalog.entries
              .firstWhere((e) => e.document.id.value == 'a')
              .progress
              ?.pageIndex,
          3,
        );
        expect(catalog.entriesOnShelf(const ShelfId('other')), hasLength(2));
        expect(catalog.seriesOnShelf(const ShelfId('f')), isEmpty);
        expect(catalog.documentsOnShelf(const ShelfId('f')), isEmpty);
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
    db.execute('DROP TABLE want_to_read_series');
    db.execute('DROP TABLE shelf_exclusions');
    db.execute('DROP TABLE download_queue_items');
    db.execute('DROP TABLE comic_scan_reports');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version=10');
    catalog = SqliteLibraryCatalog(db);
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(
      catalog.entriesOnShelf(const ShelfId('f')).single.progress?.pageIndex,
      3,
    );
    expect(catalog.shelves.single.sortOrder, 2);
  });

  test(
    'deleting a shelf preserves documents, editions, pages, notes and progress on disk',
    () async {
      final directory = await Directory.systemTemp.createTemp('shelf-delete-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/catalog.sqlite';
      var db = sqlite3.open(path);
      var catalog = SqliteLibraryCatalog(db);
      addTearDown(() => catalog.close());
      _seedBatch(catalog, singleBooks: false, included: false);
      catalog.saveDocumentEdition(const DocumentId('a'), '台版');
      catalog.saveDocumentPages(const DocumentId('a'), const [
        DocumentPage(
          id: PageId('a-page'),
          pageIndex: 0,
          sourceName: '001.jpg',
          locator: SourcePageLocator(
            entryName: '001.jpg',
            entryOccurrence: 0,
            archiveOrder: 0,
            uncompressedSize: 1,
            crc32: 0,
          ),
        ),
      ]);
      SqliteAnnotationStore(db).save(
        Annotation(
          id: 'note',
          documentId: 'a',
          pageId: 'a-page',
          pageIndex: 0,
          kind: AnnotationKind.pageNote,
          body: 'Keep this note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      Map<String, Object> content() => {
        for (final table in [
          'series',
          'publications',
          'documents',
          'document_pages',
          'publication_documents',
          'document_replicas',
          'document_editions',
          'reading_progress',
          'annotations',
          'annotation_tags',
        ])
          table: [
            for (final row in db.select('SELECT * FROM $table ORDER BY rowid'))
              Map<String, Object?>.from(row),
          ],
      };
      final before = content();
      catalog.renameShelf(
        catalog.shelves.firstWhere((s) => s.id == const ShelfId('f')),
        'Renamed',
      );
      catalog.moveShelf(const ShelfId('f'), 1);
      catalog.close();
      db = sqlite3.open(path);
      catalog = SqliteLibraryCatalog(db);
      expect(catalog.shelves.map((s) => s.id.value), ['other', 'f']);
      expect(catalog.shelves.last.title, 'Renamed');
      expect(catalog.documentsOnShelf(const ShelfId('f')), hasLength(2));
      expect(catalog.excludedFromShelf(const ShelfId('f')), {
        const DocumentId('b'),
      });
      catalog.deleteShelf(const ShelfId('f'));
      catalog.close();
      db = sqlite3.open(path);
      catalog = SqliteLibraryCatalog(db);
      expect(content(), before);
      expect(catalog.shelves.single.id, const ShelfId('other'));
      expect(catalog.seriesOnShelf(const ShelfId('f')), isEmpty);
      expect(catalog.documentsOnShelf(const ShelfId('f')), isEmpty);
      expect(catalog.excludedFromShelf(const ShelfId('f')), isEmpty);
      expect(catalog.entriesOnShelf(const ShelfId('other')), hasLength(1));
    },
  );

  for (final singleBooks in [true, false]) {
    testWidgets(
      'batch select, add, remove and cancel preserve library (single=$singleBooks)',
      (tester) async {
        final catalog = MemoryLibraryCatalog([
          book('a'),
          book('b', series: 't'),
        ]);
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
        expect(
          find.text(
            singleBooks
                ? '按文件选择，不会带入同系列的其他卷或版本。'
                : '按系列选择，加入或移出均作用于整个系列，不受当前筛选条件限制。加入后也会收录后续新卷。',
          ),
          findsOneWidget,
        );
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(catalog.entriesOnShelf(shelf.id), isEmpty);
        await open();
        await tester.tap(find.byType(CNDropdownButtonFormField<ShelfId>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorite').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('加入书架'));
        await tester.pumpAndSettle();
        expect(catalog.entriesOnShelf(shelf.id), hasLength(2));
        expect(catalog.seriesOnShelf(shelf.id), hasLength(singleBooks ? 0 : 2));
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

    testWidgets(
      'unread batch scope and library refresh (single=$singleBooks)',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final unread = book('b');
        final alternate = book('alternate', read: true);
        final catalog = MemoryLibraryCatalog([
          book('a', read: true),
          unread,
          LibraryEntry(
            series: unread.series,
            publication: unread.publication,
            document: alternate.document,
            progress: alternate.progress,
            edition: '台版',
          ),
          book('other', series: 't', read: true),
        ]);
        const shelfId = ShelfId('f');
        catalog.saveShelf(Shelf(id: shelfId, title: 'Favorite'));
        await tester.pumpWidget(ComicNotesApp(catalog: catalog));
        await tapLibraryManagement(tester);
        await tester.pumpAndSettle();
        if (singleBooks) {
          await tester.tap(find.byTooltip('切换到单本'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const ValueKey('library-table-filters')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('reading-preset-unread')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        expect(find.byType(CNPosterCard), findsOneWidget);
        await tester.tap(find.byTooltip('开启多选'));
        await tester.pumpAndSettle();
        expect(find.byType(CNPosterCard), findsOneWidget);
        expect(find.byType(ShelfBatchScreen), findsNothing);
        await tester.tap(find.byType(CNPosterCard));
        await tester.pumpAndSettle();
        expect(find.text(singleBooks ? '已选 1 本' : '已选 1 个系列'), findsOneWidget);
        await tester.tap(find.text('管理所选…'));
        await tester.pumpAndSettle();
        expect(find.byType(ShelfBatchScreen), findsOneWidget);
        expect(find.byType(CNCheckboxListTile), findsNothing);
        if (singleBooks) {
          expect(find.text('按文件选择，不会带入同系列的其他卷或版本。'), findsOneWidget);
        } else {
          expect(find.textContaining('不受当前筛选条件限制'), findsOneWidget);
          expect(find.text('当前列表显示 1 个文件 · 操作整个系列'), findsOneWidget);
        }
        expect(find.text('移出当前书架'), findsNothing);
        await _chooseTarget(tester);
        await tester.tap(find.text('加入书架'));
        await tester.pumpAndSettle();
        expect(find.byType(ShelfBatchScreen), findsNothing);
        expect(find.byType(CNPosterCard), findsOneWidget);
        expect(
          catalog
              .entriesOnShelf(shelfId)
              .map((e) => e.document.id.value)
              .toSet(),
          singleBooks ? {'b'} : {'a', 'b', 'alternate'},
        );
        await tester.tap(find.text('Favorite'));
        await tester.pumpAndSettle();
        if (!singleBooks) {
          await tester.tap(find.byTooltip('切换到单本'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(CNPosterCard), findsNWidgets(singleBooks ? 1 : 3));
        await tester.tap(find.byTooltip('切换到列表视图'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('开启多选'));
        await tester.pumpAndSettle();
        expect(find.byType(Checkbox), findsNWidgets(singleBooks ? 1 : 3));
        await tester.tap(find.byType(Checkbox).first);
        await tester.pumpAndSettle();
        expect(find.text('已选 1 本'), findsOneWidget);
        if (!singleBooks) await tester.tap(find.text('全选'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('管理所选…'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移出当前书架'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移出'));
        await tester.pumpAndSettle();
        expect(find.byType(ShelfBatchScreen), findsNothing);
        expect(find.byType(CNPosterCard), findsNothing);
        expect(catalog.entries, hasLength(4));
        expect(
          catalog.entries
              .firstWhere((e) => e.document.id.value == 'a')
              .progress
              ?.pageIndex,
          3,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'failed SQLite batch stays open, retains selection and can retry',
    (tester) async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      _seedBatch(catalog, singleBooks: true, included: true);
      final before = _shelfState(catalog);
      db.execute("""CREATE TRIGGER fail_batch BEFORE DELETE ON shelf_exclusions
      WHEN OLD.shelf_id='f' AND OLD.document_id='a'
      BEGIN SELECT RAISE(ABORT, 'batch write failed'); END""");
      await tester.pumpWidget(
        MaterialApp(
          home: ShelfBatchScreen(
            catalog: catalog,
            entries: catalog.entries,
            singleBooks: true,
          ),
        ),
      );
      await tester.tap(find.text('全选'));
      await _chooseTarget(tester);
      await tester.tap(find.text('加入书架'));
      await tester.pumpAndSettle();
      expect(find.text('书架操作失败，请重试。'), findsOneWidget);
      expect(find.text('已选 2 本'), findsOneWidget);
      expect(_shelfState(catalog), before);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '加入书架'))
            .onPressed,
        isNotNull,
      );
      db.execute('DROP TRIGGER fail_batch');
      await tester.tap(find.text('加入书架'));
      await tester.pumpAndSettle();
      expect(catalog.entriesOnShelf(const ShelfId('f')), hasLength(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native shelf forms save stable identity and cancellation does not write',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('comicnotes/forms');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      Object? result;
      late MethodCall received;
      messenger.setMockMethodCallHandler(channel, (call) async {
        received = call;
        return result;
      });
      final catalog = MemoryLibraryCatalog([book('a')]);
      final shelf = Shelf(
        id: const ShelfId('f'),
        title: 'Favorite',
        sortOrder: 2,
      );
      catalog.saveShelf(shelf);
      catalog.addBooksToShelf(shelf.id, [const DocumentId('a')]);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      await renameLibraryShelf(context, catalog, shelf);
      expect(catalog.shelves.single.title, 'Favorite');
      result = {'title': '  Renamed  '};
      await renameLibraryShelf(context, catalog, shelf);
      expect(received.method, 'show');
      expect(received.arguments['title'], '重命名书架');
      expect(received.arguments['inlineTitle'], isTrue);
      expect(catalog.shelves.single.title, 'Renamed');
      expect(catalog.shelves.single.id, shelf.id);
      expect(catalog.shelves.single.createdAt, shelf.createdAt);
      expect(catalog.shelves.single.sortOrder, 2);
      expect(catalog.entriesOnShelf(shelf.id), hasLength(1));
      await tester.pumpWidget(ComicNotesApp(catalog: catalog));
      await tapLibrarySidebar(tester, '漫画');
      await tester.pumpAndSettle();
      result = null;
      final toggle = find.byKey(const ValueKey('library-shelves-toggle'));
      Future<void> createShelf() async {
        await tester.ensureVisible(toggle);
        await tester.tap(
          toggle,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('新建书架'));
        await tester.pumpAndSettle();
      }

      await createShelf();
      expect(catalog.shelves, hasLength(1));
      expect(received.arguments['title'], '新建书架');
      expect(received.arguments['inlineTitle'], isTrue);
      result = {'title': 'New shelf'};
      await createShelf();
      expect(catalog.shelves, hasLength(2));
      expect(catalog.shelves.last.title, 'New shelf');
      expect(catalog.shelves.first.id, shelf.id);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}

Future<void> _chooseTarget(WidgetTester tester) async {
  await tester.tap(find.byType(CNDropdownButtonFormField<ShelfId>));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Favorite').last);
  await tester.pumpAndSettle();
}

void _seedBatch(
  LibraryCatalog catalog, {
  required bool singleBooks,
  required bool included,
}) {
  catalog.add(book('a', read: true));
  catalog.add(book('b', series: 't'));
  catalog.saveShelf(Shelf(id: const ShelfId('f'), title: 'Favorite'));
  catalog.saveShelf(
    Shelf(id: const ShelfId('other'), title: 'Other', sortOrder: 1),
  );
  catalog.addBooksToShelf(const ShelfId('other'), [const DocumentId('a')]);
  for (final entry in catalog.entries) {
    if (singleBooks || !included) {
      catalog.setSeriesOnShelf(const ShelfId('f'), entry.series.id, true);
    }
    if (!included) {
      catalog.setDocumentOnShelf(const ShelfId('f'), entry.document.id, true);
    }
    catalog.setShelfExclusion(
      const ShelfId('f'),
      entry.document.id,
      included || entry.document.id.value == 'b',
    );
  }
}

void _applyBatch(
  LibraryCatalog catalog, {
  required bool singleBooks,
  required bool included,
}) {
  if (singleBooks) {
    final ids = catalog.entries.map((e) => e.document.id);
    if (included) {
      catalog.addBooksToShelf(const ShelfId('f'), ids);
    } else {
      catalog.removeBooksFromShelf(const ShelfId('f'), ids);
    }
  } else {
    catalog.updateShelfMembership(
      const ShelfId('f'),
      series: catalog.entries.map((e) => e.series.id),
      included: included,
    );
  }
}

Map<String, Set<String>> _shelfState(LibraryCatalog catalog) => {
  for (final id in catalog.shelves.map((s) => s.id.value)) ...{
    '$id/series': catalog
        .seriesOnShelf(ShelfId(id))
        .map((s) => s.id.value)
        .toSet(),
    '$id/documents': catalog
        .documentsOnShelf(ShelfId(id))
        .map((d) => d.value)
        .toSet(),
    '$id/exclusions': catalog
        .excludedFromShelf(ShelfId(id))
        .map((d) => d.value)
        .toSet(),
  },
};

void _expectBatchResult(
  LibraryCatalog catalog, {
  required bool singleBooks,
  required bool included,
}) {
  final state = _shelfState(catalog);
  expect(state['f/series'], singleBooks || included ? {'s', 't'} : isEmpty);
  expect(state['f/documents'], singleBooks && included ? {'a', 'b'} : isEmpty);
  expect(
    state['f/exclusions'],
    singleBooks && !included ? {'a', 'b'} : isEmpty,
  );
  expect(
    catalog
        .entriesOnShelf(const ShelfId('f'))
        .map((e) => e.document.id.value)
        .toSet(),
    included ? {'a', 'b'} : isEmpty,
  );
  expect(
    catalog.entriesOnShelf(const ShelfId('other')).single.document.id.value,
    'a',
  );
  expect(catalog.entries, hasLength(2));
  expect(
    catalog.entries
        .firstWhere((e) => e.document.id.value == 'a')
        .progress
        ?.pageIndex,
    3,
  );
}

class _FailingShelfCatalog extends MemoryLibraryCatalog {
  DocumentId? failOnDocument;
  ShelfId? failOnShelf;

  @override
  void setShelfExclusion(
    ShelfId shelfId,
    DocumentId documentId,
    bool excluded,
  ) {
    super.setShelfExclusion(shelfId, documentId, excluded);
    if (documentId == failOnDocument &&
        (failOnShelf == null || shelfId == failOnShelf)) {
      throw StateError('shelf write failed');
    }
  }
}

void _seedShelfEditors(LibraryCatalog catalog) {
  catalog.add(book('a', read: true));
  catalog.add(book('b'));
  catalog.add(book('c', series: 't'));
  for (final (order, id) in ['f', 'other', 'stable', 'files'].indexed) {
    catalog.saveShelf(Shelf(id: ShelfId(id), title: id, sortOrder: order));
  }
  for (final id in ['f', 'stable']) {
    catalog.setSeriesOnShelf(ShelfId(id), const SeriesId('s'), true);
    catalog.setDocumentOnShelf(ShelfId(id), const DocumentId('a'), true);
  }
  catalog.setDocumentOnShelf(
    const ShelfId('other'),
    const DocumentId('b'),
    true,
  );
  catalog.setDocumentOnShelf(
    const ShelfId('files'),
    const DocumentId('a'),
    true,
  );
  for (final id in ['f', 'other']) {
    catalog.setShelfExclusion(ShelfId(id), const DocumentId('a'), true);
  }
  catalog.setShelfExclusion(
    const ShelfId('stable'),
    const DocumentId('b'),
    true,
  );
}
