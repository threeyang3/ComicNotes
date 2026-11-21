import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

void main() {
  test(
    'manual volume status keeps page progress and is independent by edition',
    () {
      final directory = Directory.systemTemp.createTempSync('volume-status-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/library.sqlite';
      final oldDatabase = sqlite3.open(path);
      final oldCatalog = SqliteLibraryCatalog(oldDatabase);
      final series = Series(id: const SeriesId('series'), title: 'Series');
      final publication = Publication(
        id: const PublicationId('volume'),
        seriesId: series.id,
        title: 'Volume',
      );
      const taiwan = DocumentId('taiwan');
      const japan = DocumentId('japan');
      for (final (id, edition) in [(taiwan, '台版'), (japan, '日版')]) {
        oldCatalog.add(
          LibraryEntry(
            series: series,
            publication: publication,
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: 10,
            ),
            edition: edition,
          ),
        );
      }
      final firstRead = DateTime.utc(2026, 1, 1);
      oldCatalog.updateProgress(
        DocumentProgress(
          documentId: taiwan,
          pageId: const PageId('taiwan-3'),
          pageIndex: 3,
          updatedAt: firstRead,
        ),
      );
      oldDatabase.execute('DROP TABLE document_read_overrides');
      dropCompanionSchema(oldDatabase);
      oldDatabase.userVersion = 24;
      oldCatalog.close();

      final migrated = SqliteLibraryCatalog(sqlite3.open(path));
      expect(migrated.summaryForDocument(taiwan)?.isReading, isTrue);
      expect(migrated.summaryForDocument(japan)?.isRead, isFalse);
      migrated.setDocumentRead(taiwan, true);
      final marked = migrated.summaryForDocument(taiwan)!;
      expect(marked.isRead, isTrue);
      expect(marked.progress?.pageId, const PageId('taiwan-3'));
      expect(marked.progress?.pageIndex, 3);
      expect(marked.progress?.updatedAt, firstRead);
      expect(migrated.summaryForDocument(japan)?.isRead, isFalse);
      migrated.setDocumentRead(japan, true);
      expect(migrated.summaryForDocument(japan)?.progress, isNull);
      migrated.setDocumentRead(taiwan, false);
      migrated.updateProgress(
        DocumentProgress(
          documentId: taiwan,
          pageId: const PageId('taiwan-9'),
          pageIndex: 9,
          completed: true,
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
      );
      migrated.close();

      final reopened = SqliteLibraryCatalog(sqlite3.open(path));
      addTearDown(reopened.close);
      final taiwanEntry = reopened.summaryForDocument(taiwan)!;
      final japanEntry = reopened.summaryForDocument(japan)!;
      expect(taiwanEntry.readOverride, isFalse);
      expect(taiwanEntry.isRead, isFalse);
      expect(taiwanEntry.isReading, isFalse);
      expect(taiwanEntry.progress?.pageIndex, 9);
      expect(taiwanEntry.progress?.pageId, const PageId('taiwan-9'));
      expect(taiwanEntry.progress?.completed, isTrue);
      expect(japanEntry.readOverride, isTrue);
      expect(japanEntry.isRead, isTrue);
      expect(japanEntry.progress, isNull);
    },
  );

  test('migrates, persists and clears derived chapter data per document', () {
    final directory = Directory.systemTemp.createTempSync('chapter-cache-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/library.sqlite';
    final oldDatabase = sqlite3.open(path);
    final oldCatalog = SqliteLibraryCatalog(oldDatabase);
    final series = Series(id: const SeriesId('series'), title: 'Series');
    const first = DocumentId('first');
    const second = DocumentId('second');
    for (final id in [first, second]) {
      oldCatalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId(id.value),
            seriesId: series.id,
            title: id.value,
          ),
          document: Document(id: id, format: DocumentFormat.cbz, pageCount: 30),
        ),
      );
    }
    oldDatabase.execute('''
      DROP TABLE document_shared_chapters;
      DROP TABLE document_chapter_cache;
      CREATE TABLE document_chapter_cache (
        document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
        source_version TEXT NOT NULL, chapters TEXT NOT NULL
      );
      INSERT INTO document_chapter_cache VALUES ('first','legacy-local','[["旧目录",4]]');
    ''');
    dropCompanionSchema(oldDatabase);
    oldDatabase.userVersion = 22;
    oldCatalog.close();

    final migrated = SqliteLibraryCatalog(sqlite3.open(path));
    expect(migrated.entries, hasLength(2));
    expect(migrated.chapterCache(first)?.chapters.single.title, '旧目录');
    expect(migrated.chapterCache(first)?.fingerprint, isNull);
    expect(migrated.exportChapterDirectories(), isEmpty);
    final chapters = DocumentChapterCacheEntry(
      sourceVersion: 'file-a',
      chapters: const [
        (title: '第一話', pageIndex: 3),
        (title: '第二話', pageIndex: 21),
      ],
    );
    migrated.saveChapterCache(first, chapters);
    migrated.saveChapterCache(
      second,
      DocumentChapterCacheEntry(sourceVersion: 'file-b', chapters: const []),
    );
    migrated.close();

    final reopened = SqliteLibraryCatalog(sqlite3.open(path));
    addTearDown(reopened.close);
    expect(reopened.chapterCache(first)?.sourceVersion, 'file-a');
    expect(reopened.chapterCache(first)?.chapters, chapters.chapters);
    expect(reopened.chapterCache(second)?.chapters, isEmpty);
    reopened.saveChapterCache(
      first,
      DocumentChapterCacheEntry(
        sourceVersion: 'file-a-new',
        chapters: const [],
      ),
    );
    expect(reopened.chapterCache(first)?.sourceVersion, 'file-a-new');
    expect(reopened.chapterCache(first)?.chapters, isEmpty);
    reopened.permanentlyDeleteLibraryDocument(first);
    expect(reopened.chapterCache(first), isNull);
    reopened.saveChapterCache(first, chapters);
    expect(reopened.chapterCache(first), isNull);
    expect(reopened.chapterCache(second)?.sourceVersion, 'file-b');
  });

  test('shares only verified directories and keeps local source stamps', () {
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(catalog.close);
    const id = DocumentId('volume');
    const series = SeriesId('series');
    final fingerprint = 'a' * 64;
    catalog.add(
      LibraryEntry(
        series: Series(id: series, title: 'Series'),
        publication: Publication(
          id: const PublicationId('book'),
          seriesId: series,
          title: 'Book',
        ),
        document: Document(
          id: id,
          format: DocumentFormat.cbz,
          pageCount: 10,
          fingerprint: fingerprint,
        ),
      ),
    );
    LibraryChapterDirectory peer(String fingerprint, int pageIndex) =>
        LibraryChapterDirectory(
          documentId: id,
          format: DocumentFormat.cbz,
          fingerprint: fingerprint,
          pageCount: 10,
          updatedAt: DateTime.now().toUtc().add(const Duration(seconds: 1)),
          chapters: [(title: '同步目录', pageIndex: pageIndex)],
        );
    expect(
      catalog.mergeChapterDirectories([
        peer('b' * 64, 3),
        peer(fingerprint, 10),
      ]),
      0,
    );
    expect(catalog.chapterCache(id), isNull);
    expect(catalog.mergeChapterDirectories([peer(fingerprint, 3)]), 1);
    expect(catalog.chapterCache(id)?.sourceVersion, isEmpty);
    expect(catalog.chapterCache(id)?.chapters.single.title, '同步目录');

    // A first read on the receiving device has no adjacent sidecar. Its empty
    // result can be locally valid without removing the peer's directory.
    catalog.saveChapterCache(
      id,
      DocumentChapterCacheEntry(
        sourceVersion: '/this-device/private/volume.cbz',
        fingerprint: fingerprint,
        pageCount: 10,
        chapters: const [],
      ),
    );
    expect(catalog.chapterCache(id)?.chapters, isEmpty);
    expect(
      catalog.chapterCache(id, offline: true)?.chapters.single.title,
      '同步目录',
    );
    expect(
      catalog.exportChapterDirectories().single.chapters.single.title,
      '同步目录',
    );

    catalog.saveChapterCache(
      id,
      DocumentChapterCacheEntry(
        sourceVersion: '/this-device/private/volume.cbz',
        fingerprint: fingerprint,
        pageCount: 10,
        chapters: const [(title: '本机更新', pageIndex: 4)],
      ),
    );
    expect(
      catalog.exportChapterDirectories().single.chapters.single.title,
      '本机更新',
    );
    expect(
      catalog.exportChapterDirectories().single.toJson().toString(),
      isNot(contains('/this-device')),
    );
    catalog.permanentlyDeleteLibraryDocument(id);
    expect(catalog.exportChapterDirectories(), isEmpty);
    expect(catalog.mergeChapterDirectories([peer(fingerprint, 3)]), 0);
    expect(catalog.chapterCache(id), isNull);
  });

  test('reports first series import only after the outer write commits', () {
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(catalog.close);
    final imported = <SeriesId>[];
    catalog.onNewSeriesImported = (series) {
      imported.add(series.id);
    };

    void register(
      String filename,
      SeriesId seriesId, {
      bool notifyNewSeries = true,
    }) {
      final document = Document(
        id: DocumentId(filename),
        format: DocumentFormat.cbz,
        pageCount: 0,
      );
      catalog.importRemote(
        RemoteImport(
          document: document,
          replica: DocumentReplica(
            id: DocumentReplicaId(filename),
            documentId: document.id,
            sourceId: const SourceId('remote'),
            locator: SourceLocator(filename),
            kind: DocumentReplicaKind.remote,
          ),
          pages: const [],
          title: filename,
          deferred: true,
          newSeriesId: seriesId,
          newSeriesTitle: seriesId.value,
          notifyNewSeries: notifyNewSeries,
        ),
        beforeCommit: () {},
      );
    }

    const remote = SeriesId('remote');
    expect(() {
      catalog.commitOrganizationChanges(() {
        register('rolled-back.cbz', remote);
        expect(imported, isEmpty);
        throw StateError('rollback');
      });
    }, throwsStateError);
    expect(catalog.findSeries(remote), isNull);
    expect(imported, isEmpty);

    catalog.commitOrganizationChanges(() {
      register('first.cbz', remote);
      register('second.cbz', remote);
      expect(imported, isEmpty);
    });
    register('first.cbz', remote);
    register('scanned.cbz', const SeriesId('scanner'), notifyNewSeries: false);
    expect(imported, [remote]);

    final local = Series(id: const SeriesId('local'), title: 'Local');
    for (final name in ['local-first', 'local-second']) {
      catalog.add(
        LibraryEntry(
          series: local,
          publication: Publication(
            id: PublicationId(name),
            seriesId: local.id,
            title: name,
          ),
          document: Document(
            id: DocumentId(name),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
    }
    expect(imported, [remote, local.id]);
  });

  test(
    'batch editions commit once and roll back if a selected file is gone',
    () {
      final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(catalog.close);
      final series = Series(id: const SeriesId('series'), title: 'Series');
      const first = DocumentId('first');
      const second = DocumentId('second');
      for (final id in [first, second]) {
        catalog.add(
          LibraryEntry(
            series: series,
            publication: Publication(
              id: PublicationId(id.value),
              seriesId: series.id,
              title: id.value,
            ),
            document: Document(
              id: id,
              format: DocumentFormat.cbz,
              pageCount: 1,
            ),
          ),
        );
      }
      var notifications = 0;
      final changes = catalog.organizationChanges.listen(
        (_) => notifications++,
      );
      addTearDown(changes.cancel);

      expect(
        () => catalog.saveDocumentEditions([
          first,
          const DocumentId('removed'),
        ], '连载版'),
        throwsStateError,
      );
      expect(
        catalog.entries.map((entry) => entry.edition),
        everyElement(isNull),
      );
      expect(notifications, 0);

      catalog.saveDocumentEditions([first, second, first], '民间版');
      expect(
        catalog.entries.map((entry) => entry.edition),
        everyElement('民间版'),
      );
      expect(catalog.entries.every((entry) => entry.editionIsManual), isTrue);
      expect(notifications, 1);
    },
  );

  test(
    'manual want to read survives reopening without changing library data',
    () {
      final directory = Directory.systemTemp.createTempSync('want-to-read-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final path = '${directory.path}/library.sqlite';
      var database = sqlite3.open(path);
      var catalog = SqliteLibraryCatalog(database);
      final series = Series(id: const SeriesId('selected'), title: 'Selected');
      const documentId = DocumentId('document');
      const pageId = PageId('stable-page');
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('publication'),
            seriesId: series.id,
            title: 'Volume 1',
          ),
          document: Document(
            id: documentId,
            format: DocumentFormat.cbz,
            pageCount: 1,
            pages: const [
              DocumentPage(
                id: pageId,
                pageIndex: 0,
                sourceName: '001.jpg',
                locator: SourcePageLocator(
                  entryName: '001.jpg',
                  entryOccurrence: 0,
                  archiveOrder: 0,
                  uncompressedSize: 8,
                  crc32: 7,
                ),
              ),
            ],
          ),
        ),
      );
      SqliteAnnotationStore(database).save(
        Annotation(
          id: 'note',
          documentId: documentId,
          pageId: pageId,
          kind: AnnotationKind.pageNote,
          body: 'Keep this note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      expect(catalog.wantToReadSeriesIds, isEmpty);
      catalog.setWantToRead(const SeriesId('missing'), true);
      expect(catalog.wantToReadSeriesIds, isEmpty);
      expect(database.select('SELECT id FROM series'), hasLength(1));
      catalog.setWantToRead(series.id, true);
      catalog.setWantToRead(series.id, true);
      expect(catalog.wantToReadSeriesIds, {series.id});
      expect(() => catalog.wantToReadSeriesIds.clear(), throwsUnsupportedError);

      const shelfId = ShelfId('ordinary');
      catalog.saveShelf(Shelf(id: shelfId, title: 'Ordinary shelf'));
      catalog.setSeriesShelves(series.id, {shelfId});
      catalog.setSeriesShelves(series.id, {});
      catalog.setDocumentShelves(documentId, {shelfId});
      catalog.deleteShelf(shelfId);
      catalog.updateProgress(
        DocumentProgress(
          documentId: documentId,
          pageId: pageId,
          pageIndex: 0,
          completed: true,
          updatedAt: DateTime.utc(2026),
        ),
      );
      catalog.close();

      database = sqlite3.open(path);
      catalog = SqliteLibraryCatalog(database);
      expect(catalog.wantToReadSeriesIds, {series.id});
      expect(catalog.entries.single.document.id, documentId);
      expect(catalog.pagesForDocument(documentId).single.id, pageId);
      expect(catalog.entries.single.progress?.pageId, pageId);
      expect(catalog.entries.single.progress?.completed, isTrue);
      expect(
        SqliteAnnotationStore(database).forDocument(documentId).single.body,
        'Keep this note',
      );
      catalog.setWantToRead(series.id, false);
      catalog.setWantToRead(series.id, false);
      expect(catalog.wantToReadSeriesIds, isEmpty);
      catalog.close();

      catalog = SqliteLibraryCatalog(sqlite3.open(path));
      expect(catalog.wantToReadSeriesIds, isEmpty);
      expect(catalog.entries.single.progress?.completed, isTrue);
      catalog.close();
    },
  );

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
    final writesBefore = database
        .select('SELECT total_changes() AS n')
        .single['n'];
    catalog.saveDocumentPages(
      document.id,
      catalog.pagesForDocument(document.id),
    );
    expect(
      database.select('SELECT total_changes() AS n').single['n'],
      writesBefore,
      reason: 'Opening unchanged pages must not rewrite the page map',
    );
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
    database.execute('''CREATE TRIGGER fail_initial_shelf_member
      BEFORE INSERT ON shelf_series
      BEGIN SELECT RAISE(ABORT, 'shelf membership failed'); END''');
    expect(
      () => catalog.saveShelf(shelf, initialSeries: series.id),
      throwsA(isA<SqliteException>()),
    );
    expect(catalog.shelves, isEmpty);
    database.execute('DROP TRIGGER fail_initial_shelf_member');
    catalog.saveShelf(shelf, initialSeries: series.id);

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
    'series observer opened during a write sees the committed shelf revision',
    () async {
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final shelf = Shelf(id: const ShelfId('shelf'), title: 'Favorites');
      database.execute('BEGIN');
      catalog.saveShelf(shelf);
      var notifications = 0;
      final observer = catalog.observeSeriesChanges(
        const SeriesId('series'),
        () => notifications++,
      );
      addTearDown(observer.dispose);
      final stagedRevision = observer.shelvesRevision;
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 0);

      database.execute('ROLLBACK');
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 1);
      expect(observer.shelvesRevision, isNot(stagedRevision));
      expect(catalog.shelves, isEmpty);

      catalog.saveShelf(shelf);
      await Future<void>.delayed(Duration.zero);
      expect(notifications, 2);
      expect(observer.shelvesRevision, stagedRevision);
      expect(catalog.shelves.single.id, shelf.id);
    },
  );

  test('adding a replica preserves document identity and page mappings', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    final series = Series(
      id: const SeriesId('series-replicas'),
      title: 'Replicas',
    );
    final publication = Publication(
      id: const PublicationId('publication-replicas'),
      seriesId: series.id,
      title: 'Volume 1',
    );
    const documentId = DocumentId('document-replicas');
    const pageId = PageId('page-replicas');
    const pages = [
      DocumentPage(
        id: pageId,
        pageIndex: 0,
        sourceName: '001.jpg',
        locator: SourcePageLocator(
          entryName: '001.jpg',
          entryOccurrence: 0,
          archiveOrder: 0,
          uncompressedSize: 8,
          crc32: 7,
        ),
      ),
    ];
    final document = Document(
      id: documentId,
      format: DocumentFormat.cbz,
      pageCount: 1,
      fingerprint: 'archive-fingerprint',
      pages: pages,
    );
    final progress = DocumentProgress(
      documentId: documentId,
      pageId: pageId,
      pageIndex: 0,
      updatedAt: DateTime.utc(2026),
    );
    final annotations = SqliteAnnotationStore(database);
    annotations.save(
      Annotation(
        id: 'annotation-replicas',
        documentId: documentId,
        pageId: pageId,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: 'Keep this anchor',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
    catalog.add(
      LibraryEntry(
        series: series,
        publication: publication,
        document: document,
        documentPages: pages,
        progress: progress,
        replica: DocumentReplica(
          id: const DocumentReplicaId('replica-primary'),
          documentId: documentId,
          sourceId: const SourceId('local'),
          location: '/books/volume-1.cbz',
          kind: DocumentReplicaKind.managedLocal,
        ),
      ),
    );
    catalog.add(
      LibraryEntry(
        series: series,
        publication: publication,
        document: Document(
          id: documentId,
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('replica-copy'),
          documentId: documentId,
          sourceId: const SourceId('local-copy'),
          location: '/offline/volume-1.cbz',
          kind: DocumentReplicaKind.local,
        ),
      ),
    );

    final entry = catalog.entries.single;
    expect(entry.document.id, documentId);
    expect(entry.document.fingerprint, 'archive-fingerprint');
    expect(catalog.pagesForDocument(documentId).single.id, pageId);
    expect(entry.progress?.pageId, pageId);
    expect(annotations.forDocument(documentId).single.pageId, pageId);
    expect(
      database
          .select('SELECT COUNT(*) AS n FROM document_replicas')
          .single['n'],
      2,
    );
    catalog.close();
  });

  test(
    'reopening the catalog preserves document and page identities',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'comicnotes-catalog-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/catalog.sqlite';
      const documentId = DocumentId('document-reopened');
      const pageId = PageId('page-reopened');
      const locator = SourcePageLocator(
        entryName: '001.jpg',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 32,
        crc32: 19,
      );
      final firstDatabase = sqlite3.open(path);
      final firstCatalog = SqliteLibraryCatalog(firstDatabase);
      final series = Series(
        id: const SeriesId('series-reopened'),
        title: 'Reopened',
      );
      final publication = Publication(
        id: const PublicationId('publication-reopened'),
        seriesId: series.id,
        title: 'Volume 1',
      );
      final document = Document(
        id: documentId,
        format: DocumentFormat.cbz,
        pageCount: 1,
        fingerprint: 'persisted-fingerprint',
        pages: const [
          DocumentPage(
            id: pageId,
            pageIndex: 0,
            sourceName: '001.jpg',
            locator: locator,
          ),
        ],
      );
      firstCatalog.add(
        LibraryEntry(
          series: series,
          publication: publication,
          document: document,
          replica: DocumentReplica(
            id: const DocumentReplicaId('replica-before-move'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            location: '/before/move.cbz',
            kind: DocumentReplicaKind.managedLocal,
          ),
        ),
      );
      firstCatalog.updateProgress(
        DocumentProgress(
          documentId: documentId,
          pageId: pageId,
          pageIndex: 0,
          updatedAt: DateTime.utc(2026),
        ),
      );
      firstCatalog.close();

      final reopened = SqliteLibraryCatalog(sqlite3.open(path));
      final entry = reopened.entries.single;
      expect(entry.document.id, documentId);
      expect(entry.document.fingerprint, 'persisted-fingerprint');
      expect(entry.replica?.location, '/before/move.cbz');
      expect(reopened.pagesForDocument(documentId).single.id, pageId);
      expect(reopened.pagesForDocument(documentId).single.locator, isNotNull);
      expect(entry.progress?.pageId, pageId);
      reopened.add(
        LibraryEntry(
          series: entry.series,
          publication: entry.publication,
          document: entry.document,
          documentPages: reopened.pagesForDocument(documentId),
          progress: entry.progress,
          replica: DocumentReplica(
            id: const DocumentReplicaId('replica-after-move'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            location: '/after/move.cbz',
            kind: DocumentReplicaKind.managedLocal,
          ),
        ),
      );
      expect(reopened.entries.single.document.id, documentId);
      expect(reopened.pagesForDocument(documentId).single.id, pageId);
      expect(reopened.entries.single.progress?.pageId, pageId);
      expect(
        reopened.entries.single.document.fingerprint,
        'persisted-fingerprint',
      );
      reopened.close();
    },
  );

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
