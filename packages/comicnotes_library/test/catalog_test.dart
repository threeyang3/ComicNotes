import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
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
