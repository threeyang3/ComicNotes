import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _first = SeriesId('first');
const _other = SeriesId('other');
const _book = DocumentId('book');
const _shelf = ShelfId('shelf');
const _second = ShelfId('second');

LibraryEntry _entry(SeriesId series, DocumentId document) => LibraryEntry(
  series: Series(id: series, title: series.value),
  publication: Publication(
    id: PublicationId('${series.value}-${document.value}'),
    seriesId: series,
    title: series.value,
  ),
  document: Document(id: document, format: DocumentFormat.cbz, pageCount: 10),
);

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog() : super(sqlite3.openInMemory());

  int summaries = 0;
  int shelfLists = 0;
  int documents = 0;
  int exclusions = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    summaries++;
    return super.summaryEntries;
  }

  @override
  List<Series> seriesOnShelf(ShelfId shelfId) {
    shelfLists++;
    return super.seriesOnShelf(shelfId);
  }

  @override
  Set<DocumentId> documentsOnShelf(ShelfId shelfId) {
    documents++;
    return super.documentsOnShelf(shelfId);
  }

  @override
  Set<DocumentId> excludedFromShelf(ShelfId shelfId) {
    exclusions++;
    return super.excludedFromShelf(shelfId);
  }
}

void main() {
  for (final persistent in [false, true]) {
    LibraryCatalog openCatalog() {
      if (!persistent) return MemoryLibraryCatalog();
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      return catalog;
    }

    test('removing a file inherited from any series hides every link '
        '(sqlite=$persistent)', () {
      final catalog = openCatalog();
      expect(catalog.shelfMembershipForDocument(_book).available, isFalse);
      catalog.add(_entry(_first, _book));
      catalog.add(_entry(_other, _book));
      expect(catalog.shelfMembershipForDocument(_book).available, isTrue);
      catalog.saveShelf(Shelf(id: _shelf, title: 'Shelf'));
      for (final series in [_first, _other]) {
        catalog.setSeriesOnShelf(_shelf, series, true);
        catalog.addBooksToShelf(_shelf, [_book]);
        catalog.removeBooksFromShelf(_shelf, [_book, _book]);
        expect(catalog.documentsOnShelf(_shelf), isEmpty);
        expect(catalog.excludedFromShelf(_shelf), {_book});
        expect(catalog.entriesOnShelf(_shelf), isEmpty);
        catalog.setSeriesOnShelf(_shelf, series, false);
      }
    });

    test('single-file membership uses only visible links and respects '
        'exclusions on preview and save (sqlite=$persistent)', () {
      final catalog = openCatalog();
      catalog.add(_entry(_first, _book));
      catalog.add(_entry(_other, _book));
      catalog.saveShelf(
        Shelf(id: _shelf, title: 'Shelf'),
        initialSeries: _other,
      );
      catalog.saveShelf(Shelf(id: _second, title: 'Second'));
      catalog.addBooksToShelf(_second, [_book]);

      final all = catalog.shelfMembershipForDocument(_book);
      expect(all.direct, {_second});
      expect(all.inherited, {_shelf});
      expect(() => all.direct.clear(), throwsUnsupportedError);
      catalog.setDocumentShelves(_book, {_shelf, _second});
      expect(catalog.documentsOnShelf(_shelf), isEmpty);

      final hidden = {_other};
      final visible = catalog.shelfMembershipForDocument(
        _book,
        excludedSeries: hidden,
      );
      expect(visible.inherited, isEmpty);
      expect(visible.direct, {_second});
      catalog.setDocumentShelves(_book, {_shelf}, excludedSeries: hidden);
      expect(catalog.documentsOnShelf(_shelf), {_book});
      expect(catalog.documentsOnShelf(_second), isEmpty);
      expect(catalog.shelfIdsForSeries(_other), {_shelf});

      final blocked = {_other, _first};
      final unavailable = catalog.shelfMembershipForDocument(
        _book,
        excludedSeries: blocked,
      );
      expect(unavailable.available, isFalse);
      expect(unavailable.direct, isEmpty);
      expect(unavailable.inherited, isEmpty);
      expect(
        () => catalog.setDocumentShelves(_book, {}, excludedSeries: blocked),
        throwsStateError,
      );
      expect(catalog.documentsOnShelf(_shelf), {_book});

      catalog.setShelfExclusion(_shelf, _book, true);
      catalog.setShelfExclusion(_second, _book, true);
      final excluded = catalog.shelfMembershipForDocument(_book);
      expect(excluded.available, isTrue);
      expect(excluded.direct, isEmpty);
      expect(excluded.inherited, isEmpty);
      catalog.setDocumentShelves(_book, {_shelf});
      expect(catalog.excludedFromShelf(_shelf), isEmpty);
    });
  }

  test('shelf changes do not fetch library summaries or full shelf lists', () {
    final catalog = _CountingCatalog();
    addTearDown(catalog.close);
    const unrelated = DocumentId('unrelated');
    catalog.add(_entry(_first, _book));
    catalog.add(_entry(_other, unrelated));
    catalog.saveShelf(Shelf(id: _shelf, title: 'Shelf'));
    catalog.saveShelf(Shelf(id: _second, title: 'Second'));
    catalog.setShelfExclusion(_shelf, unrelated, true);
    catalog.setShelfExclusion(_second, _book, true);
    catalog.setSeriesShelves(_first, {_shelf, _second});
    expect(catalog.excludedFromShelf(_second), isEmpty);
    catalog.removeBooksFromShelf(_shelf, [_book]);
    final before = (catalog.exclusions, catalog.documents);
    final membership = catalog.shelfMembershipForDocument(_book);
    expect(membership.inherited, {_second});
    catalog.setDocumentShelves(_book, {_shelf});
    expect((catalog.exclusions, catalog.documents), before);
    expect(catalog.documentsOnShelf(_shelf), {_book});
    expect(catalog.documentsOnShelf(_second), isEmpty);
    catalog.setSeriesShelves(_first, {_second});
    expect(catalog.documentsOnShelf(_shelf), isEmpty);
    expect(catalog.excludedFromShelf(_shelf), {unrelated});
    expect(catalog.shelfIdsForSeries(_first), {_second});
    expect(catalog.summaries, 0);
    expect(catalog.shelfLists, 0);
  });
}
