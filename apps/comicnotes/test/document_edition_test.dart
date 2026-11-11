import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/library/document_edition_editor.dart';
import 'package:comicnotes/features/library/import_title.dart';

import 'database_schema_fixture.dart';

LibraryEntry entry(String id) => LibraryEntry(
  series: Series(id: const SeriesId('s'), title: 'Series'),
  publication: const Publication(
    id: PublicationId('p'),
    seriesId: SeriesId('s'),
    title: '第 1 卷',
    number: 1,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 2,
    title: 'Series 台版第1卷',
  ),
);
void main() {
  for (final sqlite in [false, true]) {
    test(
      'editions belong to files, preserve progress and survive edits (sqlite=$sqlite)',
      () {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final LibraryCatalog catalog = sqlite
            ? SqliteLibraryCatalog(db)
            : MemoryLibraryCatalog();
        catalog.add(entry('a'));
        catalog.add(entry('b'));
        catalog.saveDocumentEdition(const DocumentId('a'), '台版 · 彩版');
        catalog.saveDocumentEdition(const DocumentId('b'), '日版');
        catalog.saveDocumentEdition(
          const DocumentId('a'),
          '黑白版',
          manual: false,
        );
        catalog.updateProgress(
          DocumentProgress(
            documentId: const DocumentId('a'),
            pageIndex: 1,
            updatedAt: DateTime.utc(2026),
          ),
        );
        catalog.saveSeries(Series(id: const SeriesId('s'), title: 'Renamed'));
        final a = catalog.entries.firstWhere((e) => e.document.id.value == 'a');
        final b = catalog.entries.firstWhere((e) => e.document.id.value == 'b');
        expect(a.edition, '台版 · 彩版');
        expect(a.editionIsManual, isTrue);
        expect(b.edition, '日版');
        expect(a.progress?.pageIndex, 1);
        expect(a.publication.id, b.publication.id);
        catalog.saveDocumentEdition(a.document.id, null);
        catalog.saveDocumentEdition(a.document.id, '台版', manual: false);
        final reopened = sqlite ? SqliteLibraryCatalog(db) : catalog;
        final cleared = reopened.entries.firstWhere(
          (e) => e.document.id == a.document.id,
        );
        expect(cleared.edition, isNull);
        expect(cleared.editionIsManual, isTrue);
        expect(fileEdition(cleared), isNull);
        expect(
          reopened.entries
              .firstWhere((e) => e.document.id == b.document.id)
              .edition,
          '日版',
        );
      },
    );
  }
  test('v8 upgrade preserves original files and accepts new edition rows', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    var catalog = SqliteLibraryCatalog(db);
    catalog.add(entry('a'));
    db.execute('DROP TABLE want_to_read_series');
    db.execute('DROP TABLE shelf_exclusions');
    db.execute('DROP TABLE shelf_documents');
    db.execute('DROP TABLE document_editions');
    db.execute('DROP TABLE download_queue_items');
    db.execute('DROP TABLE comic_scan_reports');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version=8');
    catalog = SqliteLibraryCatalog(db);
    expect(catalog.entries.single.document.id, const DocumentId('a'));
    expect(db.userVersion, comicNotesSchemaVersion);
    catalog.saveDocumentEdition(const DocumentId('a'), '自制全彩');
    expect(catalog.entries.single.edition, '自制全彩');
  });
  test('recognized combinations do not become series names', () {
    for (final name in [
      'Series 台版 彩版第1卷.cbz',
      'Series_01[台版][彩版].pdf',
      'Series 第1卷（台版）（彩版）',
    ]) {
      final parsed = ImportTitle.parse(name);
      expect(parsed.series, 'Series', reason: name);
      expect(parsed.edition, '台版 · 彩版');
      expect(parsed.number, 1);
    }
    expect(ImportTitle.forScan('Series_02.cbz', 'Series（彩版）').edition, '彩版');
    expect(normalizeDocumentEdition('彩版 / 臺版 / 彩版'), '台版 · 彩版');
    expect(() => normalizeDocumentEdition('a' * 81), throwsArgumentError);
    expect(ImportTitle.parse('20世纪少年').series, '20世纪少年');
    expect(ImportTitle.forScan('02.cbz', 'Series[台版][彩版]').edition, '台版 · 彩版');
  });
  testWidgets(
    'edition dialog saves a preset and cancellation leaves it unchanged',
    (tester) async {
      final catalog = MemoryLibraryCatalog([entry('a')]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => editDocumentEdition(
                  context,
                  catalog,
                  catalog.entries.single,
                ),
                child: const Text('设置版本'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('设置版本'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CNDropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('日版').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.edition, '日版');
      await tester.tap(find.text('设置版本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(catalog.entries.single.edition, '日版');
    },
  );
}
