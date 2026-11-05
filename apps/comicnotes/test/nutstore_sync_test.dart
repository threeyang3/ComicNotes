import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/library/local_import_removal.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes/features/upload/baidu_import_upload.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

const _directory = '/dav/Sync/Manjian Sync/';
final _target = SourceLocator('webdav:/Sync/');
const _document = DocumentId('volume-1');
const _series = SeriesId('series-1');
const _publication = PublicationId('publication-1');
const _davUser = 'fixture@example.com';
const _davPassword = 'fixture-webdav-password';
const _baiduCredentialRef = 'local/keychain/baidu-ref';
const _origin = '/first-device/original/volume.cbz';

// Frozen v1 payload. Keep it independent of the production serializers.
const _historicalV1 = '''{
  "version": 1,
  "notes": {
    "format": "manjian-notes-sync", "version": 1,
    "records": [{"note": {
      "id": "legacy-note", "documentId": "legacy-volume", "pageId": "legacy-page",
      "publicationId": "legacy-publication", "pageIndex": 1,
      "kind": "bookmark", "body": "旧版笔记正文", "title": "旧版笔记标题",
      "reviewStatus": "organized", "deletedAt": null, "source": null,
      "region": null, "style": {"color": 4284724893, "strokeWidth": 2.0, "opacity": 1.0},
      "tags": ["旧标签"], "coordinateSpaceVersion": 1,
      "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-02T00:00:00.000Z"
    }}],
    "deleted": ["already-deleted-note"]
  },
  "reading": {
    "version": 1,
    "progress": [["cbz", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", 2, 1, true, "2026-11-02T00:00:00.000Z"]],
    "library": [{
      "series": {"id": "legacy-series", "title": "旧版漫画", "author": null,
        "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-01T00:00:00.000Z"},
      "publication": {"id": "legacy-publication", "title": "第一卷", "type": "volume",
        "number": 1, "sortOrder": 0, "releaseDate": null},
      "document": {"id": "legacy-volume", "format": "cbz", "title": null, "pageCount": 2,
        "fingerprint": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-01T00:00:00.000Z"},
      "edition": null, "editionIsManual": false, "locations": ["/legacy/第一卷.cbz"]
    }],
    "libraryDeleted": ["already-deleted-volume"]
  },
  "accounts": [{"provider": "baidu", "accountId": "123456", "authProfileId": "development:fixture", "displayName": "旧版网盘"}]
}''';
const _oldFile =
    '${_directory}manjian-progress-00000000-0000-4000-8000-000000000001.json';

void main() {
  test('restores and republishes a frozen v1 snapshot', () async {
    final temp = await Directory.systemTemp.createTemp('nutstore-v1-');
    addTearDown(() => temp.delete(recursive: true));
    final dav = await _DavFixture.start();
    dav.files[_oldFile] = utf8.encode(_historicalV1);
    final receiver = _device(temp, dav.endpoint, 'receiver');
    await receiver.chooseFolder(const SourceId('receiver'), _target);

    expect(receiver.message, isNull);
    final book = receiver.catalog.entries.single;
    expect(book.document.id, const DocumentId('legacy-volume'));
    expect(book.progress?.pageIndex, 1);
    expect(book.originLocations, ['/legacy/第一卷.cbz']);
    expect(receiver.catalog.exportLibraryDeletions(), [
      const DocumentId('already-deleted-volume'),
    ]);
    final note = receiver.notes.store.noteForSync(
      const AnnotationId('legacy-note'),
    );
    expect(note?.body, '旧版笔记正文');
    expect(note?.title, '旧版笔记标题');
    expect(note?.tags, ['旧标签']);
    expect(
      receiver.notes.store.permanentDeletions(),
      contains(const AnnotationId('already-deleted-note')),
    );
    expect(
      receiver.accounts.all().any((row) => row.displayName == '旧版网盘'),
      isTrue,
    );
    expect(utf8.decode(dav.files[_oldFile]!), _historicalV1);

    // Only the receiver's published snapshot remains accessible to a third Mac.
    dav.files.remove(_oldFile);
    final third = _device(temp, dav.endpoint, 'third');
    await third.chooseFolder(const SourceId('third'), _target);
    expect(third.message, isNull);
    expect(third.catalog.entries.single.originLocations, book.originLocations);
    expect(third.notes.store.noteForSync(note!.id)?.toJson(), note.toJson());
  });

  test(
    'unknown and damaged snapshots leave published and local data intact',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-invalid-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      dav.files[_oldFile] = utf8.encode(_historicalV1);
      final receiver = _device(temp, dav.endpoint, 'receiver');
      await receiver.chooseFolder(const SourceId('receiver'), _target);
      final ownPath = dav.files.keys.singleWhere((path) => path != _oldFile);
      final ownBytes = dav.files[ownPath]!.toList();
      final moves = dav.moves;
      final lastSyncedAt = receiver.lastSyncedAt;
      const id = AnnotationId('legacy-note');
      final original = receiver.notes.store.noteForSync(id)!.toJson();
      final damaged = _historicalV1
          .replaceFirst('"title": "旧版笔记标题",', '')
          .replaceAll('2026-11-02T00:00:00.000Z', '2026-11-03T00:00:00.000Z');
      final future = _historicalV1.replaceFirst('"version": 1', '"version": 2');
      final futureField = _historicalV1.replaceFirst(
        '"title": "旧版笔记标题",',
        '"title": "旧版笔记标题", "newTitle": "future",',
      );
      final conflict = _historicalV1.replaceFirst(
        '"libraryDeleted": ["already-deleted-volume"]',
        '"libraryDeleted": ["legacy-volume"]',
      );
      final malformedAccounts = _historicalV1.replaceFirst(
        '"displayName": "旧版网盘"',
        '"displayName": 42',
      );
      for (final payload in [
        damaged,
        future,
        futureField,
        conflict,
        malformedAccounts,
      ]) {
        dav.files[_oldFile] = utf8.encode(payload);
        await receiver.syncNow();
        expect(receiver.message, contains('同步已暂停'), reason: payload);
        expect(receiver.notes.store.noteForSync(id)?.toJson(), original);
        expect(
          receiver.catalog.entries.single.document.id,
          const DocumentId('legacy-volume'),
        );
        expect(receiver.lastSyncedAt, lastSyncedAt);
        expect(dav.files[ownPath], ownBytes);
        expect(utf8.decode(dav.files[_oldFile]!), payload);
        expect(dav.moves, moves);
      }

      dav.files[_oldFile] = utf8.encode(_historicalV1);
      dav.files[ownPath] = utf8.encode(future);
      await receiver.syncNow();
      expect(receiver.message, contains('同步已暂停'));
      expect(utf8.decode(dav.files[ownPath]!), future);
      expect(dav.moves, moves);
    },
  );

  test(
    'V2 propagates organization edits, cover bytes, and durable removals',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-organization-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'catalog-a');
      final b = _device(temp, dav.endpoint, 'catalog-b');
      final dbA = (a.accounts as SqliteSourceAccountStore).database;
      final dbB = (b.accounts as SqliteSourceAccountStore).database;
      final linksA = SeriesRelatedLinksStore(
        dbA,
        onChanged: a.catalog.organizationDidChange,
      );
      final linksB = SeriesRelatedLinksStore(dbB);
      final discoveryA = DiscoveryStore(
        dbA,
        onOrganizationChanged: a.catalog.organizationDidChange,
      );
      final discoveryB = DiscoveryStore(dbB);
      final publicationA = WikipediaPublicationService(dbA);
      final publicationB = WikipediaPublicationService(dbB);
      final now = DateTime.utc(2026, 11, 5);
      final series = Series(
        id: _series,
        title: 'Original',
        createdAt: now,
        updatedAt: now,
      );
      a.catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: _publication,
            seriesId: _series,
            title: 'Volume 1',
            number: 1,
          ),
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 2,
            fingerprint: 'a' * 64,
          ),
        ),
      );
      await a.chooseFolder(const SourceId('catalog-a'), _target);
      await b.chooseFolder(const SourceId('catalog-b'), _target);
      expect(b.catalog.entries.single.series.title, 'Original');

      final cachedCover = await Directory(
        '${temp.path}/catalog-a/metadata-covers',
      ).create();
      final cover = File('${cachedCover.path}/chosen.png');
      final pixels = image.encodePng(image.Image(width: 5, height: 7));
      await cover.writeAsBytes(pixels);

      a.catalog.saveSeries(
        Series(
          id: _series,
          title: 'Revised title',
          author: 'Revised author',
          originalTitle: '原題',
          sortTitle: 'Title, Revised',
          coverUri: cover.uri,
          createdAt: series.createdAt,
        ),
      );
      dbA.execute(
        "UPDATE publications SET number=8, release_date=?, cover_uri=? WHERE id=?",
        [now.toIso8601String(), cover.uri.toString(), _publication.value],
      );
      a.catalog.saveDocumentEdition(_document, 'Deluxe');
      const shelf = ShelfId('shared-shelf');
      a.catalog.saveShelf(
        Shelf(id: shelf, title: 'Reading', sortOrder: 4),
        initialSeries: _series,
      );
      a.catalog.setDocumentOnShelf(shelf, _document, true);
      a.catalog.setShelfExclusion(shelf, _document, true);
      a.catalog.setWantToRead(_series, true);
      final link = linksA.add(
        _series,
        url: 'https://example.com/book?edition=2#volume8',
        label: 'Deluxe source',
      );
      discoveryA.applyMetadata(_series.value, {
        'id': 123,
        'name': 'Source',
        'author': 'Automated author',
        'tags': ['Adventure'],
      });
      final moegirl = Uri.parse('https://zh.moegirl.org.cn/漫画');
      publicationA.setMoegirlLink(_series.value, moegirl);
      final range = WikipediaPublicationRange(
        section: ['出版書籍'],
        headers: ['日本', '發售日期'],
        records: [
          const WikipediaVolumeRecord(
            volume: 1,
            status: WikipediaVolumeStatus.released,
            date: '2026-01-01',
          ),
        ],
        anchor: '出版書籍',
      );
      publicationA.save(
        _series.value,
        WikipediaPublicationPreview(
          page: const WikipediaPageIdentity(pageId: 81, title: '漫画'),
          revision: 312,
          fetchedAt: now,
          result: WikipediaPublicationParse(ranges: [range], reasons: []),
        ),
        range: range,
        userLabel: '普通版',
      );
      await a.syncNow();
      await b.syncNow();

      var mirrored = b.catalog.entries.single;
      expect(b.message, isNull);
      expect(mirrored.series.title, 'Revised title');
      expect(mirrored.series.author, 'Revised author');
      expect(mirrored.series.originalTitle, '原題');
      expect(mirrored.series.sortTitle, 'Title, Revised');
      expect(mirrored.publication.number, 8);
      expect(mirrored.publication.releaseDate, now);
      expect(mirrored.edition, 'Deluxe');
      expect(mirrored.editionIsManual, isTrue);
      expect(b.catalog.shelves.single.sortOrder, 4);
      expect(b.catalog.seriesOnShelf(shelf).single.id, _series);
      expect(b.catalog.documentsOnShelf(shelf), {_document});
      expect(b.catalog.excludedFromShelf(shelf), {_document});
      expect(b.catalog.wantToReadSeriesIds, {_series});
      expect(linksB.linksFor(_series).single.url, link.url);
      expect(discoveryB.metadata(_series.value)?['tags'], ['Adventure']);
      expect(publicationB.moegirlLink(_series.value), moegirl);
      final reference = publicationB.reference(_series.value)!;
      expect(reference.page.pageId, 81);
      expect(reference.revision, 312);
      expect(reference.range?.records.single.date, '2026-01-01');
      expect(reference.userLabel, '普通版');
      expect(mirrored.replica, isNull);
      expect(mirrored.series.coverUri?.toString(), isNot(cover.uri.toString()));
      expect(
        await File.fromUri(mirrored.series.coverUri!).readAsBytes(),
        pixels,
      );
      expect(
        await File.fromUri(mirrored.publication.coverUri!).readAsBytes(),
        pixels,
      );
      expect(
        dav.files.values.any(
          (bytes) =>
              utf8.decode(bytes, allowMalformed: true).contains(cover.path),
        ),
        isFalse,
      );

      final stale = _device(temp, dav.endpoint, 'catalog-stale');
      await stale.chooseFolder(const SourceId('catalog-stale'), _target);
      final aBook = a.catalog.entries.single;
      final bBook = b.catalog.entries.single;
      a.catalog.saveSeries(
        Series(
          id: _series,
          title: 'A title',
          author: aBook.series.author,
          originalTitle: aBook.series.originalTitle,
          sortTitle: aBook.series.sortTitle,
          coverUri: aBook.series.coverUri,
          createdAt: aBook.series.createdAt,
        ),
      );
      b.catalog.saveSeries(
        Series(
          id: _series,
          title: bBook.series.title,
          author: null,
          originalTitle: bBook.series.originalTitle,
          sortTitle: bBook.series.sortTitle,
          coverUri: bBook.series.coverUri,
          createdAt: bBook.series.createdAt,
        ),
      );
      b.catalog.setWantToRead(_series, false);
      b.catalog.setDocumentOnShelf(shelf, _document, false);
      b.catalog.setShelfExclusion(shelf, _document, false);
      linksB.remove(_series, link.id);
      discoveryB.removeMetadata(_series.value);
      publicationB.remove(_series.value);
      publicationB.setMoegirlLink(_series.value, null);
      b.catalog.saveDocumentEdition(_document, null);
      await a.syncNow();
      await b.syncNow();
      await a.syncNow();
      mirrored = a.catalog.entries.single;
      expect(a.organizationConflicts, isEmpty);
      expect(mirrored.series.title, 'A title');
      expect(mirrored.series.author, isNull);
      expect(mirrored.edition, isNull);
      expect(mirrored.editionIsManual, isTrue);
      expect(a.catalog.wantToReadSeriesIds, isEmpty);
      expect(a.catalog.documentsOnShelf(shelf), isEmpty);
      expect(a.catalog.excludedFromShelf(shelf), isEmpty);
      expect(linksA.linksFor(_series), isEmpty);
      expect(discoveryA.metadata(_series.value), isNull);
      expect(publicationA.moegirlLink(_series.value), isNull);
      expect(publicationA.reference(_series.value), isNull);
      discoveryA.applyMetadata(_series.value, {
        'id': 123,
        'author': 'automatic',
      });
      expect(a.catalog.entries.single.series.author, isNull);

      // Both writers observed the same base before editing the same field.
      a.catalog.saveShelf(Shelf(id: shelf, title: 'Shelf A', sortOrder: 4));
      b.catalog.saveShelf(Shelf(id: shelf, title: 'Shelf B', sortOrder: 4));
      await a.syncNow();
      await b.syncNow();
      final conflict = b.organizationConflicts.singleWhere(
        (row) => row.table == 'shelves' && row.field == 'title',
      );
      expect(conflict.values, unorderedEquals(['Shelf A', 'Shelf B']));
      b.resolveOrganizationConflict(
        conflict,
        conflict.values.indexOf('Shelf A'),
      );
      await b.syncNow();
      await a.syncNow();
      expect(a.organizationConflicts, isEmpty);
      expect(a.catalog.shelves.single.title, 'Shelf A');

      a.catalog.deleteShelf(shelf);
      await a.syncNow();
      await b.syncNow();
      await stale.syncNow();
      expect(a.catalog.entries.single.document.id, _document);
      expect(b.catalog.shelves, isEmpty);
      expect(stale.catalog.shelves, isEmpty);
    },
  );

  test(
    'V2 binds pending Baidu files only under the receiving account',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-baidu-binding-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'portable-a');
      final b = _device(temp, dav.endpoint, 'portable-b');
      const origin = SourceId('authorized-on-a');
      final locator = SourceLocator('file:9223372036854775806');
      final now = DateTime.utc(2026, 11, 5);
      final revision = 'a' * 32;
      void saveAccount(
        NutstoreSyncController device,
        SourceId id,
        String identity,
      ) {
        device.accounts.save(
          SourceAccount(
            id: id,
            provider: 'baidu',
            accountId: identity,
            authProfileId: 'development:fixture',
            displayName: 'Fixture Baidu',
            credentialRef: 'local/keychain/${id.value}',
            lifecycle: SourceLifecycle.configured,
            enabled: true,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }

      void authorize(NutstoreSyncController device, SourceId id) {
        final source = BaiduNetdiskStorageSource(
          id: id,
          credentials: StaticBaiduCredentialProvider('synthetic-only'),
        );
        addTearDown(source.dispose);
        device.registry.register(source);
      }

      saveAccount(a, origin, '12345');
      authorize(a, origin);
      a.catalog.importRemote(
        RemoteImport(
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 0,
            expectedRemoteRevision: revision,
            expectedRemoteSize: 4096,
          ),
          replica: DocumentReplica(
            id: const DocumentReplicaId('original-remote'),
            documentId: _document,
            sourceId: origin,
            locator: locator,
            kind: DocumentReplicaKind.remote,
          ),
          title: 'Remote volume',
          newSeriesTitle: 'Remote series',
          deferred: true,
          pages: const [],
        ),
        beforeCommit: () {},
      );
      await a.chooseFolder(const SourceId('portable-a'), _target);
      await b.chooseFolder(const SourceId('portable-b'), _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(b.catalog.entries.single.replica, isNull);
      expect(b.catalog.entries.single.document.needsPreparation, isTrue);

      const other = SourceId('different-baidu-identity');
      saveAccount(b, other, '67890');
      authorize(b, other);
      expect(b.catalog.entries.single.replica, isNull);
      final correct = b.accounts
          .all()
          .singleWhere((row) => row.accountId == '12345')
          .id;
      expect(correct, isNot(origin));
      authorize(b, correct);
      var entry = b.catalog.entries.single;
      expect(entry.replica?.sourceId, correct);
      expect(entry.replica?.locator, locator);
      expect(entry.document.expectedRemoteRevision, revision);
      expect(entry.document.expectedRemoteSize, 4096);
      b.registry.unregister(correct);
      entry = b.catalog.entries.single;
      expect(entry.replica, isNull);
      expect(entry.document.id, _document);
    },
  );

  test('Nutstore sync exchanges data between independent libraries', () async {
    final temp = await Directory.systemTemp.createTemp('nutstore-sync-');
    addTearDown(() => temp.delete(recursive: true));
    final dav = await _DavFixture.start();
    final a = _device(temp, dav.endpoint, 'first');
    final b = _device(temp, dav.endpoint, 'second');
    final now = DateTime.utc(2026, 11, 1);
    final documents = await Directory('${temp.path}/first/documents').create();
    final managed = await File(
      '${documents.path}/volume.cbz',
    ).writeAsBytes([1]);
    final fingerprint = 'a' * 64;
    const page = PageId('page-2');
    final note = Annotation(
      id: 'shared-note',
      documentId: _document.value,
      publicationId: _publication.value,
      pageId: page.value,
      pageIndex: 1,
      kind: AnnotationKind.region,
      region: NormalizedRect(.1, .1, .5, .5),
      title: 'Shared note',
      body: 'The bridge scene',
      createdAt: now,
      updatedAt: now,
    );
    final png = image.encodePng(image.Image(width: 8, height: 8));
    a.notes.store.save(note);
    await a.notes.attachments.restoreExact(
      note,
      ResolvedAnnotationImage(
        bytes: png,
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
      ),
    );
    a.catalog.add(
      LibraryEntry(
        series: Series(id: _series, title: 'Shared manga'),
        publication: Publication(
          id: _publication,
          seriesId: _series,
          title: 'Volume 1',
        ),
        document: Document(
          id: _document,
          format: DocumentFormat.cbz,
          pageCount: 2,
          fingerprint: fingerprint,
          pages: const [
            DocumentPage(
              id: page,
              pageIndex: 1,
              sourceName: '002.jpg',
              locator: SourcePageLocator(
                entryName: '002.jpg',
                entryOccurrence: 0,
                archiveOrder: 1,
                uncompressedSize: 10,
                crc32: 20,
              ),
            ),
          ],
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('local-volume'),
          documentId: _document,
          sourceId: const SourceId('local'),
          location: managed.path,
          kind: DocumentReplicaKind.managedLocal,
        ),
        originLocations: const [_origin],
      ),
    );
    const baiduId = SourceId('first-baidu');
    a.accounts.save(
      SourceAccount(
        id: baiduId,
        provider: 'baidu',
        accountId: '123456',
        authProfileId: 'development:fixture',
        displayName: 'My Baidu',
        credentialRef: _baiduCredentialRef,
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
    final baidu = BaiduNetdiskStorageSource(
      id: baiduId,
      credentials: StaticBaiduCredentialProvider('fixture-token'),
    );
    addTearDown(baidu.dispose);
    a.registry.register(baidu);
    final database = (a.accounts as SqliteSourceAccountStore).database;
    final replicas = SqliteDocumentStore(database);
    final baiduUpload = BaiduImportUploadController(
      database: database,
      catalog: a.catalog,
      replicas: replicas,
      accounts: a.accounts,
      registry: a.registry,
      documentsDirectory: documents.path,
    );
    addTearDown(baiduUpload.dispose);
    expect(
      a.catalog.recordBaiduUpload(
        _document,
        BaiduUploadedReplica(
          accountKey: BaiduImportUploadController.accountKey('123456'),
          fsid: '9876543',
        ),
      ),
      isTrue,
    );
    baiduUpload.reconcile();
    expect(replicas.replicasForDocument(_document), hasLength(2));

    await a.chooseFolder(const SourceId('first'), _target);
    expect(a.message, isNull);
    expect(a.lastSyncedAt, isNotNull);

    a.catalog.updateProgress(
      DocumentProgress(
        documentId: _document,
        pageId: page,
        pageIndex: 1,
        updatedAt: now,
      ),
    );
    final credentials = _DisconnectCredentials();
    await SourceAccounts(
      records: a.accounts,
      credentials: credentials,
      registry: a.registry,
      factory: (_, _, _, _, _) => throw StateError('Unexpected account login'),
    ).disconnect(baiduId);
    expect(a.registry.contains(baiduId), isFalse);
    expect(credentials.deleted, _baiduCredentialRef);
    expect(
      replicas.replicasForDocument(_document).single.kind,
      DocumentReplicaKind.managedLocal,
    );
    final removal = LocalImportRemoval(
      replicas: replicas,
      usage: ReplicaUsage(),
      offline: SqliteOfflineStore(database),
      documentsDirectory: documents.path,
    );
    expect((await removal.remove(_document)).deletedFiles, 1);
    expect(await managed.exists(), isFalse);
    expect(replicas.replicasForDocument(_document), isEmpty);
    final retained = a.catalog.entries.single;
    expect(retained.series.id, _series);
    expect(retained.progress?.pageIndex, 1);
    expect(a.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await a.notes.attachments.read(note))?.bytes, png);
    await a.syncNow();
    expect(a.message, isNull);

    await b.chooseFolder(const SourceId('second'), _target);
    expect(b.message, isNull);
    expect(b.lastSyncedAt, isNotNull);
    expect(b.target!.deviceId, isNot(a.target!.deviceId));

    final mirrored = b.catalog.entries.single;
    expect(mirrored.series.id, _series);
    expect(mirrored.document.id, _document);
    expect(mirrored.document.fingerprint, fingerprint);
    expect(mirrored.publication.title, 'Volume 1');
    expect(mirrored.progress?.pageIndex, 1);
    expect(mirrored.progress?.updatedAt, now);
    expect(mirrored.originLocations, [_origin]);
    expect(mirrored.replica, isNull);
    expect(mirrored.isSyncedOnly, isTrue);
    expect(b.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await b.notes.attachments.read(note))?.bytes, png);
    final discovered = b.accounts.all().singleWhere(
      (account) => account.provider == 'baidu',
    );
    expect(discovered.displayName, 'My Baidu');
    expect(discovered.accountId, '123456');
    expect(discovered.lifecycle, SourceLifecycle.disconnected);
    expect(discovered.enabled, isFalse);
    expect(discovered.id, isNot(baiduId));
    expect(discovered.credentialRef, isNot(_baiduCredentialRef));

    expect(dav.files.keys.where((path) => path.endsWith('.png')), hasLength(1));
    final manifests = dav.files.entries.where(
      (entry) => entry.key.endsWith('.json'),
    );
    expect(manifests, hasLength(2));
    for (final entry in manifests) {
      expect(entry.key, startsWith('${_directory}manjian-progress-'));
      final text = utf8.decode(entry.value);
      for (final localValue in [
        _davPassword,
        _baiduCredentialRef,
        managed.path,
      ]) {
        expect(text, isNot(contains(localValue)));
      }
      final snapshot = jsonDecode(text) as Map<String, Object?>;
      expect(
        snapshot['accounts'],
        contains(
          equals({
            'provider': 'baidu',
            'accountId': '123456',
            'authProfileId': 'development:fixture',
            'displayName': 'My Baidu',
          }),
        ),
      );
    }

    final firstNotes = NoteService(
      a.notes.store,
      now: () => now.subtract(const Duration(hours: 2)),
    );
    final secondNotes = NoteService(
      b.notes.store,
      now: () => now.subtract(const Duration(hours: 3)),
    );
    final trashed = firstNotes.deleteAll([note]).single;
    expect(firstNotes.deleteAll([note]), isEmpty);
    expect(a.notes.store.noteForSync(note.id)?.deletedAt, trashed.deletedAt);
    expect(trashed.updatedAt, note.updatedAt);
    await a.syncNow();
    await b.syncNow();
    expect(a.message, isNull);
    expect(b.message, isNull);
    expect(b.notes.store.noteForSync(note.id)?.toJson(), trashed.toJson());
    expect((await b.notes.attachments.read(trashed))?.bytes, png);

    expect(secondNotes.restoreAll([trashed]).single.toJson(), note.toJson());
    await b.syncNow();
    await a.syncNow();
    expect(a.message, isNull);
    expect(b.message, isNull);
    expect(a.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect(b.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await a.notes.attachments.read(note))?.bytes, png);

    final moves = dav.moves;
    final notesRevision = b.notesRevision;
    final libraryRevision = b.libraryRevision;
    await b.syncNow();
    expect(b.message, isNull);
    expect(b.notesRevision, notesRevision);
    expect(b.libraryRevision, libraryRevision);
    expect(dav.moves, moves);

    a.catalog.permanentlyDeleteLibraryDocument(_document);
    await a.syncNow();
    expect(a.message, isNull);
    await b.syncNow();
    expect(b.message, isNull);
    expect(b.catalog.entries, isEmpty);
    expect(b.catalog.exportLibraryDeletions(), contains(_document));
    expect(b.notes.store.noteForSync(note.id)?.body, note.body);
    expect((await b.notes.attachments.read(note))?.bytes, png);
  });
}

class _DisconnectCredentials implements CredentialStore {
  String? deleted;

  @override
  Future<void> delete(String reference) async => deleted = reference;

  @override
  Future<CredentialBundle?> read(String reference) =>
      throw StateError('Unexpected credential read');

  @override
  Future<void> write(String reference, CredentialBundle bundle) =>
      throw StateError('Unexpected credential write');
}

NutstoreSyncController _device(Directory temp, Uri endpoint, String name) {
  final path = '${temp.path}/$name';
  Directory(path).createSync();
  final database = sqlite3.open('$path/library.sqlite3');
  final catalog = SqliteLibraryCatalog(database);
  addTearDown(catalog.close);
  final source = WebDavStorageSource(
    id: SourceId(name),
    displayName: 'Fixture Nutstore',
    endpoint: endpoint,
    username: _davUser,
    password: _davPassword,
    allowInsecureLoopback: true,
  );
  addTearDown(source.dispose);
  final now = DateTime.utc(2026, 11, 1);
  final accounts = SqliteSourceAccountStore(database)
    ..save(
      SourceAccount(
        id: source.id,
        provider: 'nutstore',
        accountId: _davUser,
        authProfileId: WebDavStorageSource.nutstoreEndpoint.toString(),
        displayName: 'Fixture Nutstore',
        credentialRef: 'local/keychain/$name',
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
  final controller = NutstoreSyncController(
    settings: File('$path/sync.json'),
    notes: NotesSyncData(
      store: SqliteAnnotationStore(database),
      attachments: NoteAttachments('$path/notes'),
    ),
    catalog: catalog,
    accounts: accounts,
    registry: SourceRegistry([source]),
  );
  addTearDown(controller.dispose);
  return controller;
}

final class _DavFixture {
  _DavFixture(this.server);
  final HttpServer server;
  final directories = {'/dav/Sync/'};
  final files = <String, List<int>>{};
  int moves = 0;

  Uri get endpoint => Uri.parse('http://127.0.0.1:${server.port}/dav/');

  static Future<_DavFixture> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _DavFixture(server);
    addTearDown(() => server.close(force: true));
    server.listen(fixture._handle);
    return fixture;
  }

  Future<void> _handle(HttpRequest request) async {
    final path = Uri.decodeComponent(request.uri.path);
    final response = request.response;
    final auth = base64.encode(utf8.encode('$_davUser:$_davPassword'));
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Basic $auth') {
      response.statusCode = HttpStatus.unauthorized;
      await response.close();
      return;
    }
    expect(path, startsWith(_directory));
    switch (request.method) {
      case 'PROPFIND':
        if (!directories.contains(path)) {
          response.statusCode = HttpStatus.notFound;
          break;
        }
        final entries = [
          _row(path),
          if (request.headers.value('Depth') == '1')
            for (final file in files.entries)
              if (file.key.startsWith(path) &&
                  !file.key.substring(path.length).contains('/'))
                _row(file.key, bytes: file.value.length),
        ];
        response
          ..statusCode = 207
          ..headers.contentType = ContentType('application', 'xml')
          ..write('<multistatus xmlns="DAV:">${entries.join()}</multistatus>');
      case 'MKCOL':
        response.statusCode = directories.add(path)
            ? HttpStatus.created
            : HttpStatus.methodNotAllowed;
      case 'GET':
        final bytes = files[path];
        if (bytes == null) {
          response.statusCode = HttpStatus.notFound;
        } else {
          response.add(bytes);
        }
      case 'PUT':
        final replacing = files.containsKey(path);
        files[path] = await request.fold<List<int>>(
          [],
          (all, next) => all..addAll(next),
        );
        response.statusCode = replacing
            ? HttpStatus.noContent
            : HttpStatus.created;
      case 'MOVE':
        final destination = Uri.parse(request.headers.value('Destination')!);
        final target = Uri.decodeComponent(destination.path);
        expect(target, startsWith(_directory));
        if (files.containsKey(target)) {
          response.statusCode = HttpStatus.conflict;
          break;
        }
        response.statusCode = HttpStatus.created;
        files[target] = files.remove(path)!;
        moves++;
      case 'DELETE':
        files.remove(path);
        response.statusCode = HttpStatus.noContent;
      default:
        fail('Unexpected request ${request.method} $path');
    }
    await response.close();
  }

  String _row(String path, {int? bytes}) =>
      '''
<response>
  <href>${Uri(path: path)}</href>
  <propstat>
    <prop>
      <resourcetype>${bytes == null ? '<collection/>' : ''}</resourcetype>
      ${bytes == null ? '' : '<getcontentlength>$bytes</getcontentlength>'}
    </prop>
    <status>HTTP/1.1 200 OK</status>
  </propstat>
</response>
''';
}
