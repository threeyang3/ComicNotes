import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

final _connection = CatalogConnection(
  id: 'connection-a',
  name: 'My catalog',
  uri: Uri.parse('https://catalog.example/library/opds'),
  accountScope: 'account-a',
);
final _entry = CatalogEntry(
  id: 'urn:book:42',
  title: 'Only a title',
  sourceUri: _connection.uri,
);

({Database db, SqliteLibraryCatalog catalog, SqliteCatalogStore store})
_setup() {
  final db = sqlite3.openInMemory();
  final catalog = SqliteLibraryCatalog(db);
  addTearDown(catalog.close);
  final store = catalog.onlineCatalogs;
  store.saveConnection(_connection);
  return (db: db, catalog: catalog, store: store);
}

List<DocumentPage> _pages(String id, {int count = 2}) => [
  for (var index = 0; index < count; index++)
    DocumentPage(
      id: PageId('$id-page-$index'),
      pageIndex: index,
      sourceName: '$index.png',
      locator: SourcePageLocator(
        entryName: '$index.png',
        entryOccurrence: 0,
        archiveOrder: index,
        uncompressedSize: 82,
        crc32: 1593899 + index,
      ),
    ),
];

CatalogResource _register(
  SqliteCatalogStore store, {
  String id = 'external-document',
  String resourceKey = 'cbz:0',
  String version = 'observation-one',
  CatalogConnection? connection,
  CatalogEntry? entry,
  int pageCount = 2,
}) {
  final source = connection ?? _connection;
  if (store.connectionById(source.id) == null) store.saveConnection(source);
  return store.registerDocument(
    source,
    entry ?? _entry,
    resourceKey: resourceKey,
    contentVersion: version,
    document: Document(
      id: DocumentId(id),
      format: DocumentFormat.cbz,
      title: (entry ?? _entry).title,
      fingerprint: 'a' * 64,
      pageCount: pageCount,
    ),
    pages: _pages(id, count: pageCount),
  );
}

LibraryEntry _addOrdinary(SqliteLibraryCatalog catalog) {
  final entry = LibraryEntry(
    series: Series(
      id: const SeriesId('ordinary-series'),
      title: 'Curated series',
      author: 'Chosen author',
      description: 'Personal summary',
      coverUri: Uri.file('/chosen/cover.png'),
    ),
    publication: const Publication(
      id: PublicationId('ordinary-publication'),
      seriesId: SeriesId('ordinary-series'),
      title: 'Original volume title',
      type: PublicationType.volume,
      number: 7,
    ),
    document: Document(
      id: const DocumentId('ordinary-document'),
      format: DocumentFormat.cbz,
      pageCount: 2,
      fingerprint: 'b' * 64,
      pages: _pages('ordinary-document'),
    ),
  );
  catalog.add(entry);
  return entry;
}

Annotation _note(DocumentId id) => Annotation(
  id: 'note-${id.value}',
  documentId: id,
  pageId: '${id.value}-page-1',
  pageIndex: 1,
  kind: AnnotationKind.pageNote,
  body: 'Personal note that must survive disconnection',
  createdAt: DateTime.utc(2026, 11, 18),
  updatedAt: DateTime.utc(2026, 11, 18),
);

DocumentProgress _progress(DocumentId id) => DocumentProgress(
  documentId: id,
  pageId: PageId('${id.value}-page-1'),
  pageIndex: 1,
  updatedAt: DateTime.utc(2026, 11, 18),
);

int _count(Database db, String table) =>
    db.select('SELECT COUNT(*) n FROM $table').single['n'] as int;

void _saveRemoteAccount(Database db) {
  final now = DateTime.utc(2026, 11, 18);
  SqliteSourceAccountStore(db).save(
    SourceAccount(
      id: const SourceId('cloud-copy-account'),
      provider: 'baidu',
      accountId: 'cloud-account',
      authProfileId: 'test-profile',
      displayName: 'Local cloud copy',
      credentialRef: 'test-credential',
      createdAt: now,
      updatedAt: now,
    ),
  );
}

DocumentReplica _remoteReplica(DocumentId id, String file) => DocumentReplica(
  id: DocumentReplicaId('cloud-copy-${id.value}'),
  documentId: id,
  sourceId: const SourceId('cloud-copy-account'),
  locator: SourceLocator('file:$file'),
  kind: DocumentReplicaKind.remote,
);

void main() {
  test('v37 migration leaves existing IDs, pages and notes unchanged', () {
    final (db: db, catalog: catalog, store: _) = _setup();
    final ordinary = _addOrdinary(catalog);
    final noteStore = SqliteAnnotationStore(db);
    final note = _note(ordinary.document.id);
    noteStore.save(note);
    catalog.updateProgress(_progress(ordinary.document.id));
    dropCatalogSchema(db);
    db.userVersion = 37;

    migrateComicNotesDatabase(db);

    expect(db.userVersion, comicNotesSchemaVersion);
    expect(catalog.entries.single.document.id, ordinary.document.id);
    expect(catalog.pagesForDocument(ordinary.document.id).map((p) => p.id), [
      const PageId('ordinary-document-page-0'),
      const PageId('ordinary-document-page-1'),
    ]);
    expect(
      noteStore.forDocument(ordinary.document.id).single.toJson(),
      note.toJson(),
    );
    expect(
      catalog.summaryForDocument(ordinary.document.id)!.progress!.pageIndex,
      1,
    );
    expect(_count(db, 'catalog_resources'), 0);
  });

  test('saving a favorite does not create library or reading entities', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    _addOrdinary(catalog);
    final saved = store.remember(_connection, _entry, favorite: true);

    expect(saved.favorite, isTrue);
    expect(store.savedEntries(favoritesOnly: true).single.entryId, _entry.id);
    expect(catalog.entries.length, 1);
    expect(catalog.seriesSummaries.single.publicationCount, 1);
    expect(_count(db, 'documents'), 1);
    expect(_count(db, 'series'), 1);
    expect(_count(db, 'publications'), 1);
    expect(store.recentReadEntries(), isEmpty);
  });

  test('saved lists resume the last read version instead of the newest', () {
    final (db: _, catalog: catalog, store: store) = _setup();
    final original = _register(store, id: 'read-original');
    final replacement = _register(
      store,
      id: 'newer-prepared-version',
      version: 'observation-two',
    );
    final unreadVersion = _register(
      store,
      id: 'unread-other-format',
      resourceKey: 'pdf:0',
      version: 'observation-three',
    );
    catalog.updateProgress(_progress(replacement.documentId));
    catalog.updateProgress(
      DocumentProgress(
        documentId: original.documentId,
        pageIndex: 0,
        pageId: const PageId('read-original-page-0'),
        updatedAt: DateTime.utc(2026, 11, 19),
      ),
    );
    store.setFavorite(_connection.id, _entry.id, true);
    final unread = CatalogEntry(
      id: 'urn:book:unread',
      title: 'Unread',
      sourceUri: _connection.uri,
    );
    store.remember(_connection, unread, favorite: true);

    expect(
      store.savedEntry(_connection.id, _entry.id)!.lastReadDocumentId,
      original.documentId,
    );
    expect(
      store.savedEntries(recentOnly: true).single.lastReadDocumentId,
      original.documentId,
    );
    expect(
      store
          .savedEntries(favoritesOnly: true)
          .singleWhere((saved) => saved.entryId == _entry.id)
          .lastReadDocumentId,
      original.documentId,
    );
    expect(
      store.savedEntry(_connection.id, unread.id)!.lastReadDocumentId,
      isNull,
    );
    store.setFavorite(_connection.id, _entry.id, false);
    store.disconnect(_connection.id);
    expect(
      store.savedEntries(recentOnly: true).single.lastReadDocumentId,
      original.documentId,
    );
    final summary = store.readingEntry(original.documentId)!;
    expect(summary.documentPages, isEmpty);
    expect(summary.progress!.pageIndex, 0);
    final progress = store.progressForDocument(original.documentId)!;
    expect(progress.documentId, original.documentId);
    expect(progress.pageId, const PageId('read-original-page-0'));
    expect(progress.pageIndex, 0);
    expect(progress.updatedAt, DateTime.utc(2026, 11, 19));
    expect(progress.completed, isFalse);
    expect(store.progressForDocument(unreadVersion.documentId), isNull);
  });

  test(
    'retained versions paginate with stable order and direct old lookup',
    () {
      final (db: db, catalog: _, store: store) = _setup();
      final ids = <DocumentId>[
        for (var index = 0; index < 23; index++)
          _register(
            store,
            id: 'version-$index',
            version: 'observation-$index',
          ).documentId,
      ];
      db.execute('UPDATE catalog_resources SET created_at=?', [
        DateTime.utc(2026, 11, 18).toIso8601String(),
      ]);
      final first = store.resourcesForEntry(_connection.id, _entry.id);
      final next = store.resourcesForEntry(
        _connection.id,
        _entry.id,
        offset: first.length,
      );

      expect(first.length, 20);
      expect(next.length, 3);
      expect(
        [...first, ...next].map((resource) => resource.documentId),
        ids.reversed,
      );
      expect(store.resourceForDocument(ids.first)!.documentId, ids.first);
      expect(
        () => store.resourcesForEntry(_connection.id, _entry.id, offset: -1),
        throwsRangeError,
      );
    },
  );

  test('persistent observations omit all access and signed image URLs', () {
    final (db: db, catalog: _, store: store) = _setup();
    final secret = Uri.parse(
      'https://catalog.example/file?token=private-secret',
    );
    store.remember(
      _connection,
      CatalogEntry(
        id: _entry.id,
        title: _entry.title,
        sourceUri: secret,
        detailUri: secret,
        imageUri: secret,
        thumbnailUri: secret,
        navigationUri: secret,
        links: [
          CatalogLink(uri: secret, rel: 'http://opds-spec.org/acquisition'),
        ],
        pse: CatalogPseLink(
          template: '${secret.toString()}&page={pageNumber}',
          count: 2,
          mediaType: 'image/png',
        ),
      ),
      favorite: true,
    );

    final raw =
        db
                .select('SELECT snapshot_json FROM catalog_entries')
                .single['snapshot_json']
            as String;
    expect(raw, isNot(contains('private-secret')));
    final retained = store.savedEntries().single.entry;
    expect(retained.sourceUri, _connection.uri);
    expect(retained.links, isEmpty);
    expect(retained.pse, isNull);
    expect(retained.imageUri, isNull);
  });

  test('sparse observations preserve detail and explicit local choices', () {
    final (db: _, catalog: _, store: store) = _setup();
    store.remember(
      _connection,
      CatalogEntry(
        id: _entry.id,
        title: 'Detailed title',
        sourceUri: _connection.uri,
        summary: 'Full source summary',
        authors: ['Author'],
      ),
      favorite: true,
    );
    store.saveLocalMetadata(
      _connection.id,
      _entry.id,
      title: 'My title',
      summary: '',
      clearCover: true,
    );
    store.remember(_connection, _entry);

    final saved = store.savedEntries().single;
    expect(saved.title, 'My title');
    expect(saved.summary, '');
    expect(saved.entry.summary, 'Full source summary');
    expect(saved.entry.authors, ['Author']);
    expect(saved.favorite, isTrue);
    expect(saved.coverUri, isNull);
    expect(saved.localCoverSet, isTrue);
    final revision = saved.snapshotRevision;
    store.remember(_connection, _entry);
    expect(store.savedEntries().single.snapshotRevision, revision);
  });

  test(
    'rename reuses connection; changing host or account needs new identity',
    () {
      final (db: _, catalog: _, store: store) = _setup();
      final first = _register(store);
      store.saveConnection(
        CatalogConnection(
          id: _connection.id,
          name: 'Renamed',
          uri: _connection.uri,
          accountScope: _connection.accountScope,
        ),
      );
      expect(store.connectionById(_connection.id)!.name, 'Renamed');
      expect(
        store.resourceFor(_connection.id, _entry.id, 'cbz:0')!.documentId,
        first.documentId,
      );
      for (final changed in [
        CatalogConnection(
          id: _connection.id,
          name: 'Changed',
          uri: _connection.uri,
          accountScope: 'another-account',
        ),
        CatalogConnection(
          id: _connection.id,
          name: 'Changed',
          uri: Uri.parse('https://other.example/opds'),
          accountScope: _connection.accountScope,
        ),
      ]) {
        expect(() => store.saveConnection(changed), throwsStateError);
      }
    },
  );

  test('entry, account, format slot and local version remain separate', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final first = _register(store);
    final other = _register(
      store,
      id: 'another-account-document',
      connection: CatalogConnection(
        id: 'connection-b',
        name: 'Other account',
        uri: _connection.uri,
        accountScope: 'account-b',
      ),
    );
    final format = _register(store, id: 'other-format', resourceKey: 'pdf:0');
    final version = _register(
      store,
      id: 'changed-version',
      version: 'observation-two',
      pageCount: 3,
    );

    expect(
      {
        first.documentId,
        other.documentId,
        format.documentId,
        version.documentId,
      }.length,
      4,
    );
    expect(
      store.resourceFor(_connection.id, _entry.id, 'cbz:0')!.documentId,
      version.documentId,
    );
    expect(store.resourcesForEntry(_connection.id, _entry.id).length, 3);
    expect(catalog.pagesForDocument(first.documentId).length, 2);
    expect(catalog.entries, isEmpty);
    expect(_count(db, 'series'), 0);
    expect(_count(db, 'publications'), 0);
  });

  test('repeated registration preserves first document and page identity', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final first = _register(store);
    final second = _register(store, id: 'racing-candidate');

    expect(second.documentId, first.documentId);
    expect(_count(db, 'documents'), 1);
    expect(
      catalog.pagesForDocument(first.documentId).first.id.value,
      'external-document-page-0',
    );
    expect(() => _register(store, pageCount: 3), throwsStateError);
    expect(() => _register(store, resourceKey: 'pdf:1'), throwsStateError);
    expect(_count(db, 'documents'), 1);
  });

  test(
    'reader projection loads no page maps and does not invent volume one',
    () {
      final (db: _, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      final view = catalog.summaryForDocument(resource.documentId)!;

      expect(view.publication.title, _entry.title);
      expect(view.publication.type, PublicationType.other);
      expect(view.publication.number, isNull);
      expect(view.documentPages, isEmpty);
      expect(view.document.pages, isEmpty);
      expect(view.series.title, _connection.name);
      expect(view.series.id.value, startsWith('external-view-'));
      expect(catalog.seriesSummaries, isEmpty);
      expect(store.recentReadEntries(), isEmpty);
    },
  );

  test('actual progress survives restart, unfavorite and disconnect', () {
    final directory = Directory.systemTemp.createTempSync('opds-records-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/library.sqlite';
    var db = sqlite3.open(path);
    var catalog = SqliteLibraryCatalog(db);
    var store = catalog.onlineCatalogs;
    store.saveConnection(_connection);
    final resource = _register(store);
    store.setFavorite(_connection.id, _entry.id, true);
    catalog.updateProgress(_progress(resource.documentId));
    SqliteAnnotationStore(db).save(_note(resource.documentId));
    catalog.close();

    db = sqlite3.open(path);
    catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    store = catalog.onlineCatalogs;
    store.setFavorite(_connection.id, _entry.id, false);
    store.disconnect(_connection.id);

    expect(store.isConnected(_connection.id), isFalse);
    expect(store.savedEntries(favoritesOnly: true), isEmpty);
    expect(store.savedEntries(recentOnly: true).single.entryId, _entry.id);
    expect(
      store.recentReadEntries().single.progress!.pageId,
      const PageId('external-document-page-1'),
    );
    expect(
      SqliteAnnotationStore(db).forDocument(resource.documentId).single.body,
      contains('survive'),
    );
    expect(catalog.entries, isEmpty);
    store.saveConnection(_connection);
    expect(
      store.resourceFor(_connection.id, _entry.id, 'cbz:0')!.documentId,
      resource.documentId,
    );
  });

  test(
    'promotion is atomic and preserves document, pages, progress and notes',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      catalog.updateProgress(_progress(resource.documentId));
      final notes = SqliteAnnotationStore(db)..save(_note(resource.documentId));
      final beforePages = catalog
          .pagesForDocument(resource.documentId)
          .map((p) => p.id)
          .toList();

      final result = store.promote(
        resource.documentId,
        newSeriesTitle: 'Confirmed work',
        publicationTitle: 'Extra chapter',
      );
      final repeated = store.promote(
        resource.documentId,
        newSeriesTitle: 'Should not exist',
      );

      expect(result.document.id, resource.documentId);
      expect(repeated.publication.id, result.publication.id);
      expect(catalog.entries.single.document.id, resource.documentId);
      expect(catalog.entries.single.publication.number, isNull);
      expect(catalog.entries.single.publication.type, PublicationType.other);
      expect(
        catalog.pagesForDocument(resource.documentId).map((p) => p.id),
        beforePages,
      );
      expect(
        catalog.summaryForDocument(resource.documentId)!.progress!.pageIndex,
        1,
      );
      expect(
        notes.forDocument(resource.documentId).single.id.value,
        'note-external-document',
      );
      expect(_count(db, 'series'), 1);
      expect(_count(db, 'publications'), 1);
    },
  );

  test(
    'existing volume association never overwrites curated metadata or merges documents',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      final ordinary = _addOrdinary(catalog);
      final resource = _register(store);
      store.promote(
        resource.documentId,
        seriesId: ordinary.series.id,
        publicationId: ordinary.publication.id,
      );

      expect(_count(db, 'documents'), 2);
      expect(_count(db, 'series'), 1);
      expect(_count(db, 'publications'), 1);
      final summary = catalog.seriesSummaries.single;
      expect(summary.publicationCount, 1);
      expect(summary.documentCount, 2);
      expect(summary.series.title, 'Curated series');
      expect(summary.series.author, 'Chosen author');
      expect(summary.series.description, 'Personal summary');
      expect(summary.series.coverUri, ordinary.series.coverUri);
      expect(summary.publications.single.publication.number, 7);
    },
  );

  test(
    'stale preview and invalid destination roll back all membership writes',
    () {
      final (db: db, catalog: _, store: store) = _setup();
      final resource = _register(store);
      final revision = store
          .savedEntry(_connection.id, _entry.id)!
          .snapshotRevision;
      store.saveLocalMetadata(
        _connection.id,
        _entry.id,
        title: 'Changed locally',
      );
      expect(
        () => store.promote(
          resource.documentId,
          newSeriesTitle: 'Work',
          expectedSnapshotRevision: revision,
        ),
        throwsStateError,
      );
      expect(
        () => store.promote(
          resource.documentId,
          publicationId: const PublicationId('missing'),
        ),
        throwsStateError,
      );
      expect(
        () => store.promote(
          resource.documentId,
          newSeriesTitle: 'Work',
          publicationTitle: '',
        ),
        throwsArgumentError,
      );
      expect(_count(db, 'series'), 0);
      expect(_count(db, 'publications'), 0);
      expect(_count(db, 'publication_documents'), 0);
      expect(_count(db, 'documents'), 1);
    },
  );

  test(
    'a changed external page map cannot silently rebind personal anchors',
    () {
      final (db: _, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      final pages = catalog.pagesForDocument(resource.documentId);
      catalog.saveDocumentPages(resource.documentId, pages);
      expect(
        () => catalog.saveDocumentPages(resource.documentId, _pages('wrong')),
        throwsStateError,
      );
      expect(
        catalog.pagesForDocument(resource.documentId).map((p) => p.id),
        pages.map((p) => p.id),
      );
    },
  );

  test(
    'download preparation can find an external replica without membership',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      final replica = DocumentReplica(
        id: const DocumentReplicaId('online-replica'),
        documentId: resource.documentId,
        sourceId: const SourceId('catalog-source'),
        locator: SourceLocator('resource-local-key'),
        kind: DocumentReplicaKind.remote,
      );
      SqliteDocumentStore(db).saveReplica(replica);
      expect(
        catalog.findRemote(replica.sourceId, replica.locator)!.document.id,
        resource.documentId,
      );
      expect(catalog.entries, isEmpty);
    },
  );

  test('online progress and notes do not schedule legacy synchronization', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final ordinary = _addOrdinary(catalog);
    final resource = _register(store);
    var progressNotifications = 0;
    var noteNotifications = 0;
    catalog.onLocalProgressChanged = () => progressNotifications++;
    final notes = SqliteAnnotationStore(db)
      ..onChanged = () => noteNotifications++;
    catalog.updateProgress(_progress(resource.documentId));
    notes.save(_note(resource.documentId));
    notes.delete(_note(resource.documentId).id);
    expect(progressNotifications, 0);
    expect(noteNotifications, 0);

    catalog.updateProgress(_progress(ordinary.document.id));
    notes.save(_note(ordinary.document.id));
    expect(progressNotifications, 1);
    expect(noteNotifications, 1);
  });

  test('all legacy exports exclude online documents even after promotion', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final ordinary = _addOrdinary(catalog);
    final resource = _register(store);
    store.promote(resource.documentId, newSeriesTitle: 'Online only work');
    catalog.updateProgress(_progress(resource.documentId));
    catalog.updateProgress(_progress(ordinary.document.id));
    final notes = SqliteAnnotationStore(db);
    notes.saveAll([_note(resource.documentId), _note(ordinary.document.id)]);

    expect(
      catalog.exportLibraryEntries().single.document.id,
      ordinary.document.id,
    );
    expect(catalog.exportReadingProgress().length, 1);
    expect(
      catalog
          .readDocumentProgress(includeCatalogDocuments: false)
          .single
          .progress
          .documentId,
      ordinary.document.id,
    );
    expect(
      catalog.readSeriesMetadata(includeCatalogOnly: false).single.id,
      ordinary.series.id,
    );
    expect(notes.readAllForSync().single.note.documentId, ordinary.document.id);
    final organization = catalog.organization.capture(
      '00000000-0000-4000-8000-000000000001',
      encodeCover: (_) => null,
    );
    final serialized = jsonEncode(organization.toJson());
    expect(serialized, isNot(contains('external-document')));
    expect(serialized, isNot(contains('Online only work')));
    expect(serialized, contains('Curated series'));
    expect(catalog.entries.length, 2);
  });

  test('legacy remote references cannot bind a promoted catalog document', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final ordinary = _addOrdinary(catalog);
    final resource = _register(store);
    store.promote(resource.documentId, newSeriesTitle: 'Online only work');

    expect(
      catalog.mergeRemoteReferences([
        for (final id in [resource.documentId, ordinary.document.id])
          LibraryRemoteReference(
            documentId: id.value,
            provider: 'baidu',
            accountId: 'cloud-account',
            fileId: '42',
            size: 2048,
            revision: 'old-version',
          ),
      ]),
      1,
    );
    expect(
      db
          .select('SELECT document_id FROM library_remote_replicas')
          .single['document_id'],
      ordinary.document.id.value,
    );
  });

  test('legacy remote relocations cannot rewrite a catalog replica', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final ordinary = _addOrdinary(catalog);
    final resource = _register(store);
    final online = store.promote(resource.documentId, newSeriesTitle: 'Work');
    _saveRemoteAccount(db);
    final documents = SqliteDocumentStore(db);
    documents.saveReplica(_remoteReplica(resource.documentId, '11'));
    documents.saveReplica(_remoteReplica(ordinary.document.id, '12'));

    expect(
      catalog.mergeRemoteRelocations([
        for (final (entry, previous, next) in [
          (online, '11', '21'),
          (ordinary, '12', '22'),
        ])
          LibraryRemoteRelocation(
            id: 'move-${entry.document.id.value}',
            documentId: entry.document.id,
            accountId: 'cloud-account',
            previousFileId: previous,
            fileId: next,
            format: entry.document.format,
            fingerprint: entry.document.fingerprint!,
            pageCount: entry.document.pageCount,
            updatedAt: DateTime.utc(2026, 11, 19),
            size: 2048,
            revision: 'new-version',
          ),
      ]),
      1,
    );
    expect(
      documents.replicasForDocument(resource.documentId).single.location,
      'file:11',
    );
    expect(
      catalog.exportRemoteRelocations().single.documentId,
      ordinary.document.id,
    );
  });

  test('local cloud copies and repairs stay out of legacy remote exports', () {
    final (db: db, catalog: catalog, store: store) = _setup();
    final ordinary = _addOrdinary(catalog);
    final resource = _register(store);
    final online = store.promote(resource.documentId, newSeriesTitle: 'Work');
    _saveRemoteAccount(db);
    final documents = SqliteDocumentStore(db);
    final onlineReplica = _remoteReplica(resource.documentId, '11');
    final ordinaryReplica = _remoteReplica(ordinary.document.id, '12');
    documents.saveReplica(onlineReplica);
    documents.saveReplica(ordinaryReplica);

    expect(
      catalog.exportRemoteReferences().single.documentId,
      ordinary.document.id.value,
    );
    for (final (entry, previous, next) in [
      (online, onlineReplica, '21'),
      (ordinary, ordinaryReplica, '22'),
    ]) {
      expect(
        catalog.relocateBaiduReplica(
          previous: previous,
          verified: entry.document,
          location: SourceLocator('file:$next'),
          size: 2048,
          revision: 'repaired-version',
        ),
        isTrue,
      );
    }
    expect(
      documents.replicasForDocument(resource.documentId).single.location,
      'file:21',
    );
    expect(
      catalog.exportRemoteReferences().single.documentId,
      ordinary.document.id.value,
    );
    expect(
      catalog.exportRemoteRelocations().single.documentId,
      ordinary.document.id,
    );
  });

  test(
    'legacy remote matching cannot alias an ordinary book to a catalog one',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      final online = store.promote(resource.documentId, newSeriesTitle: 'Work');
      _saveRemoteAccount(db);
      final replica = _remoteReplica(resource.documentId, '11');
      SqliteDocumentStore(db).saveReplica(replica);
      expect(
        catalog.relocateBaiduReplica(
          previous: replica,
          verified: online.document,
          location: SourceLocator('file:21'),
          size: 2048,
          revision: 'repaired-version',
        ),
        isTrue,
      );
      final incoming = LibraryEntry(
        series: Series(id: const SeriesId('peer-series'), title: 'Peer work'),
        publication: const Publication(
          id: PublicationId('peer-publication'),
          seriesId: SeriesId('peer-series'),
          title: 'Peer volume',
        ),
        document: Document(
          id: const DocumentId('peer-document'),
          format: DocumentFormat.cbz,
          pageCount: 2,
          fingerprint: 'a' * 64,
        ),
      );
      expect(
        catalog.mergeLibraryEntries(
          [incoming],
          portableReferences: {
            incoming.document.id: [
              LibraryRemoteReference(
                documentId: incoming.document.id.value,
                provider: 'baidu',
                accountId: 'cloud-account',
                fileId: '21',
                size: 2048,
                revision: 'repaired-version',
              ),
            ],
          },
        ),
        1,
      );
      expect(catalog.organizationDocumentAliases(), isEmpty);
      expect(
        catalog.entries.map((entry) => entry.document.id),
        unorderedEquals([resource.documentId, incoming.document.id]),
      );
    },
  );

  test(
    'online note deletion is local and remote tombstones cannot delete it',
    () {
      final (db: db, catalog: _, store: store) = _setup();
      final resource = _register(store);
      final notes = SqliteAnnotationStore(db);
      final note = _note(resource.documentId);
      notes.save(note);

      expect(notes.mergePermanentDeletions([note.id]), 0);
      expect(notes.forDocument(resource.documentId), hasLength(1));
      expect(
        notes.saveFromSync(
          AnnotationSyncState(
            Annotation.fromJson({...note.toJson(), 'body': 'remote overwrite'}),
          ),
          expected: null,
          expectedConflict: null,
        ),
        isFalse,
      );
      notes.delete(note.id);
      expect(notes.forDocument(resource.documentId), isEmpty);
      expect(notes.permanentDeletions(), isEmpty);
      expect(() => notes.save(note), throwsStateError);
    },
  );

  test(
    'remote library deletion is ignored; explicit removal keeps personal records',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      store.promote(resource.documentId, newSeriesTitle: 'Work');
      catalog.updateProgress(_progress(resource.documentId));
      final notes = SqliteAnnotationStore(db)..save(_note(resource.documentId));
      expect(catalog.mergeLibraryDeletions([resource.documentId]), 0);
      expect(catalog.entries, hasLength(1));

      catalog.permanentlyDeleteLibraryDocument(resource.documentId);
      expect(catalog.entries, isEmpty);
      expect(catalog.exportLibraryDeletions(), isEmpty);
      expect(store.recentReadEntries(), hasLength(1));
      expect(notes.forDocument(resource.documentId), hasLength(1));
      expect(catalog.pagesForDocument(resource.documentId), hasLength(2));
      store.promote(resource.documentId, newSeriesTitle: 'Admitted again');
      expect(catalog.entries, hasLength(1));
    },
  );

  test(
    'credential-bearing and unapproved HTTP connection URLs are rejected',
    () {
      final (db: _, catalog: _, store: store) = _setup();
      for (final uri in [
        'http://lan.example/opds',
        'https://user:secret@catalog.example/opds',
        'https://catalog.example/opds?access_token=secret',
        'file:///tmp/opds.xml',
      ]) {
        expect(
          () => store.saveConnection(
            CatalogConnection(
              id: 'bad',
              name: 'Bad',
              uri: Uri.parse(uri),
              accountScope: 'account',
            ),
          ),
          throwsArgumentError,
        );
      }
      store.saveConnection(
        CatalogConnection(
          id: 'lan',
          name: 'My LAN',
          uri: Uri.parse('http://lan.example/opds'),
          accountScope: 'lan-account',
          allowInsecureHttp: true,
        ),
      );
      expect(store.isConnected('lan'), isTrue);
    },
  );

  test(
    'typed remote pages round-trip without archive fields or width rebinding',
    () {
      final (db: db, catalog: catalog, store: store) = _setup();
      const id = DocumentId('pse-document');
      List<DocumentPage> pages(int width) => [
        for (var i = 0; i < 2; i++)
          DocumentPage(
            id: PageId('pse-$i'),
            pageIndex: i,
            sourceName: 'page-${i + 1}',
            locator: SourcePageLocator.remote(
              resourceId: 'pse-resource',
              contentVersion: 'local-observation',
              pageIndex: i,
              renditionMaxWidth: width,
            ),
          ),
      ];
      store.registerDocument(
        _connection,
        _entry,
        resourceKey: 'pse:0',
        contentVersion: 'local-observation',
        document: Document(
          id: id,
          format: DocumentFormat.remotePages,
          pageCount: 2,
          fingerprint: 'opds-observation-v1:abc',
        ),
        pages: pages(2048),
      );
      final stored = SqliteDocumentStore(db).documentById(id)!.pages;
      expect(stored.first.locator.isArchive, isFalse);
      expect(stored.first.locator.toJson().keys, isNot(contains('crc32')));
      expect(stored.first.locator.toJson().keys, isNot(contains('entryName')));
      expect(stored.first.locator.remoteContentVersion, 'local-observation');
      catalog.saveDocumentPages(id, pages(1024));
      expect(catalog.pagesForDocument(id).map((p) => p.id), [
        const PageId('pse-0'),
        const PageId('pse-1'),
      ]);
    },
  );

  test(
    'late observations after disconnect cannot rewrite retained metadata',
    () {
      final (db: _, catalog: _, store: store) = _setup();
      store.remember(_connection, _entry, favorite: true);
      store.disconnect(_connection.id);
      expect(
        () => store.remember(
          _connection,
          CatalogEntry(
            id: _entry.id,
            title: 'Stale network response',
            sourceUri: _connection.uri,
          ),
        ),
        throwsStateError,
      );
      expect(store.savedEntries().single.title, _entry.title);
      expect(store.savedEntries().single.favorite, isTrue);
    },
  );

  test(
    'incoming organization cannot publish or rename a device-local document',
    () {
      final (db: _, catalog: catalog, store: store) = _setup();
      final resource = _register(store);
      final senderDb = sqlite3.openInMemory();
      final sender = SqliteLibraryCatalog(senderDb);
      addTearDown(sender.close);
      sender.add(
        LibraryEntry(
          series: Series(
            id: const SeriesId('sender-series'),
            title: 'Remote work',
          ),
          publication: const Publication(
            id: PublicationId('sender-publication'),
            seriesId: SeriesId('sender-series'),
            title: 'Remote title',
          ),
          document: Document(
            id: resource.documentId,
            format: DocumentFormat.cbz,
            pageCount: 2,
            fingerprint: 'a' * 64,
            title: 'Remote document title',
          ),
        ),
      );
      final snapshot = sender.organization.capture(
        '00000000-0000-4000-8000-000000000002',
        encodeCover: (_) => null,
      );

      expect(catalog.mergeLibraryEntries(sender.entries), 0);
      catalog.organization.merge(
        [snapshot],
        encodeCover: (_) => null,
        decodeCover: (value) => value,
      );
      expect(catalog.entries, isEmpty);
      expect(
        catalog.summaryForDocument(resource.documentId)!.document.title,
        _entry.title,
      );
      expect(
        jsonEncode(
          catalog.organization
              .capture(
                '00000000-0000-4000-8000-000000000001',
                encodeCover: (_) => null,
              )
              .toJson(),
        ),
        isNot(contains('external-document')),
      );
    },
  );
}
