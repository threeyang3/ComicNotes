import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('persists catalog and reading progress through SQLite', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    final series = const Series(id: EntityId('series-1'), title: 'Blue Period');
    final publication = Publication(
      id: const EntityId('volume-1'),
      seriesId: series.id,
      title: 'Volume 1',
      format: DocumentFormat.cbz,
      pageCount: 180,
      importedAt: DateTime.utc(2026, 1, 1),
      filePath: '/library/volume-1.cbz',
    );
    catalog.add(LibraryEntry(series: series, publication: publication));
    catalog.updateProgress(
      ReadingProgress(
        publicationId: publication.id,
        pageIndex: 24,
        updatedAt: DateTime.utc(2026, 1, 2),
      ),
    );

    final entry = catalog.entries.single;
    expect(entry.publication.filePath, '/library/volume-1.cbz');
    expect(entry.progress?.pageIndex, 24);
    catalog.close();
  });
}
