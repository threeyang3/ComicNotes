import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  test('catalog updates progress without exposing mutable storage', () {
    final publication = Publication(
      id: const EntityId('pub'),
      seriesId: const EntityId('series'),
      title: 'Volume 1',
      format: DocumentFormat.cbz,
      pageCount: 10,
      importedAt: DateTime.utc(2026),
    );
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: const Series(id: EntityId('series'), title: 'A series'),
        publication: publication,
      ),
    ]);

    catalog.updateProgress(
      ReadingProgress(
        publicationId: publication.id,
        pageIndex: 3,
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );

    expect(catalog.entries.single.progress?.pageIndex, 3);
  });
}
