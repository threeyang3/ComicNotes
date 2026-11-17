import 'dart:convert';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/library/media_library_snapshot.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

LibraryEntry _book(String id, {bool pending = false, String? documentId}) {
  final document = DocumentId(documentId ?? id);
  final date = DateTime.utc(2026, 1, 1);
  return LibraryEntry(
    series: Series(
      id: SeriesId(id),
      title: '作品 $id',
      createdAt: date,
      updatedAt: date,
    ),
    publication: Publication(
      id: PublicationId(id),
      seriesId: SeriesId(id),
      title: '第 1 卷',
    ),
    document: Document(
      id: document,
      format: DocumentFormat.cbz,
      pageCount: pending ? 0 : 20,
      createdAt: date,
      updatedAt: date,
    ),
    replica: DocumentReplica(
      id: DocumentReplicaId('replica-${document.value}'),
      documentId: document,
      sourceId: const SourceId('fixture-source'),
      locator: SourceLocator('file:${document.value}'),
      kind: DocumentReplicaKind.remote,
    ),
  );
}

void _metadata(
  Database db,
  String id,
  Map<String, dynamic> value,
) => db.execute(
  'INSERT OR REPLACE INTO series_metadata (series_id,data,updated_at) VALUES (?,?,?)',
  [id, jsonEncode(value), '2026-11-18T00:00:00.000Z'],
);

Future<void> _flush() => Future<void>.delayed(Duration.zero);

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog(super.database);
  int browseReads = 0, wantedReads = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    browseReads++;
    return super.summaryEntries;
  }

  @override
  Set<SeriesId> get wantToReadSeriesIds {
    wantedReads++;
    return super.wantToReadSeriesIds;
  }
}

class _CountingStore extends DiscoveryStore {
  _CountingStore(super.db);
  final reads = <List<String>>[];

  @override
  Map<String, Map<String, dynamic>> metadataForSeries(
    Iterable<String> seriesIds,
  ) {
    final ids = seriesIds.toList();
    reads.add(ids);
    return super.metadataForSeries(ids);
  }
}

void main() {
  late Database db;
  late _CountingCatalog catalog;
  late _CountingStore store;
  setUp(() {
    db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    catalog = _CountingCatalog(db);
    catalog.add(_book('A'));
    catalog.add(_book('B', pending: true));
    store = _CountingStore(db);
  });

  test(
    'stable reads retain only six metadata fields and cache missing values',
    () async {
      final longSummary = '很长的简介' * 2000;
      _metadata(db, 'A', {
        'id': 1,
        'tags': ['冒险', 7],
        'releaseDate': '2018-03',
        'score': 8.5,
        'publisher': '出版社',
        'aliases': [
          '旧题名',
          {'unused': true},
        ],
        'summary': longSummary,
        'infobox': [
          {'large': longSummary},
        ],
      });
      var changes = 0;
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: store,
        onChanged: () => changes++,
      );
      addTearDown(snapshot.dispose);
      final first = snapshot.read();
      for (var index = 0; index < 30; index++) {
        final next = snapshot.read();
        expect(identical(next.series, first.series), isTrue);
        expect(identical(next.wantToRead, first.wantToRead), isTrue);
        expect(next.metadataRevision, first.metadataRevision);
      }
      expect(catalog.browseReads, 1);
      expect(catalog.wantedReads, 1);
      expect(store.reads, hasLength(1));
      expect(store.reads.single.toSet(), {'A', 'B'});
      expect(snapshot.metadataFor('B'), isNull);
      expect(snapshot.metadataFor('A'), {
        'id': 1,
        'tags': ['冒险'],
        'releaseDate': '2018-03',
        'score': 8.5,
        'publisher': '出版社',
        'aliases': ['旧题名'],
      });
      expect(store.metadata('A')!['summary'], longSummary);

      store.cache('search', {'progress': 10});
      final root = store.add('source', 'folder', '目录');
      store.status(root.id, '正在扫描');
      await _flush();
      snapshot.read();
      expect(changes, 0);
      expect(catalog.browseReads, 1);
      expect(store.reads, hasLength(1));

      snapshot.dispose();
      _metadata(db, 'A', {'score': 9});
      await _flush();
      expect(changes, 0);
      expect(snapshot.metadataFor('A'), isNull);
    },
  );

  test(
    'same-ID organization merges refresh metadata including formerly missing rows',
    () async {
      _metadata(db, 'A', {
        'tags': ['旧题材'],
        'score': 3,
        'releaseDate': '2000',
      });
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: store,
        onChanged: () {},
      );
      addTearDown(snapshot.dispose);
      final first = snapshot.read();
      expect(snapshot.metadataFor('B'), isNull);

      final peerDb = sqlite3.openInMemory();
      addTearDown(peerDb.dispose);
      final peer = SqliteLibraryCatalog(peerDb);
      peer.add(_book('A'));
      peer.add(_book('B', pending: true));
      _metadata(peerDb, 'A', {
        'tags': ['新题材'],
        'score': 9,
        'releaseDate': '2021',
      });
      _metadata(peerDb, 'B', {
        'tags': ['新增资料'],
        'releaseDate': '1996',
      });
      final incoming = peer.organization.capture(
        '00000000-0000-4000-8000-000000000002',
        encodeCover: (value) => value,
      );
      catalog.organization.merge(
        [incoming],
        encodeCover: (value) => value,
        decodeCover: (value) => value,
      );
      catalog.organizationDidMerge();
      await _flush();
      final merged = snapshot.read();
      expect(
        merged.series.map((item) => item.series.id).toSet(),
        first.series.map((item) => item.series.id).toSet(),
      );
      expect(merged.metadataRevision, isNot(first.metadataRevision));
      expect(snapshot.metadataFor('A'), {
        'tags': ['新题材'],
        'score': 9,
        'releaseDate': '2021',
      });
      expect(snapshot.metadataFor('B'), {
        'tags': ['新增资料'],
        'releaseDate': '1996',
      });
      expect(store.reads, hasLength(2));
    },
  );

  test(
    'reading, preparation, editions, covers and replicas refresh full entries independently of metadata',
    () async {
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: store,
        onChanged: () {},
      );
      addTearDown(snapshot.dispose);
      var before = snapshot.read();
      final cover = Uri.file('/fixture/cover.jpg');
      catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('A'),
          pageIndex: 7,
          updatedAt: DateTime.utc(2026, 3, 1),
        ),
      );
      catalog.setPreparationError(const DocumentId('B'), '准备失败');
      catalog.saveDocumentEdition(const DocumentId('A'), '台版');
      catalog.savePublicationCover(const PublicationId('A'), cover);
      db.execute(
        "UPDATE document_replicas SET location='file:moved' WHERE document_id='A'",
      );
      await _flush();
      final updated = snapshot.read();
      expect(identical(updated.series, before.series), isFalse);
      final a = updated.series.singleWhere(
        (item) => item.series.id.value == 'A',
      );
      final b = updated.series.singleWhere(
        (item) => item.series.id.value == 'B',
      );
      expect(a.lastRead!.progress!.pageIndex, 7);
      expect(a.lastRead!.edition, '台版');
      expect(a.lastRead!.replica!.locator.value, 'file:moved');
      expect(a.publications.single.publication.coverUri, cover);
      expect(b.documents.single.document.preparationError, '准备失败');
      expect(catalog.browseReads, 2);
      expect(store.reads, hasLength(1));

      before = updated;
      catalog.setWantToRead(const SeriesId('A'), true);
      await _flush();
      final wanted = snapshot.read();
      expect(wanted.wantToRead, {const SeriesId('A')});
      expect(identical(wanted.series, before.series), isTrue);
      expect(catalog.browseReads, 2);
      expect(catalog.wantedReads, 2);
      expect(store.reads, hasLength(1));

      catalog.add(_book('A', documentId: 'A-second-edition'));
      final more = snapshot.read();
      expect(
        more.series
            .singleWhere((item) => item.series.id.value == 'A')
            .documents,
        hasLength(2),
      );
      expect(store.reads, hasLength(1));
    },
  );

  test(
    'open transactions keep the previous snapshot and rollback never enters the cache',
    () async {
      _metadata(db, 'A', {'score': 7});
      var changes = 0;
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: store,
        onChanged: () => changes++,
      );
      addTearDown(snapshot.dispose);
      final first = snapshot.read();
      db.execute('BEGIN');
      _metadata(db, 'A', {'score': 1});
      db.execute("UPDATE series SET title='未提交标题' WHERE id='A'");
      await _flush();
      final pending = snapshot.read();
      expect(identical(pending.series, first.series), isTrue);
      expect(snapshot.metadataFor('A')!['score'], 7);
      expect(catalog.browseReads, 1);
      expect(store.reads, hasLength(1));
      expect(changes, 0);

      db.execute('ROLLBACK');
      await _flush();
      final rolledBack = snapshot.read();
      expect(
        rolledBack.series
            .singleWhere((item) => item.series.id.value == 'A')
            .series
            .title,
        '作品 A',
      );
      expect(snapshot.metadataFor('A')!['score'], 7);
      expect(changes, 1);
      _metadata(db, 'A', {'score': 9});
      await _flush();
      snapshot.read();
      expect(snapshot.metadataFor('A')!['score'], 9);
    },
  );

  test(
    'a separate metadata connection is observed without re-reading the catalog',
    () async {
      final metadataDb = sqlite3.openInMemory();
      addTearDown(metadataDb.dispose);
      final metadataCatalog = SqliteLibraryCatalog(metadataDb);
      metadataCatalog.add(_book('A'));
      final otherStore = _CountingStore(metadataDb);
      _metadata(metadataDb, 'A', {'score': 5});
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: otherStore,
        onChanged: () {},
      );
      addTearDown(snapshot.dispose);
      snapshot.read();
      _metadata(metadataDb, 'A', {'score': 9});
      await _flush();
      snapshot.read();
      expect(snapshot.metadataFor('A')!['score'], 9);
      expect(catalog.browseReads, 1);
      expect(otherStore.reads, hasLength(2));
    },
  );

  test(
    'first read during an existing write transaction wakes after commit',
    () async {
      db.execute('BEGIN');
      _metadata(db, 'A', {'score': 9});
      db.execute("UPDATE series SET title='提交后的标题' WHERE id='A'");
      var changes = 0;
      final snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: store,
        onChanged: () => changes++,
      );
      addTearDown(snapshot.dispose);
      expect(snapshot.read().series, isEmpty);
      await _flush();
      expect(changes, 0);
      expect(catalog.browseReads, 0);
      expect(store.reads, isEmpty);

      db.execute('COMMIT');
      await _flush();
      expect(changes, 1);
      final committed = snapshot.read();
      expect(
        committed.series
            .singleWhere((item) => item.series.id.value == 'A')
            .series
            .title,
        '提交后的标题',
      );
      expect(snapshot.metadataFor('A')!['score'], 9);
      expect(catalog.browseReads, 1);
      expect(store.reads, hasLength(1));
    },
  );

  test(
    'split connections wake when an unrelated write transaction unblocks a pending catalog change',
    () async {
      final metadataDb = sqlite3.openInMemory();
      addTearDown(metadataDb.dispose);
      final metadataCatalog = SqliteLibraryCatalog(metadataDb);
      metadataCatalog.add(_book('A'));
      final otherStore = _CountingStore(metadataDb);
      _metadata(metadataDb, 'A', {'score': 5});
      var changes = 0;
      MediaLibrarySnapshotData? notified;
      late final MediaLibrarySnapshot snapshot;
      snapshot = MediaLibrarySnapshot(
        catalog: catalog,
        metadataStore: otherStore,
        onChanged: () {
          changes++;
          notified = snapshot.read();
        },
      );
      addTearDown(snapshot.dispose);
      final first = snapshot.read();
      metadataDb.execute('BEGIN');
      otherStore.cache('unrelated', {'query': '搜索缓存'});
      catalog.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('A'),
          pageIndex: 6,
          updatedAt: DateTime.utc(2026, 4, 1),
        ),
      );
      await _flush();
      expect(changes, 1);
      expect(identical(notified!.series, first.series), isTrue);
      expect(catalog.browseReads, 1);

      metadataDb.execute('COMMIT');
      await _flush();
      expect(changes, 2);
      expect(
        notified!.series
            .singleWhere((item) => item.series.id.value == 'A')
            .lastRead!
            .progress!
            .pageIndex,
        6,
      );
      expect(catalog.browseReads, 2);
      expect(otherStore.reads, hasLength(1));
    },
  );

  test(
    'memory catalogs reuse identical entries but reflect same-ID mutations',
    () {
      final memory = MemoryLibraryCatalog([_book('A')]);
      final snapshot = MediaLibrarySnapshot(
        catalog: memory,
        metadataStore: null,
        onChanged: () {},
      );
      addTearDown(snapshot.dispose);
      final first = snapshot.read();
      expect(identical(snapshot.read().series, first.series), isTrue);
      memory.updateProgress(
        DocumentProgress(
          documentId: const DocumentId('A'),
          pageIndex: 3,
          updatedAt: DateTime.utc(2026, 4, 1),
        ),
      );
      memory.saveDocumentEdition(const DocumentId('A'), '日版');
      final updated = snapshot.read();
      expect(identical(updated.series, first.series), isFalse);
      expect(updated.series.single.lastRead!.progress!.pageIndex, 3);
      expect(updated.series.single.lastRead!.edition, '日版');
      memory.setWantToRead(const SeriesId('A'), true);
      final wanted = snapshot.read();
      expect(wanted.wantToRead, {const SeriesId('A')});
      expect(identical(wanted.series, updated.series), isTrue);
    },
  );
}
