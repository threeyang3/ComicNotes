import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('persists catalog and reading progress through SQLite', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    final series = Series(id: const SeriesId('series-1'), title: 'Blue Period');
    final publication = Publication(
      id: const PublicationId('volume-1'),
      seriesId: series.id,
      title: 'Volume 1',
    );
    final document = Document(
      id: const DocumentId('doc-1'),
      format: DocumentFormat.cbz,
      pageCount: 180,
      fingerprint: 'sha256:archive',
      pages: const [
        DocumentPage(
          id: PageId('stable-page-1'),
          pageIndex: 0,
          sourceName: '001.jpg',
          locator: SourcePageLocator(
            entryName: '001.jpg',
            entryOccurrence: 0,
            archiveOrder: 4,
            uncompressedSize: 200,
            crc32: 17,
          ),
        ),
      ],
      createdAt: DateTime.utc(2026, 1, 1),
    );
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica-1'),
      documentId: document.id,
      sourceId: const SourceId('local'),
      location: '/library/volume-1.cbz',
      kind: DocumentReplicaKind.managedLocal,
      updatedAt: DateTime.utc(2026, 1, 1),
    );
    catalog.add(
      LibraryEntry(
        series: series,
        publication: publication,
        document: document,
        replica: replica,
      ),
    );
    catalog.updateProgress(
      DocumentProgress(
        documentId: document.id,
        pageId: const PageId('page-24'),
        pageIndex: 24,
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );

    final entry = catalog.entries.single;
    expect(entry.document.id, document.id);
    expect(entry.document.fingerprint, 'sha256:archive');
    expect(catalog.pagesForDocument(document.id), hasLength(1));
    expect(
      catalog.pagesForDocument(document.id).single.id,
      const PageId('stable-page-1'),
    );
    expect(
      catalog.pagesForDocument(document.id).single.locator.archiveOrder,
      4,
    );
    expect(entry.replica?.location, '/library/volume-1.cbz');
    expect(entry.progress?.pageIndex, 24);
    expect(entry.progress?.pageId, const PageId('page-24'));
    catalog.close();
  });

  test('persists multiple replicas and shelf membership independently', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    final series = Series(id: const SeriesId('series-a'), title: 'Series A');
    final publication = Publication(
      id: const PublicationId('publication-a'),
      seriesId: series.id,
      title: 'Volume 1',
    );
    final document = Document(
      id: const DocumentId('document-a'),
      format: DocumentFormat.cbz,
      pageCount: 5,
    );
    catalog.add(
      LibraryEntry(
        series: series,
        publication: publication,
        document: document,
        replica: DocumentReplica(
          id: const DocumentReplicaId('replica-local'),
          documentId: document.id,
          sourceId: const SourceId('local'),
          location: '/managed/book.cbz',
          kind: DocumentReplicaKind.managedLocal,
        ),
      ),
    );
    database.execute(
      '''INSERT INTO document_replicas
      (id, document_id, source_id, location, kind, availability, updated_at)
      VALUES ('replica-nas', 'document-a', 'nas', 'library/book.cbz', 'remote', 'offline', '2026-01-03T00:00:00Z')''',
    );
    final shelf = Shelf(id: const ShelfId('shelf'), title: 'Favorites');
    catalog.saveShelf(shelf);
    catalog.setSeriesOnShelf(shelf.id, series.id, true);

    final entry = catalog.entries.single;
    expect(
      database
          .select('SELECT COUNT(*) AS n FROM document_replicas')
          .single['n'],
      2,
    );
    expect(entry.replica?.id, const DocumentReplicaId('replica-local'));
    expect(catalog.seriesOnShelf(shelf.id).single.id, series.id);
    catalog.setSeriesOnShelf(shelf.id, series.id, false);
    expect(catalog.seriesOnShelf(shelf.id), isEmpty);
    catalog.deleteShelf(shelf.id);
    expect(
      database.select('SELECT COUNT(*) AS n FROM shelf_series').single['n'],
      0,
    );
    catalog.close();
  });

  test(
    'keeps multiple documents under one publication in one series summary',
    () {
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      final series = Series(id: const SeriesId('series'), title: 'Series');
      final publication = Publication(
        id: const PublicationId('publication'),
        seriesId: series.id,
        title: 'Collected edition',
      );
      for (var part = 1; part <= 2; part++) {
        final document = Document(
          id: DocumentId('document-$part'),
          format: DocumentFormat.cbz,
          pageCount: 4,
          title: 'Part $part',
          createdAt: DateTime.utc(2026),
        );
        catalog.add(
          LibraryEntry(
            series: series,
            publication: publication,
            document: document,
          ),
        );
      }

      expect(catalog.entries.map((entry) => entry.document.id.value).toSet(), {
        'document-1',
        'document-2',
      });
      expect(catalog.seriesSummaries.single.publicationCount, 1);
      expect(catalog.seriesSummaries.single.documentCount, 2);
      expect(
        catalog.seriesSummaries.single.publications.single.publication.id,
        publication.id,
      );
      catalog.close();
    },
  );
}
