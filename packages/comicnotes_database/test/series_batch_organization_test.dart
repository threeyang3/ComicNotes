import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Database database;
  late SqliteLibraryCatalog catalog;
  final source = Series(id: const SeriesId('source'), title: 'Source');
  final target = Series(id: const SeriesId('target'), title: 'Target');
  const started = DocumentId('started');
  const alternate = DocumentId('alternate');
  const later = DocumentId('later');
  const existing = DocumentId('existing');
  const firstVolume = PublicationId('one');
  const secondVolume = PublicationId('two');

  setUp(() {
    database = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(database);
    addTearDown(catalog.close);
    void add(
      Series series,
      PublicationId volume,
      DocumentId id, {
      String? edition,
    }) {
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: volume,
            seriesId: series.id,
            title: volume.value,
            number: volume == firstVolume ? 1 : 2,
          ),
          document: Document(id: id, format: DocumentFormat.cbz, pageCount: 5),
          edition: edition,
        ),
      );
    }

    add(source, firstVolume, started, edition: '台版');
    add(source, firstVolume, alternate, edition: '日版');
    add(source, secondVolume, later);
    add(target, const PublicationId('target-volume'), existing);
    catalog.updateProgress(
      DocumentProgress(
        documentId: started,
        pageId: const PageId('page-3'),
        pageIndex: 3,
        updatedAt: DateTime.utc(2026),
      ),
    );
    catalog.setDocumentRead(alternate, true);
    SqliteAnnotationStore(database).save(
      Annotation(
        id: 'note',
        documentId: started,
        publicationId: firstVolume,
        pageId: const PageId('page-3'),
        kind: AnnotationKind.pageNote,
        body: 'User note',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
  });

  test('mark unread preserves cursor and rolls back a stale selection', () {
    expect(
      () => catalog.setSeriesDocumentsRead(source.id, [
        alternate,
        existing,
      ], false),
      throwsStateError,
    );
    expect(catalog.summaryForDocument(alternate)?.isRead, isTrue);
    catalog.setSeriesDocumentsRead(source.id, [alternate, started], false);
    expect(catalog.summaryForDocument(started)?.isReading, isFalse);
    expect(catalog.summaryForDocument(alternate)?.isRead, isFalse);
    expect(
      catalog.summaryForDocument(started)?.progress?.pageId,
      const PageId('page-3'),
    );
    expect(catalog.summaryForDocument(later)?.readOverride, isNull);
  });

  test(
    'moves whole publications and rejects a publication outside the source',
    () {
      expect(
        () => catalog.moveSeriesPublications(source.id, target.id, [
          firstVolume,
          const PublicationId('target-volume'),
        ]),
        throwsStateError,
      );
      expect(catalog.summaryForDocument(started)?.series.id, source.id);
      catalog.moveSeriesPublications(source.id, target.id, [firstVolume]);
      for (final (id, edition) in [(started, '台版'), (alternate, '日版')]) {
        final entry = catalog.summaryForDocument(id)!;
        expect(entry.series.id, target.id);
        expect(entry.publication.id, firstVolume);
        expect(entry.edition, edition);
      }
      expect(catalog.summaryForDocument(later)?.series.id, source.id);
      final note = SqliteAnnotationStore(database).forDocument(started).single;
      expect(note.id, const AnnotationId('note'));
      expect(note.publicationId, firstVolume);
      expect(note.body, 'User note');
      expect(catalog.summaryForDocument(started)?.progress?.pageIndex, 3);
    },
  );

  test('whole series merge retains every volume, shelf, and reading state', () {
    const shelf = ShelfId('shared');
    catalog.saveShelf(Shelf(id: shelf, title: 'Shared'));
    catalog.setSeriesOnShelf(shelf, source.id, true);
    catalog.setWantToRead(source.id, true);
    database.execute('''
      INSERT INTO comic_roots(id,source_id,locator,name,status)
      VALUES ('root','remote','folder','Source folder','ready');
      INSERT INTO comic_scan_rules VALUES ('root','source-rule','source');
      INSERT INTO comic_scan_items VALUES
        ('root','matched','{"target":"source","name":"pending.cbz"}'),
        ('root','other','{"target":"another-series"}'),
        ('root','invalid','invalid json');
    ''');
    catalog.saveRemark(
      LibraryRemarkTarget.series(source.id),
      'Original series remark',
    );
    const archived = DocumentId('archived-file');
    catalog.add(
      LibraryEntry(
        series: source,
        publication: Publication(
          id: const PublicationId('archived-volume'),
          seriesId: source.id,
          title: 'Archived volume',
        ),
        document: Document(
          id: archived,
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    catalog.permanentlyDeleteLibraryDocument(archived);
    expect(
      () => catalog.moveSeriesPublications(source.id, target.id, [
        firstVolume,
      ], merge: true),
      throwsStateError,
    );
    expect(catalog.summariesForSeries(source.id), hasLength(3));
    catalog.moveSeriesPublications(source.id, target.id, [
      firstVolume,
      secondVolume,
    ], merge: true);
    expect(catalog.summariesForSeries(source.id), isEmpty);
    expect(
      catalog
          .summariesForSeries(target.id)
          .map((entry) => entry.document.id)
          .toSet(),
      {started, alternate, later, existing},
    );
    expect(catalog.seriesSummaries.map((entry) => entry.series.id), [
      target.id,
    ]);
    expect(catalog.seriesOnShelf(shelf).map((series) => series.id), [
      target.id,
    ]);
    expect(catalog.wantToReadSeriesIds, {target.id});
    expect(
      database
          .select('SELECT series_id FROM comic_scan_rules')
          .single['series_id'],
      target.id.value,
    );
    expect(
      {
        for (final row in database.select(
          'SELECT locator,data FROM comic_scan_items',
        ))
          row['locator']: row['data'],
      },
      {
        'matched': '{"target":"target","name":"pending.cbz"}',
        'other': '{"target":"another-series"}',
        'invalid': 'invalid json',
      },
    );
    expect(
      catalog.remarkFor(LibraryRemarkTarget.series(source.id)),
      'Original series remark',
    );
    expect(catalog.summaryForDocument(alternate)?.isRead, isTrue);
    expect(catalog.summaryForDocument(started)?.progress?.pageIndex, 3);
    expect(
      SqliteAnnotationStore(database).forDocument(started).single.id,
      const AnnotationId('note'),
    );
  });
}
