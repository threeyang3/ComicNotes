import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _fingerprint =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _differentFingerprint =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

LibraryEntry _local(
  String id, {
  required String original,
  String fingerprint = _fingerprint,
}) {
  final documentId = DocumentId(id);
  final seriesId = SeriesId('series-$id');
  final series = Series(
    id: seriesId,
    title: 'Series $id',
    coverUri: Uri.file('/device-only/$id.png'),
  );
  return LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId('publication-$id'),
      seriesId: seriesId,
      title: 'Volume $id',
    ),
    document: Document(
      id: documentId,
      format: DocumentFormat.cbz,
      pageCount: 2,
      fingerprint: fingerprint,
      pages: [
        for (var index = 0; index < 2; index++)
          DocumentPage(
            id: PageId('$id-page-$index'),
            pageIndex: index,
            sourceName: '$index.jpg',
            locator: SourcePageLocator(
              entryName: '$index.jpg',
              entryOccurrence: 0,
              archiveOrder: index,
              uncompressedSize: 10,
              crc32: 20,
            ),
          ),
      ],
    ),
    replica: DocumentReplica(
      id: DocumentReplicaId('$id-copy'),
      documentId: documentId,
      sourceId: const SourceId('local'),
      location: '/managed/$id.cbz',
      kind: DocumentReplicaKind.managedLocal,
    ),
    originLocations: [original],
  );
}

RemoteImport _remote(String id) => RemoteImport(
  title: 'Cloud volume',
  newSeriesTitle: 'Cloud series',
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 0,
  ),
  replica: DocumentReplica(
    id: DocumentReplicaId('$id-remote'),
    documentId: DocumentId(id),
    sourceId: const SourceId('remote-account'),
    locator: SourceLocator('webdav:/comic.cbz'),
    kind: DocumentReplicaKind.remote,
  ),
  pages: const [],
  deferred: true,
);

void _saveBaiduAccount(Database db, SourceId id, String accountId) {
  final now = DateTime.utc(2026);
  SqliteSourceAccountStore(db).save(
    SourceAccount(
      id: id,
      provider: 'baidu',
      accountId: accountId,
      authProfileId: 'profile-${id.value}',
      displayName: accountId,
      credentialRef: 'credential-${id.value}',
      lifecycle: SourceLifecycle.configured,
      enabled: true,
      generation: 0,
      createdAt: now,
      updatedAt: now,
    ),
  );
}

DocumentReplica _baiduReplica(DocumentId doc, SourceId source, String fsid) =>
    DocumentReplica(
      id: DocumentReplicaId('${source.value}-$fsid'),
      documentId: doc,
      sourceId: source,
      locator: SourceLocator('file:$fsid'),
      kind: DocumentReplicaKind.remote,
    );

void main() {
  test(
    'verified replacement retires only the old file across stale snapshots and aliases',
    () {
      final localDb = sqlite3.openInMemory();
      final peerDb = sqlite3.openInMemory();
      final local = SqliteLibraryCatalog(localDb);
      final peer = SqliteLibraryCatalog(peerDb);
      addTearDown(local.close);
      addTearDown(peer.close);
      final original = _local('book', original: '/books/first.cbz');
      final peerBook = _local('peer-book', original: '/peer/first.cbz');
      local.add(original);
      peer.add(peerBook);
      final doc = original.document;
      const homeSource = SourceId('home-account');
      const homeOther = SourceId('home-other');
      const peerSource = SourceId('peer-account');
      const peerOther = SourceId('peer-other');
      for (final (db, source, account) in [
        (localDb, homeSource, 'account'),
        (localDb, homeOther, 'other'),
        (peerDb, peerSource, 'account'),
        (peerDb, peerOther, 'other'),
      ]) {
        _saveBaiduAccount(db, source, account);
      }
      final accountKey = sha256
          .convert(utf8.encode('baidu:account'))
          .toString();
      expect(
        local.recordBaiduUpload(
          doc.id,
          BaiduUploadedReplica(accountKey: accountKey, fsid: '11'),
        ),
        isTrue,
      );
      final store = SqliteDocumentStore(localDb);
      final old = _baiduReplica(doc.id, homeSource, '11');
      final replacement = _baiduReplica(doc.id, homeSource, '22');
      final alternative = _baiduReplica(doc.id, homeOther, '11');
      for (final replica in [old, replacement, alternative]) {
        store.saveReplica(replica);
      }
      local.updateProgress(
        DocumentProgress(
          documentId: doc.id,
          pageId: doc.pages.last.id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
      final staleLibrary = local.exportLibraryEntries().toList();
      final staleReferences = local.exportRemoteReferences();
      expect(staleReferences, hasLength(3));
      final authorized = {
        ('baidu', 'account'): peerSource,
        ('baidu', 'other'): peerOther,
      };
      peer.mergeLibraryEntries(staleLibrary);
      expect(peer.organizationDocumentAliases(), {
        doc.id.value: peerBook.document.id.value,
      });
      expect(peer.mergeRemoteReferences(staleReferences), 3);
      expect(peer.reconcileRemoteReferences(authorized), 3);
      expect(peer.entries.single.baiduUpload?.fsid, '11');

      expect(
        local.commitOrganizationChanges(
          () => local.relocateBaiduReplica(
            previous: old,
            verified: doc,
            location: replacement.locator,
            size: 42,
            revision: 'verified-version',
          ),
          notify: false,
        ),
        isTrue,
      );
      final moved = local.exportRemoteRelocations().single;
      expect(moved.previousFileId, '11');
      expect(moved.destination.revision, 'verified-version');
      expect(
        store.replicasForDocument(doc.id).map((item) => item.id),
        unorderedEquals([original.replica!.id, replacement.id, alternative.id]),
      );
      expect(local.entries.single.baiduUpload?.fsid, '22');
      expect(local.entries.single.progress?.pageId, doc.pages.last.id);
      expect(
        local.pagesForDocument(doc.id).map((page) => page.id),
        doc.pages.map((page) => page.id),
      );

      expect(peer.mergeRemoteRelocations([moved]), 1);
      expect(peer.mergeRemoteRelocations([moved]), 0);
      peer.mergeLibraryEntries(staleLibrary);
      expect(peer.mergeRemoteReferences(staleReferences), 0);
      peer.reconcileRemoteReferences(authorized);
      final replicas = SqliteDocumentStore(
        peerDb,
      ).replicasForDocument(peerBook.document.id);
      expect(
        replicas
            .where((replica) => replica.kind == DocumentReplicaKind.remote)
            .map((replica) => (replica.sourceId, replica.location)),
        unorderedEquals([(peerSource, 'file:22'), (peerOther, 'file:11')]),
      );
      expect(peer.entries.single.baiduUpload?.fsid, '22');
      expect(
        peer
            .exportRemoteReferences()
            .singleWhere((ref) => ref.accountId == 'account')
            .revision,
        'verified-version',
      );
      expect(
        peer.exportRemoteRelocations().single.documentId,
        peerBook.document.id,
      );
      expect(peerDb.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test(
    'receives a move chain out of order and allows an explicitly verified move back',
    () {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      final book = _local('book', original: '/first.cbz');
      catalog.add(book);
      final doc = book.document;
      const source = SourceId('account');
      _saveBaiduAccount(db, source, 'account');
      final store = SqliteDocumentStore(db);
      final first = _baiduReplica(doc.id, source, '11');
      store.saveReplica(first);
      LibraryRemoteRelocation move(String old, String current, int day) =>
          LibraryRemoteRelocation(
            id: 'move-$day',
            documentId: doc.id,
            accountId: 'account',
            previousFileId: old,
            fileId: current,
            format: doc.format,
            fingerprint: doc.fingerprint!,
            pageCount: doc.pageCount,
            updatedAt: DateTime.utc(2026, 1, day),
            size: day,
            revision: 'version-$day',
          );
      final invalid = LibraryRemoteRelocation(
        id: 'invalid',
        documentId: doc.id,
        accountId: 'account',
        previousFileId: '11',
        fileId: '44',
        format: doc.format,
        fingerprint: _differentFingerprint,
        pageCount: doc.pageCount,
        updatedAt: DateTime.utc(2026, 1, 4),
      );
      final toSecond = move('11', '22', 1);
      final toThird = move('22', '33', 2);
      final back = move('33', '11', 3);
      expect(catalog.mergeRemoteRelocations([invalid]), 0);
      expect(catalog.mergeRemoteRelocations([toThird]), 1);
      expect(catalog.mergeRemoteRelocations([back]), 1);
      expect(catalog.mergeRemoteRelocations([toSecond]), 1);
      expect(
        catalog.mergeRemoteReferences([
          toSecond.destination,
          toThird.destination,
        ]),
        0,
      );
      catalog.reconcileRemoteReferences({('baidu', 'account'): source});
      final current = catalog.exportRemoteReferences().single;
      expect(current.fileId, '11');
      expect(current.revision, 'version-3');
      expect(
        store.replicasForDocument(doc.id).map((replica) => replica.location),
        unorderedEquals(['/managed/book.cbz', 'file:11']),
      );
      expect(catalog.exportRemoteRelocations().map((event) => event.id), [
        'move-1',
        'move-2',
        'move-3',
      ]);
    },
  );

  test('an uploaded copy binds to the matching account on each Mac', () {
    final localDb = sqlite3.openInMemory();
    final peerDb = sqlite3.openInMemory();
    final local = SqliteLibraryCatalog(localDb);
    final peer = SqliteLibraryCatalog(peerDb);
    addTearDown(local.close);
    addTearDown(peer.close);
    final book = _local('book', original: '/books/first.cbz');
    final id = book.document.id;
    local.add(book);
    expect(peer.mergeLibraryEntries(local.exportLibraryEntries()), 1);
    expect(peer.entries.single.isSyncedOnly, isTrue);

    final link = BaiduUploadedReplica(accountKey: 'a' * 64, fsid: '12345');
    var writes = 0;
    local.onLocalLibraryChanged = () => writes++;
    expect(local.recordBaiduUpload(id, link), isTrue);
    expect(local.recordBaiduUpload(id, link), isTrue);
    expect(writes, 1);
    expect(
      local.reconcileBaiduUploads({link.accountKey: const SourceId('a')}),
      1,
    );
    expect(local.entries.single.replica?.id, book.replica?.id);

    expect(peer.mergeLibraryEntries(local.exportLibraryEntries()), 1);
    expect(peer.entries.single.baiduUpload, link);
    expect(peer.reconcileBaiduUploads({'b' * 64: const SourceId('other')}), 0);
    expect(peer.entries.single.replica, isNull);
    expect(peer.entries.single.isSyncedOnly, isTrue);

    final connected = {link.accountKey: const SourceId('peer-account')};
    expect(peer.reconcileBaiduUploads(connected), 1);
    expect(peer.reconcileBaiduUploads(connected), 0);
    final synced = peer.entries.single;
    expect(synced.document.id, id);
    expect(synced.document.fingerprint, book.document.fingerprint);
    expect(synced.isSyncedOnly, isFalse);
    expect(synced.replica?.kind, DocumentReplicaKind.remote);
    expect(synced.replica?.sourceId, const SourceId('peer-account'));
    expect(synced.replica?.location, 'file:12345');
    expect(peer.exportLibraryEntries(), isEmpty);

    final exported = peer.exportLibraryEntries(includeSynced: true).single;
    expect(exported.document.id, id);
    expect(exported.document.fingerprint, book.document.fingerprint);
    expect(exported.originLocations, ['/books/first.cbz']);
    expect(exported.baiduUpload, link);
    expect(exported.replica, isNull);
    expect(exported.document.pages, isEmpty);
    expect(exported.series.coverUri, isNull);

    expect(peer.reconcileBaiduUploads({}), 1);
    expect(peer.entries.single.replica, isNull);
    expect(peer.entries.single.isSyncedOnly, isTrue);
    expect(peer.entries.single.baiduUpload, link);
    expect(
      peer.exportLibraryEntries(includeSynced: true).single.document.id,
      id,
    );
    expect(peer.reconcileBaiduUploads(connected), 1);
    peer.permanentlyDeleteLibraryDocument(id);
    expect(peer.reconcileBaiduUploads(connected), 0);
    expect(peer.mergeLibraryEntries(local.exportLibraryEntries()), 0);
    expect(peer.recordBaiduUpload(id, link), isFalse);
    expect(peer.entries, isEmpty);
    expect(peer.exportLibraryEntries(includeSynced: true), isEmpty);
    expect(peer.exportLibraryDeletions(), [id]);
  });

  test('v15 backfills durable known locations and skips offline copies', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    addTearDown(catalog.close);
    final local = _local('old-local', original: '/old/original.cbz');
    catalog.add(local);
    final remote = _remote('old-remote');
    catalog.importRemote(remote, beforeCommit: () {});
    final replicas = SqliteDocumentStore(database);
    replicas.saveReplica(
      DocumentReplica(
        id: const DocumentReplicaId('offline-old'),
        documentId: remote.document.id,
        sourceId: const SourceId('local'),
        location: '/managed/old-download.cbz',
        kind: DocumentReplicaKind.managedLocal,
      ),
    );
    database.execute('DROP TABLE library_import_locations');
    database.execute('DROP TABLE library_synced_documents');
    database.execute('DROP TABLE library_synced_aliases');
    database.execute('DROP TABLE library_deleted_documents');
    database.execute('PRAGMA user_version = 15');

    final migrated = SqliteLibraryCatalog(database);
    expect(
      database.select('PRAGMA user_version').single[0],
      comicNotesSchemaVersion,
    );
    replicas.removeReplica(local.replica!.id);
    replicas.removeReplica(const DocumentReplicaId('offline-old'));
    final records = {
      for (final record in migrated.exportLibraryEntries())
        record.document.id: record,
    };
    expect(records[local.document.id]!.originLocations, [
      '/managed/old-local.cbz',
    ]);
    expect(records[remote.document.id]!.originLocations, ['webdav:/comic.cbz']);
    expect(records[remote.document.id]!.document.pageCount, 0);
    expect(database.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('missing local copy leaves an exportable, attachable book', () {
    final sourceDb = sqlite3.openInMemory();
    final source = SqliteLibraryCatalog(sourceDb);
    addTearDown(source.close);
    final imported = _local('book', original: '/books/selected.cbz');
    source.add(imported);
    source.updateProgress(
      DocumentProgress(
        documentId: imported.document.id,
        pageId: imported.document.pages.last.id,
        pageIndex: 1,
        updatedAt: DateTime.utc(2026),
        completed: true,
      ),
    );
    SqliteDocumentStore(sourceDb).removeReplica(imported.replica!.id);
    final snapshot = source.exportLibraryEntries().single;
    expect(snapshot.replica, isNull);
    expect(snapshot.series.coverUri, isNull);
    expect(snapshot.document.pages, isEmpty);
    expect(snapshot.originLocations, ['/books/selected.cbz']);

    final directory = Directory.systemTemp.createTempSync('library-mirror-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/library.sqlite';
    var peerDb = sqlite3.open(path);
    var peer = SqliteLibraryCatalog(peerDb);
    // The database itself must ignore incoming replicas, even for a caller
    // passing a full entry rather than a sanitized transport record.
    expect(peer.mergeLibraryEntries([imported]), 1);
    expect(peer.mergeLibraryEntries([snapshot]), 0);
    expect(peer.mergeReadingProgress(source.exportReadingProgress()), 1);
    peer.close();

    peerDb = sqlite3.open(path);
    peer = SqliteLibraryCatalog(peerDb);
    addTearDown(peer.close);
    final missing = peer.entries.single;
    expect(missing.isSyncedOnly, isTrue);
    expect(missing.originLocations, ['/books/selected.cbz']);
    expect(missing.progress?.completed, isTrue);
    expect(
      SqliteDocumentStore(peerDb).replicasForDocument(imported.document.id),
      isEmpty,
    );
    expect(peer.exportLibraryEntries(), isEmpty);

    final wrongEdition = _local(
      'wrong',
      original: '/peer/wrong.cbz',
      fingerprint: _differentFingerprint,
    );
    expect(
      peer.attachSyncedLocalFile(wrongEdition, target: imported.document.id),
      isNull,
    );
    final selected = _local('verified', original: '/peer/selected.cbz');
    expect(peer.attachSyncedLocalFile(selected), imported.document.id);
    final attached = peer.entries.single;
    expect(attached.isSyncedOnly, isFalse);
    expect(attached.replica?.location, '/managed/verified.cbz');
    expect(attached.originLocations, [
      '/books/selected.cbz',
      '/peer/selected.cbz',
    ]);
    expect(attached.progress?.pageId, selected.document.pages.last.id);
    expect(attached.publication.id, imported.publication.id);

    final replacement = _local('replacement', original: '/peer/new-path.cbz');
    SqliteDocumentStore(peerDb).removeReplica(attached.replica!.id);
    expect(
      peer.attachSyncedLocalFile(replacement, target: attached.document.id),
      attached.document.id,
    );
    expect(
      peer.entries.single.progress?.pageId,
      selected.document.pages.last.id,
    );
    expect(
      peer.entries.single.document.pages.last.id,
      selected.document.pages.last.id,
    );
  });

  test(
    'deduplicated IDs retire together and stale manifests cannot revive them',
    () {
      final source = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(source.close);
      final peerDb = sqlite3.openInMemory();
      final peer = SqliteLibraryCatalog(peerDb);
      addTearDown(peer.close);
      final original = _local('source', original: '/source/book.cbz');
      final own = _local('peer', original: '/peer/book.cbz');
      source.add(original);
      peer.add(own);
      final notes = SqliteAnnotationStore(peerDb);
      notes.save(
        Annotation(
          id: 'saved-note',
          documentId: own.document.id,
          pageId: own.document.pages.first.id,
          kind: AnnotationKind.pageNote,
          body: 'An existing note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      );
      final stale = source.exportLibraryEntries().toList();
      expect(peer.mergeLibraryEntries(stale), 1);
      expect(peer.entries.single.document.id, own.document.id);
      expect(peer.entries.single.originLocations, [
        '/peer/book.cbz',
        '/source/book.cbz',
      ]);
      expect(peer.entries.single.replica!.id, own.replica!.id);

      source.permanentlyDeleteLibraryDocument(original.document.id);
      expect(peer.mergeLibraryDeletions(source.exportLibraryDeletions()), 2);
      expect(peer.entries, isEmpty);
      expect(peer.exportLibraryEntries(), isEmpty);
      expect(peer.exportLibraryDeletions().toSet(), {
        own.document.id,
        original.document.id,
      });
      expect(peer.mergeLibraryEntries(stale), 0);
      expect(peer.mergeLibraryEntries([own]), 0);
      expect(peerDb.select('SELECT * FROM library_import_locations'), isEmpty);
      expect(
        notes.forDocument(own.document.id).single.body,
        'An existing note',
      );
      expect(
        SqliteDocumentStore(
          peerDb,
        ).replicasForDocument(own.document.id).single.id,
        own.replica!.id,
      );
      expect(peerDb.select('PRAGMA foreign_key_check'), isEmpty);

      final newPeer = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(newPeer.close);
      newPeer.mergeLibraryDeletions(peer.exportLibraryDeletions());
      expect(newPeer.mergeLibraryEntries(stale), 0);
      peer.add(_local('deliberate-reimport', original: '/peer/book.cbz'));
      expect(newPeer.mergeLibraryEntries(peer.exportLibraryEntries()), 1);
      expect(
        newPeer.entries.single.document.id,
        const DocumentId('deliberate-reimport'),
      );
    },
  );

  test('retiring a remote entry frees its original locator for reimport', () {
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    final original = _remote('original');
    catalog.importRemote(original, beforeCommit: () {});
    final exported = catalog.exportLibraryEntries().toList();
    final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(peer.close);
    expect(peer.mergeLibraryEntries(exported), 1);
    expect(peer.entries.single.document.pageCount, 0);
    expect(peer.entries.single.replica, isNull);

    catalog.permanentlyDeleteLibraryDocument(original.document.id);
    expect(
      catalog.findRemote(original.replica.sourceId, original.replica.locator),
      isNull,
    );
    final again = _remote('again');
    expect(catalog.importRemote(again, beforeCommit: () {}).created, isTrue);
    expect(catalog.entries.single.document.id, again.document.id);
    expect(peer.mergeLibraryDeletions(catalog.exportLibraryDeletions()), 1);
    expect(peer.mergeLibraryEntries(exported), 0);
    expect(peer.mergeLibraryEntries(catalog.exportLibraryEntries()), 1);
    expect(peer.entries.single.document.id, again.document.id);
  });

  test('binds duplicate pending remote imports received in one exchange', () {
    final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(peer.close);
    final entries = [
      for (final id in ['device-a-doc', 'device-b-doc'])
        _remote(id).entry(Series(id: SeriesId('series-$id'), title: 'Series')),
    ];
    final references = [
      for (final entry in entries)
        LibraryRemoteReference(
          documentId: entry.document.id.value,
          provider: 'baidu',
          accountId: 'same-account',
          fileId: '42',
          size: 4096,
          revision: 'same-version',
        ),
    ];

    peer.mergeLibraryEntries(
      entries,
      portableReferences: {
        for (final reference in references)
          DocumentId(reference.documentId): [reference],
      },
    );
    expect(peer.entries.single.document.id, entries.first.document.id);
    expect(peer.organizationDocumentAliases(), {
      entries.last.document.id.value: entries.first.document.id.value,
    });
    expect(peer.mergeRemoteReferences(references), 1);
    expect(
      peer.reconcileRemoteReferences({
        ('baidu', 'same-account'): const SourceId('receiving-account'),
      }),
      1,
    );
    final restored = peer.entries.single;
    expect(restored.replica?.locator, SourceLocator('file:42'));
    expect(restored.document.expectedRemoteSize, 4096);
    expect(restored.document.expectedRemoteRevision, 'same-version');
  });

  test('keeps pending copies with different remote versions separate', () {
    final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(peer.close);
    final entries = [
      for (final id in ['old-version', 'new-version'])
        _remote(id).entry(Series(id: SeriesId('series-$id'), title: 'Series')),
    ];
    final references = [
      for (final entry in entries)
        LibraryRemoteReference(
          documentId: entry.document.id.value,
          provider: 'baidu',
          accountId: 'same-account',
          fileId: '42',
          size: 4096,
          revision: entry.document.id.value,
        ),
    ];

    peer.mergeLibraryEntries(
      entries,
      portableReferences: {
        for (final reference in references)
          DocumentId(reference.documentId): [reference],
      },
    );
    expect(peer.entries, hasLength(2));
    expect(peer.organizationDocumentAliases(), isEmpty);
    expect(peer.mergeRemoteReferences(references), 2);
    expect(
      peer.reconcileRemoteReferences({
        ('baidu', 'same-account'): const SourceId('receiving-account'),
      }),
      0,
    );
  });

  test(
    'Quark local references cannot merge, alias or authorize a peer book',
    () {
      final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(peer.close);
      const account = 'local:00000000-0000-4000-8000-000000000001';
      final references = [
        for (final id in ['quark-one', 'quark-two'])
          LibraryRemoteReference(
            documentId: id,
            provider: 'quark',
            accountId: account,
            fileId: 'same-file',
            size: 4096,
            revision: 'mtime:1788659123000',
          ),
      ];
      peer.mergeLibraryEntries(
        [
          for (final reference in references)
            _remote(reference.documentId).entry(
              Series(
                id: SeriesId('series-${reference.documentId}'),
                title: 'Series',
              ),
            ),
        ],
        portableReferences: {
          for (final reference in references)
            DocumentId(reference.documentId): [reference],
        },
      );
      expect(peer.entries, hasLength(2));
      expect(peer.organizationDocumentAliases(), isEmpty);
      expect(peer.mergeRemoteReferences(references), 0);
      expect(
        peer.reconcileRemoteReferences({
          ('quark', account): const SourceId('local-quark'),
        }),
        0,
      );
      expect(peer.exportRemoteReferences(), isEmpty);
    },
  );

  test('Verified Quark moves on a local source stay on that source', () {
    final db = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(db);
    addTearDown(catalog.close);
    final now = DateTime.utc(2026);
    final original = SourceLocator('quark:file/old');
    final moved = SourceLocator('quark:file/new');
    const origin = SourceId('local-quark-origin');
    const other = SourceId('local-quark-other');
    for (final (id, suffix) in [(origin, '1'), (other, '2')]) {
      SqliteSourceAccountStore(db).save(
        SourceAccount(
          id: id,
          provider: 'quark',
          accountId: 'local:00000000-0000-4000-8000-00000000000$suffix',
          authProfileId: quarkLocalAuthProfileId,
          displayName: 'Quark local',
          credentialRef: 'fixture-quark-$suffix',
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    final entry = _local('quark-local', original: original.value);
    DocumentReplica replica(SourceId source) => DocumentReplica(
      id: const DocumentReplicaId('quark-local-replica'),
      documentId: entry.document.id,
      sourceId: source,
      locator: original,
      kind: DocumentReplicaKind.remote,
    );
    catalog.add(
      LibraryEntry(
        series: entry.series,
        publication: entry.publication,
        document: entry.document,
        replica: replica(origin),
      ),
    );
    bool relocate(
      SourceId source,
      void Function() beforeCommit, {
      Document? verified,
    }) => catalog.relocateQuarkReplica(
      previous: replica(source),
      verified: verified ?? entry.document,
      destination: SourceStat(
        locator: moved,
        kind: SourceEntryKind.file,
        size: 4096,
        revision: 'mtime:1788659123000',
      ),
      beforeCommit: beforeCommit,
    );
    expect(relocate(other, () => fail('wrong source reached commit')), isFalse);
    expect(
      relocate(
        origin,
        () => fail('different fingerprint reached commit'),
        verified: _local(
          'quark-local',
          original: original.value,
          fingerprint: _differentFingerprint,
        ).document,
      ),
      isFalse,
    );
    expect(
      () => relocate(origin, () => throw StateError('revoked')),
      throwsStateError,
    );
    expect(catalog.entries.single.replica?.locator, original);
    expect(relocate(origin, () {}), isTrue);
    final result = catalog.entries.single.replica;
    expect(result?.sourceId, origin);
    expect(result?.locator, moved);
    expect(catalog.exportRemoteReferences(), isEmpty);
    expect(catalog.exportRemoteRelocations(provider: 'quark'), isEmpty);
  });

  test(
    'Quark pending references require version evidence and exact account',
    () {
      final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
      addTearDown(peer.close);
      const fid = 'book/巻:% #';
      final accountA = 'uid-sha256:${'a' * 64}';
      final accountB = 'uid-sha256:${'b' * 64}';
      final references = [
        LibraryRemoteReference(
          documentId: 'quark-a',
          provider: 'quark',
          accountId: accountA,
          fileId: fid,
          size: 4096,
        ),
        LibraryRemoteReference(
          documentId: 'quark-b',
          provider: 'quark',
          accountId: accountB,
          fileId: fid,
          size: 4096,
          revision: 'mtime:1788659123000',
        ),
      ];
      peer.mergeLibraryEntries(
        [
          for (final ref in references)
            _remote(ref.documentId).entry(
              Series(id: SeriesId('series-${ref.documentId}'), title: 'Series'),
            ),
        ],
        portableReferences: {
          for (final ref in references) DocumentId(ref.documentId): [ref],
        },
      );
      expect(peer.entries, hasLength(2));
      expect(peer.organizationDocumentAliases(), isEmpty);
      expect(peer.mergeRemoteReferences(references), 2);
      final authorized = {
        ('quark', accountA): const SourceId('local-quark-a'),
        ('quark', accountB): const SourceId('local-quark-b'),
      };
      expect(peer.reconcileRemoteReferences(authorized), 1);
      expect(peer.browseDocument(const DocumentId('quark-a'))?.replica, isNull);
      final bound = peer.browseDocument(const DocumentId('quark-b'))!;
      expect(bound.replica?.sourceId, const SourceId('local-quark-b'));
      expect(bound.replica?.location, references.last.locator);
      expect(bound.document.expectedRemoteSize, 4096);
      expect(bound.document.expectedRemoteRevision, 'mtime:1788659123000');
      expect(peer.reconcileRemoteReferences({}), 1);
      expect(peer.exportRemoteReferences().map((ref) => ref.fileId), [
        fid,
        fid,
      ]);
    },
  );
}
