import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

void main() {
  test('v45 preserves old ID-only deletions outside the account scope', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE account_annotation_deletions');
    db.execute(
      "INSERT INTO annotation_deletions(annotation_id) VALUES ('old')",
    );
    db.userVersion = 44;
    migrateComicNotesDatabase(db);
    final notes = SqliteAnnotationStore(db);
    // An account peer cannot supply retroactive ownership for an ID that
    // could have been permanently deleted while this device was private.
    const old = AnnotationId('old');
    notes.mergePermanentDeletions([old], accountDocuments: {old: 'book'});
    expect(notes.permanentDeletions(), {const AnnotationId('old')});
    expect(
      notes.accountDeletions(documents: {'book'}, publications: {}, series: {}),
      isEmpty,
    );
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'deleting while private stays off account sync after becoming public',
    () {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      var visible = false;
      final store = SqliteAnnotationStore(db, isSeriesPublic: (_) => visible);
      const series = SeriesId('series');
      const publication = PublicationId('publication');
      const doc = DocumentId('book');
      catalog.add(
        LibraryEntry(
          series: Series(id: series, title: 'Test'),
          publication: const Publication(
            id: publication,
            seriesId: series,
            title: 'Vol',
          ),
          document: Document(id: doc, format: DocumentFormat.cbz, pageCount: 1),
        ),
      );
      void save(String id) {
        store.save(
          Annotation(
            id: id,
            documentId: doc,
            pageId: 'page',
            pageIndex: 0,
            kind: AnnotationKind.bookmark,
            body: '',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
        );
      }

      save('hidden');
      const hidden = AnnotationId('hidden');
      expect(
        store.mergePermanentDeletions(
          [hidden],
          accountDocuments: {hidden: 'book'},
        ),
        0,
      );
      expect(store.noteForSync(hidden), isNotNull);
      store.delete(hidden);
      visible = true;
      save('public');
      const published = AnnotationId('public');
      expect(
        store.mergePermanentDeletions(
          [published],
          accountDocuments: {published: 'other'},
        ),
        0,
      );
      expect(store.noteForSync(published), isNotNull);
      store.delete(published);
      final reopened = SqliteAnnotationStore(db);
      expect(reopened.permanentDeletions(), hasLength(2));
      expect(
        reopened.accountDeletions(
          documents: {'book'},
          publications: {'publication'},
          series: {'series'},
        ),
        {const AnnotationId('public'): 'book'},
      );
    },
  );

  test('v44 indexes replica lookup for an existing library', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('DROP INDEX document_replicas_by_document');
    db.userVersion = 43;

    migrateComicNotesDatabase(db);

    final plan = db.select(
      'EXPLAIN QUERY PLAN SELECT id FROM document_replicas WHERE document_id=?',
      ['volume'],
    );
    expect(
      plan.map((row) => row['detail']).join(' '),
      contains('USING INDEX document_replicas_by_document'),
    );
    expect(db.userVersion, comicNotesSchemaVersion);
  });

  test('v43 indexes existing series memberships without rewriting shelves', () {
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    const id = SeriesId('shelved');
    const volume = PublicationId('volume');
    const file = DocumentId('file');
    final shelf = Shelf(id: const ShelfId('shelf'), title: 'Favorites');
    catalog.add(
      LibraryEntry(
        series: Series(id: id, title: 'Series'),
        publication: const Publication(
          id: volume,
          seriesId: id,
          title: 'Volume',
        ),
        document: Document(id: file, format: DocumentFormat.cbz, pageCount: 1),
      ),
    );
    catalog.saveShelf(shelf, initialSeries: id);
    final fileOnly = Shelf(id: const ShelfId('file-only'), title: 'File only');
    catalog.saveShelf(fileOnly);
    catalog.setDocumentOnShelf(fileOnly.id, file, true);
    catalog.setShelfExclusion(shelf.id, file, true);
    for (final table in ['shelves', 'shelf_series']) {
      for (final operation in ['insert', 'delete', 'update']) {
        db.execute('DROP TRIGGER shelf_browse_${operation}_$table');
      }
    }
    db.execute('DROP TABLE shelf_browse_revision');
    db.execute('DROP INDEX shelf_series_by_series');
    db.userVersion = 42;

    migrateComicNotesDatabase(db);

    expect(db.userVersion, comicNotesSchemaVersion);
    expect(catalog.shelfIdsForSeries(id), {shelf.id});
    expect(catalog.shelfIdsForSeries(const SeriesId('absent')), isEmpty);
    expect(catalog.shelves.map((shelf) => shelf.title), [
      'Favorites',
      'File only',
    ]);
    expect(catalog.documentsOnShelf(fileOnly.id), {file});
    expect(catalog.excludedFromShelf(shelf.id), {file});
    final plan = db.select(
      'EXPLAIN QUERY PLAN SELECT shelf_id FROM shelf_series WHERE series_id=?',
      [id.value],
    );
    expect(
      plan.map((row) => row['detail']).join(),
      contains('shelf_series_by_series'),
    );
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('upgrading v39 retains personal rows and adds the recovery schema', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final words = SqliteVocabularyStore(db);
    final old = words.add(
      term: '帰ろう',
      context: '帰ろう。',
      documentId: 'comic',
      pageId: 'page',
      pageIndex: 0,
      notes: '用户手写',
      translation: '回去吧',
    );
    for (final name in [
      'personal_data_state',
      'personal_data_bootstrap',
      'personal_data_versions',
      'personal_data_local_only',
      'personal_data_pause',
    ]) {
      db.execute('DROP TABLE $name');
    }
    db.execute('ALTER TABLE reading_vocabulary DROP COLUMN page_digest');
    db.userVersion = 39;
    final before = Map<String, Object?>.from(
      db.select('SELECT * FROM reading_vocabulary').single,
    );
    migrateComicNotesDatabase(db);
    migrateComicNotesDatabase(db);
    final after = db.select('SELECT * FROM reading_vocabulary').single;
    expect({for (final key in before.keys) key: after[key]}, before);
    expect(after['page_digest'], isNull);
    expect(words.get(old.id)!.notes, '用户手写');
    expect(db.select('SELECT * FROM personal_data_versions'), isEmpty);
    expect(db.select('SELECT * FROM personal_data_state'), isEmpty);
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      () =>
          db.execute('UPDATE reading_vocabulary SET page_digest=?', ['x' * 64]),
      throwsA(isA<SqliteException>()),
    );
  });

  test('v41 upgrades an existing journal without touching its records', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqlitePersonalDataStore(db);
    addTearDown(store.dispose);
    SqliteVocabularyStore(db, personalData: store).add(term: 'ページ');
    final versions = store.allVersions().map((value) => value.key).toList();
    db.execute('DROP TABLE reading_time_pending_sync');
    db.userVersion = 40;

    migrateComicNotesDatabase(db);

    expect(db.userVersion, comicNotesSchemaVersion);
    expect(store.allVersions().map((value) => value.key), versions);
    expect(store.hasPendingReadingTime, isFalse);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('v35 retains default paths for downloads created before v35', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('ALTER TABLE offline_operations DROP COLUMN location_id');
    db.userVersion = 34;
    db.execute('''INSERT INTO documents
      (id,format,page_count,fingerprint,created_at,updated_at)
      VALUES ('book','cbz',1,'fingerprint','2026-11-16','2026-11-16')''');
    db.execute('''INSERT INTO offline_operations
      (id,document_id,source_replica_id,source_id,fingerprint,page_map,size,
       phase,written,digest,owns_stage,owns_final,updated_at)
      VALUES ('installed','book','remote','cloud','fingerprint','[]',100,
              'completed',100,'digest',0,1,'2026-11-16')''');

    migrateComicNotesDatabase(db);
    migrateComicNotesDatabase(db);

    final saved = SqliteOfflineStore(db).latest(const DocumentId('book'))!;
    expect(db.userVersion, comicNotesSchemaVersion);
    expect(saved.locationId, isNull);
    expect(saved.phase, OfflinePhase.completed);
    expect(saved.ownsFinal, isTrue);
    expect(saved.target, 'objects/installed.cbz');
    expect(saved.digest, 'digest');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'v29 adds empty activity tables without changing library or annotations',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      const seriesId = SeriesId('existing-series');
      const documentId = DocumentId('existing-document');
      catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: '原有系列'),
          publication: const Publication(
            id: PublicationId('existing-volume'),
            seriesId: seriesId,
            title: '原有卷册',
          ),
          document: Document(
            id: documentId,
            format: DocumentFormat.cbz,
            pageCount: 2,
          ),
        ),
      );
      catalog.updateProgress(
        DocumentProgress(
          documentId: documentId,
          pageIndex: 1,
          completed: true,
          updatedAt: DateTime.utc(2026),
        ),
      );
      SqliteAnnotationStore(db).save(
        Annotation(
          id: 'retained-note',
          documentId: documentId,
          pageId: const PageId('page'),
          kind: AnnotationKind.pageNote,
          body: '保留批注',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      const newTables = [
        'reading_time_sessions',
        'personal_reviews',
        'personal_review_links',
        'personal_review_sources',
      ];
      for (final table in newTables) {
        db.execute('DROP TABLE $table');
      }
      dropCompanionSchema(db);
      db.userVersion = 28;
      final before = {
        for (final table in db.select(
          "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
        ))
          table['name'] as String: db
              .select('SELECT * FROM ${table['name']} ORDER BY rowid')
              .map((row) => Map<String, Object?>.from(row))
              .toList(),
      };
      migrateComicNotesDatabase(db);
      migrateComicNotesDatabase(db);
      expect(db.userVersion, comicNotesSchemaVersion);
      for (final table in before.entries) {
        expect(
          db
              .select('SELECT * FROM ${table.key} ORDER BY rowid')
              .map(
                (row) => {
                  for (final key in table.value.first.keys) key: row[key],
                },
              )
              .toList(),
          table.value,
          reason: table.key,
        );
      }
      for (final table in newTables) {
        expect(db.select('SELECT * FROM $table'), isEmpty);
      }
      expect(catalog.entries.single.progress!.completed, isTrue);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'v26 preserves old accounts and binds unique local Quark login keys',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      db.execute('DROP INDEX source_accounts_quark_login_key');
      db.execute('ALTER TABLE source_accounts DROP COLUMN quark_pin_verifier');
      db.execute('ALTER TABLE source_accounts DROP COLUMN quark_login_key');
      dropCompanionSchema(db);
      db.userVersion = 25;
      final now = DateTime.utc(2026).toIso8601String();
      for (final id in ['first', 'second']) {
        db.execute(
          'INSERT INTO source_accounts VALUES (?,?,?,?,?,?,?,?,?,?,?)',
          [
            id,
            'quark',
            'local:$id',
            quarkLocalAuthProfileId,
            'Nickname',
            'credential-$id',
            'configured',
            1,
            4,
            now,
            now,
          ],
        );
      }

      final store = SqliteSourceAccountStore(db);
      expect(db.userVersion, comicNotesSchemaVersion);
      final [first, second] = store.all();
      expect(first.credentialRef, 'credential-first');
      expect(first.generation, 4);
      expect(first.lifecycle, SourceLifecycle.configured);
      expect(first.quarkLoginKey, isNull);
      expect(second.quarkLoginKey, isNull);

      final key = 'a' * 64;
      store.save(first.change(quarkLoginKey: key));
      store.save(
        first.change(lifecycle: SourceLifecycle.disconnected, enabled: false),
      );
      final enrolled = store.all().first;
      expect(enrolled.quarkLoginKey, key);
      expect(enrolled.lifecycle, SourceLifecycle.disconnected);
      expect(
        () => store.save(enrolled.change(quarkLoginKey: 'b' * 64)),
        throwsA(
          isA<AccountException>().having(
            (error) => error.problem,
            'problem',
            AccountProblem.accountMismatch,
          ),
        ),
      );
      expect(
        () => store.save(second.change(quarkLoginKey: key)),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => store.save(second.change(quarkLoginKey: '123456')),
        throwsA(isA<SqliteException>()),
      );
      expect(store.all().map((row) => row.quarkLoginKey), [key, null]);
    },
  );

  test('v27 keeps existing Quark enrollment and upgrades its PIN verifier', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final initial = SqliteSourceAccountStore(db);
    final now = DateTime.utc(2026);
    SourceAccount account(String id, {String? key, bool portableUid = false}) =>
        SourceAccount(
          id: SourceId(id),
          provider: 'quark',
          accountId: portableUid ? 'uid-sha256:${'a' * 64}' : 'local:$id',
          authProfileId: portableUid
              ? quarkVerifiedAuthProfileId
              : quarkLocalAuthProfileId,
          displayName: 'Nickname',
          credentialRef: 'credential-$id',
          quarkLoginKey: key,
          createdAt: now,
          updatedAt: now,
        );
    final old = account('legacy', key: 'a' * 64);
    initial.save(old);
    initial.save(account('unbound'));
    initial.save(account('verified', portableUid: true));
    db.execute('ALTER TABLE source_accounts DROP COLUMN quark_pin_verifier');
    dropCompanionSchema(db);
    db.userVersion = 26;

    final store = SqliteSourceAccountStore(db);
    expect(db.userVersion, comicNotesSchemaVersion);
    final [legacy, unbound, verified] = store.all();
    expect(legacy.quarkLoginKey, old.quarkLoginKey);
    expect(legacy.quarkPinVerifier, quarkLegacyPinVerifier);
    expect(unbound.quarkPinVerifier, isNull);
    expect(verified.quarkPinVerifier, isNull);
    final verifier = 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}';
    expect(isPortableQuarkPinVerifier(verifier), isTrue);
    expect(isPortableQuarkPinVerifier(quarkLegacyPinVerifier), isFalse);
    expect(isPortableQuarkPinVerifier('$verifier\n'), isFalse);
    expect(
      () => store.save(verified.change(quarkPinVerifier: verifier)),
      throwsA(isA<SqliteException>()),
    );
    expect(
      () =>
          store.save(unbound.change(quarkPinVerifier: verifier.toUpperCase())),
      throwsA(isA<SqliteException>()),
    );
    store.save(unbound.change(quarkPinVerifier: quarkLegacyPinVerifier));
    expect(store.all()[1].quarkPinVerifier, quarkLegacyPinVerifier);
    store.save(legacy.change(quarkPinVerifier: verifier));
    store.save(old.change(lifecycle: SourceLifecycle.disconnected));
    final enrolled = store.all().first;
    expect(enrolled.lifecycle, SourceLifecycle.disconnected);
    expect(enrolled.quarkPinVerifier, verifier);
    for (final replacement in [
      quarkLegacyPinVerifier,
      'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
    ]) {
      expect(
        () => store.save(enrolled.change(quarkPinVerifier: replacement)),
        throwsA(isA<AccountException>()),
      );
    }
    expect(store.all().first.quarkPinVerifier, verifier);
  });

  test('v18 adds an empty Wikipedia reference table for existing works', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE series_wikipedia_publication');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version = 18');
    db.execute(
      "INSERT INTO series (id, title, created_at, updated_at) VALUES ('s', 'Series', 'now', 'now')",
    );

    migrateComicNotesDatabase(db);

    expect(db.select('SELECT * FROM series_wikipedia_publication'), isEmpty);
    expect(
      db.select("SELECT title FROM series WHERE id = 's'").single['title'],
      'Series',
    );
    db.execute("INSERT INTO series_wikipedia_publication VALUES ('s', '{}')");
    db.execute("DELETE FROM series WHERE id = 's'");
    expect(db.select('SELECT * FROM series_wikipedia_publication'), isEmpty);
  });

  test(
    'v14 migration keeps the scan report and starts with no download intent',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      db.execute('DROP TABLE download_queue_items');
      dropCompanionSchema(db);
      db.execute('PRAGMA user_version = 14');
      db.execute(
        "INSERT INTO comic_roots VALUES ('root','source','folder','Folder','扫描完成','2026-10-01')",
      );
      db.execute('INSERT INTO comic_scan_reports VALUES (?, ?)', [
        'root',
        '{"outcome":"complete"}',
      ]);

      migrateComicNotesDatabase(db);

      expect(db.select('SELECT * FROM download_queue_items'), isEmpty);
      expect(
        db.select('SELECT data FROM comic_scan_reports').single['data'],
        '{"outcome":"complete"}',
      );
      expect(
        db.select('PRAGMA user_version').single['user_version'],
        comicNotesSchemaVersion,
      );
    },
  );

  test('v13 migration keeps discovery data and leaves scan baseline unknown', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE download_queue_items');
    db.execute('DROP TABLE comic_scan_reports');
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version = 13');
    db.execute(
      "INSERT INTO comic_roots VALUES ('root','source','folder','Folder','扫描完成','2026-10-01')",
    );
    db.execute('INSERT INTO comic_scan_items VALUES (?, ?, ?)', [
      'root',
      'file',
      '{"locator":"file","status":"excluded"}',
    ]);

    migrateComicNotesDatabase(db);

    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    expect(db.select('SELECT id, updated_at FROM comic_roots').single, {
      'id': 'root',
      'updated_at': '2026-10-01',
    });
    expect(
      db.select('SELECT data FROM comic_scan_items').single['data'],
      '{"locator":"file","status":"excluded"}',
    );
    expect(db.select('SELECT * FROM comic_scan_reports'), isEmpty);
  });

  test(
    'v11 migration starts with an empty want to read list and retains rows',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      const seriesId = SeriesId('series');
      const documentId = DocumentId('document');
      const pageId = PageId('stable-page');
      catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: 'Existing series'),
          publication: Publication(
            id: const PublicationId('publication'),
            seriesId: seriesId,
            title: 'Volume 1',
          ),
          document: Document(
            id: documentId,
            format: DocumentFormat.cbz,
            pageCount: 1,
            fingerprint: 'stable-fingerprint',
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
      catalog.updateProgress(
        DocumentProgress(
          documentId: documentId,
          pageId: pageId,
          pageIndex: 0,
          completed: true,
          updatedAt: DateTime.utc(2026),
        ),
      );
      catalog.saveDocumentEdition(documentId, '台版');
      const shelfId = ShelfId('ordinary');
      catalog.saveShelf(Shelf(id: shelfId, title: 'Existing shelf'));
      catalog.setSeriesOnShelf(shelfId, seriesId, true);
      catalog.setDocumentOnShelf(shelfId, documentId, true);
      catalog.setShelfExclusion(shelfId, documentId, true);
      SqliteAnnotationStore(db).save(
        Annotation(
          id: 'note',
          documentId: documentId,
          pageId: pageId,
          kind: AnnotationKind.pageNote,
          body: 'Existing note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      db.execute('DROP TABLE want_to_read_series');
      db.execute('DROP TABLE download_queue_items');
      db.execute('DROP TABLE comic_scan_reports');
      dropCompanionSchema(db);
      db.execute('PRAGMA user_version = 11');
      final before = {
        for (final table in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
        ))
          table['name'] as String: db
              .select('SELECT * FROM ${table['name']} ORDER BY rowid')
              .map((row) => Map<String, Object?>.from(row))
              .toList(),
      };

      migrateComicNotesDatabase(db);
      migrateComicNotesDatabase(db);

      expect(db.userVersion, comicNotesSchemaVersion);
      expect(catalog.wantToReadSeriesIds, isEmpty);
      for (final table in before.entries) {
        expect(
          db
              .select('SELECT * FROM ${table.key} ORDER BY rowid')
              .map(
                (row) => {
                  for (final key in table.value.first.keys) key: row[key],
                },
              )
              .toList(),
          table.value,
          reason: 'Migration must retain all rows in ${table.key}',
        );
      }
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      catalog.setWantToRead(seriesId, true);
      expect(catalog.wantToReadSeriesIds, {seriesId});
    },
  );

  test('migrates schema version 1 to documents and replicas', () {
    final db = sqlite3.openInMemory();
    db.execute('''CREATE TABLE series (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT, cover_uri TEXT, description TEXT
    )''');
    db.execute('''CREATE TABLE publications (
      id TEXT PRIMARY KEY, series_id TEXT NOT NULL, title TEXT NOT NULL, format TEXT NOT NULL,
      page_count INTEGER NOT NULL, imported_at TEXT NOT NULL, file_path TEXT
    )''');
    db.execute('''CREATE TABLE reading_progress (
      publication_id TEXT PRIMARY KEY, page_index INTEGER NOT NULL, updated_at TEXT NOT NULL
    )''');
    db.execute('''CREATE TABLE annotations (
      id TEXT PRIMARY KEY, publication_id TEXT NOT NULL, page_index INTEGER NOT NULL,
      kind TEXT NOT NULL, body TEXT NOT NULL, region_left REAL, region_top REAL,
      region_right REAL, region_bottom REAL, tags_json TEXT NOT NULL,
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    )''');
    db.execute("INSERT INTO series VALUES ('s', 'Series', NULL, NULL, NULL)");
    db.execute(
      "INSERT INTO publications VALUES ('p', 's', 'Vol 1', 'cbz', 10, '2026-01-01T00:00:00Z', '/library/vol.cbz')",
    );
    db.execute(
      "INSERT INTO reading_progress VALUES ('p', 4, '2026-01-02T00:00:00Z')",
    );
    db.execute(
      "INSERT INTO annotations VALUES ('a', 'p', 4, 'pageNote', 'note', NULL, NULL, NULL, NULL, '[]', '2026-01-02T00:00:00Z', '2026-01-02T00:00:00Z')",
    );
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version = 1');

    migrateComicNotesDatabase(db);

    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    expect(db.select('SELECT id, format, page_count FROM documents').single, {
      'id': 'p',
      'format': 'cbz',
      'page_count': 10,
    });
    expect(
      db.select('SELECT location FROM document_replicas').single['location'],
      '/library/vol.cbz',
    );
    expect(
      db.select('SELECT document_id, page_index FROM reading_progress').single,
      {'document_id': 'p', 'page_index': 4},
    );
    expect(db.select('SELECT document_id, page_id FROM annotations').single, {
      'document_id': 'p',
      'page_id': 'legacy-4',
    });
    migrateComicNotesDatabase(db);
    expect(db.select('SELECT COUNT(*) AS n FROM documents').single['n'], 1);
    db.dispose();
  });

  test('initializes a new database at the current schema version', () {
    final db = sqlite3.openInMemory();

    migrateComicNotesDatabase(db);

    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    expect(
      db.select("SELECT name FROM sqlite_master WHERE name = 'documents'"),
      hasLength(1),
    );
    db.dispose();
  });

  test('runs every migration from a real schema v2 database', () {
    final db = sqlite3.openInMemory();
    migrateComicNotesDatabase(db);
    db.execute('ALTER TABLE document_pages DROP COLUMN locator_json');
    db.execute('DROP TABLE unresolved_annotation_anchors');
    db.execute(
      '''INSERT INTO series
      (id, title, created_at, updated_at) VALUES ('s', 'Series', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p', 's', 'volume', 'Volume', 0)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d', 'cbz', 'Volume', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p', 'd')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('legacy', 'p', 2, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    // Reconstruct the historical schema, including absence of the v5/v6 tables.
    db.execute('DROP TABLE source_accounts');
    db.execute('DROP TABLE offline_operations');
    for (final table in [
      'want_to_read_series',
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'download_queue_items',
      'comic_scan_reports',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version = 2');

    migrateComicNotesDatabase(db);

    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    expect(
      db.select('PRAGMA table_info(document_pages)').map((row) => row['name']),
      contains('locator_json'),
    );
    expect(
      db
          .select(
            "SELECT document_id, page_id FROM annotations WHERE id = 'legacy'",
          )
          .single,
      {'document_id': 'd', 'page_id': 'legacy-2'},
    );
    expect(db.select('SELECT id FROM unresolved_annotation_anchors'), isEmpty);
    db.dispose();
  });

  test('binds unique legacy annotation anchors and parks ambiguous ones', () {
    final db = sqlite3.openInMemory();
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE unresolved_annotation_anchors');
    db.execute('DROP TABLE source_accounts');
    db.execute('DROP TABLE offline_operations');
    for (final table in [
      'want_to_read_series',
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'download_queue_items',
      'comic_scan_reports',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version = 3');
    db.execute(
      '''INSERT INTO series
      (id, title, created_at, updated_at) VALUES ('s', 'Series', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p', 's', 'volume', 'Volume', 0)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d1', 'cbz', 'Volume', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p', 'd1')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('unique', 'p', 2, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p2', 's', 'volume', 'Volume 2', 1)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d2', 'cbz', 'Volume 2', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p2', 'd2')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('ambiguous', 'p2', 1, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p2', 'd1')''');

    migrateComicNotesDatabase(db);

    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    expect(
      db
          .select(
            "SELECT document_id, page_id FROM annotations WHERE id = 'unique'",
          )
          .single,
      {'document_id': 'd1', 'page_id': 'legacy-2'},
    );
    expect(
      db.select('SELECT id FROM annotations WHERE id = \'ambiguous\''),
      isEmpty,
    );
    expect(
      db.select('SELECT id FROM unresolved_annotation_anchors'),
      hasLength(1),
    );
    db.dispose();
  });
}
