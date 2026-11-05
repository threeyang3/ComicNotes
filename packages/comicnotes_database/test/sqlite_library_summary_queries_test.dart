import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('catalog browsing leaves 16000 page locators unread', () {
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    const seriesCount = 20, volumesPerSeries = 10, pageCount = 80;
    final now = DateTime.utc(2026, 11, 1);
    for (var i = 0; i < seriesCount; i++) {
      final series = Series(
        id: SeriesId('series-$i'),
        title: 'Shelf story $i',
        createdAt: now,
        updatedAt: now,
      );
      for (var volume = 0; volume < volumesPerSeries; volume++) {
        final key = '$i-$volume';
        catalog.add(
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId('publication-$key'),
              seriesId: series.id,
              title: 'Volume $volume',
              number: volume + 1,
              sortOrder: volume,
            ),
            document: Document(
              id: DocumentId('document-$key'),
              format: DocumentFormat.cbz,
              pageCount: pageCount,
              createdAt: now,
              updatedAt: now,
              pages: [
                for (var index = 0; index < pageCount; index++)
                  DocumentPage(
                    id: PageId('page-$key-$index'),
                    pageIndex: index,
                    sourceName: '$index.png',
                    locator: SourcePageLocator(
                      entryName: '$index.png',
                      entryOccurrence: 0,
                      archiveOrder: index,
                      uncompressedSize: 10,
                      crc32: index,
                    ),
                  ),
              ],
            ),
            originLocations: ['/fixture/book-$key.cbz'],
          ),
        );
      }
    }

    // Observe locator reads at the SQL boundary without changing the catalog
    // query or its mapper. A query that reads then drops the page objects fails.
    final pageReads = <(String, int)>{};
    db.createFunction(
      functionName: 'observed_locator',
      argumentCount: const AllowedArgumentCount(3),
      directOnly: false,
      function: (args) {
        pageReads.add((args[0] as String, args[1] as int));
        return args[2];
      },
    );
    db.execute('ALTER TABLE document_pages RENAME TO fixture_document_pages');
    db.execute('''CREATE VIEW document_pages AS
      SELECT document_id, page_id, page_index, source_name, fingerprint,
        observed_locator(document_id, page_index, locator_json) AS locator_json
      FROM fixture_document_pages''');

    final all = catalog.summaryEntries;
    expect(all, hasLength(seriesCount * volumesPerSeries));
    expect(all.every((entry) => entry.document.pages.isEmpty), isTrue);
    final series = catalog.summariesForSeries(const SeriesId('series-12'));
    expect(series, hasLength(volumesPerSeries));
    final first = catalog.searchSummaries('Shelf story 12', 3, 0);
    final second = catalog.searchSummaries('Shelf story 12', 3, 3);
    expect(
      first.map((entry) => entry.document.id),
      series.take(3).map((entry) => entry.document.id),
    );
    expect(
      second.map((entry) => entry.document.id),
      series.skip(3).take(3).map((entry) => entry.document.id),
    );
    const selected = DocumentId('document-12-4');
    final details = catalog.summaryForDocument(selected)!;
    expect(details.document.pageCount, pageCount);
    expect(details.originLocations, ['/fixture/book-12-4.cbz']);
    expect(details.document.pages, isEmpty);
    expect(pageReads, isEmpty);

    final pages = catalog.pagesForDocument(selected);
    expect(pages, hasLength(pageCount));
    expect(pages.first.id, const PageId('page-12-4-0'));
    expect(pages.last.locator.entryName, '79.png');
    expect(pageReads, {
      for (var index = 0; index < pageCount; index++) (selected.value, index),
    });

    pageReads.clear();
    final full = catalog.entries;
    expect(
      full.singleWhere((entry) => entry.document.id == selected).document.pages,
      hasLength(pageCount),
    );
    expect(pageReads, hasLength(seriesCount * volumesPerSeries * pageCount));
  });
}
