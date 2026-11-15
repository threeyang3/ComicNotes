import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  test('want to read is a manual series selection independent of shelves', () {
    const seriesId = SeriesId('selected');
    const documentId = DocumentId('selected-1');
    final catalog = MemoryLibraryCatalog([
      for (final id in ['selected-1', 'selected-2', 'other'])
        LibraryEntry(
          series: Series(
            id: id == 'other' ? const SeriesId('other') : seriesId,
            title: id == 'other' ? 'Other unread series' : 'Selected series',
          ),
          publication: Publication(
            id: PublicationId('publication-$id'),
            seriesId: id == 'other' ? const SeriesId('other') : seriesId,
            title: id,
          ),
          document: Document(
            id: DocumentId(id),
            format: DocumentFormat.cbz,
            pageCount: 10,
          ),
        ),
    ]);
    expect(catalog.wantToReadSeriesIds, isEmpty);
    catalog.setWantToRead(const SeriesId('missing'), true);
    expect(catalog.wantToReadSeriesIds, isEmpty);
    expect(catalog.seriesSummaries, hasLength(2));

    catalog.setWantToRead(seriesId, true);
    catalog.setWantToRead(seriesId, true);
    expect(catalog.wantToReadSeriesIds, {seriesId});
    expect(() => catalog.wantToReadSeriesIds.clear(), throwsUnsupportedError);
    final selected = catalog.wantToReadSeriesIds;

    const shelfId = ShelfId('ordinary');
    catalog.saveShelf(Shelf(id: shelfId, title: 'Ordinary shelf'));
    catalog.setSeriesShelves(seriesId, {shelfId});
    catalog.setSeriesShelves(seriesId, {});
    catalog.setDocumentShelves(documentId, {shelfId});
    catalog.deleteShelf(shelfId);
    catalog.updateProgress(
      DocumentProgress(
        documentId: documentId,
        pageId: const PageId('last-page'),
        pageIndex: 9,
        completed: true,
        updatedAt: DateTime.utc(2026),
      ),
    );
    expect(catalog.wantToReadSeriesIds, {seriesId});
    expect(catalog.entries.first.progress?.completed, isTrue);
    expect(catalog.entries, hasLength(3));

    catalog.setWantToRead(seriesId, false);
    catalog.setWantToRead(seriesId, false);
    expect(catalog.wantToReadSeriesIds, isEmpty);
    expect(selected, {seriesId}, reason: 'The getter returns a snapshot');
    expect(catalog.entries.first.progress?.pageId, const PageId('last-page'));
  });

  test('catalog updates progress without exposing mutable storage', () {
    final publication = Publication(
      id: const PublicationId('pub'),
      seriesId: const SeriesId('series'),
      title: 'Volume 1',
    );
    final document = Document(
      id: const DocumentId('doc'),
      format: DocumentFormat.cbz,
      pageCount: 10,
      createdAt: DateTime.utc(2026),
    );
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: Series(id: const SeriesId('series'), title: 'A series'),
        publication: publication,
        document: document,
      ),
    ]);

    catalog.updateProgress(
      DocumentProgress(
        documentId: document.id,
        pageId: const PageId('page-4'),
        pageIndex: 3,
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );

    expect(catalog.entries.single.progress?.pageIndex, 3);
  });

  test('edition and library edits preserve the rest of an entry', () {
    const seriesId = SeriesId('series');
    const publication = Publication(
      id: PublicationId('volume'),
      seriesId: seriesId,
      title: 'Volume 1',
      fullTitle: 'Volume 1: First edition',
    );
    final document = Document(
      id: const DocumentId('volume-file'),
      format: DocumentFormat.cbz,
      pageCount: 1,
    );
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica'),
      documentId: document.id,
      sourceId: const SourceId('remote'),
      location: 'file:1',
      kind: DocumentReplicaKind.remote,
    );
    const pages = [
      DocumentPage(
        id: PageId('page'),
        pageIndex: 0,
        sourceName: '01.jpg',
        locator: SourcePageLocator(
          entryName: '01.jpg',
          entryOccurrence: 0,
          archiveOrder: 0,
          uncompressedSize: 0,
          crc32: 0,
        ),
      ),
    ];
    final progress = DocumentProgress(
      documentId: document.id,
      pageId: pages.single.id,
      pageIndex: 0,
      updatedAt: DateTime.utc(2026),
    );
    final upload = BaiduUploadedReplica(accountKey: 'a' * 64, fsid: '1');
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: Series(id: seriesId, title: 'Series'),
        publication: publication,
        document: document,
        documentPages: pages,
        replica: replica,
        progress: progress,
        readOverride: true,
        edition: '日版',
        editionIsManual: true,
        originLocations: const ['original.cbz'],
        isSyncedOnly: true,
        baiduUpload: upload,
      ),
    ]);

    catalog.saveDocumentEditions([document.id], null);
    catalog.saveDocumentEdition(document.id, '扫描版', manual: false);
    catalog.setDocumentRead(document.id, false);
    catalog.savePublicationCover(publication.id, null);
    final newSeries = Series(id: const SeriesId('new'), title: 'New series');
    catalog.movePublication(publication.id, newSeries);
    final updated = catalog.entries.single;

    expect(updated.edition, isNull);
    expect(updated.editionIsManual, isTrue);
    expect(updated.readOverride, isFalse);
    expect(updated.series, same(newSeries));
    expect(updated.publication.seriesId, newSeries.id);
    expect(updated.publication.fullTitle, publication.fullTitle);
    expect(updated.document, same(document));
    expect(updated.documentPages, same(pages));
    expect(updated.replica, same(replica));
    expect(updated.progress, same(progress));
    expect(updated.originLocations, ['original.cbz']);
    expect(updated.isSyncedOnly, isTrue);
    expect(updated.baiduUpload, upload);
  });

  test(
    'summary counts publications once when they have multiple documents',
    () {
      final series = Series(id: const SeriesId('series'), title: 'Series');
      final publication = Publication(
        id: const PublicationId('publication'),
        seriesId: series.id,
        title: 'Volume 1',
      );
      final catalog = MemoryLibraryCatalog();
      for (var part = 1; part <= 2; part++) {
        final document = Document(
          id: DocumentId('document-$part'),
          format: DocumentFormat.cbz,
          pageCount: 6,
        );
        catalog.add(
          LibraryEntry(
            series: series,
            publication: publication,
            document: document,
          ),
        );
      }

      expect(catalog.entries, hasLength(2));
      expect(catalog.seriesSummaries.single.publicationCount, 1);
      expect(catalog.seriesSummaries.single.documentCount, 2);
    },
  );
}
