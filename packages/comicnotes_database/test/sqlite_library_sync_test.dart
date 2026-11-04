import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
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

void main() {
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
}
