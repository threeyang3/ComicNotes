import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

const _sender = '00000000-0000-4000-8000-000000000001';
const _receiver = '00000000-0000-4000-8000-000000000002';

Directory _workspace() {
  final directory = Directory.systemTemp.createTempSync('series-metadata-');
  addTearDown(() => directory.deleteSync(recursive: true));
  return directory;
}

SqliteLibraryCatalog _memoryDatabase() {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  addTearDown(catalog.close);
  return catalog;
}

LibraryEntry _book(
  String id,
  Directory directory, {
  Series? series,
  Publication? publication,
}) {
  final created = DateTime.utc(2026, 1, 2);
  final documentId = DocumentId(id);
  final work =
      series ??
      Series(
        id: SeriesId('series-$id'),
        title: 'Series $id',
        originalTitle: 'Original $id',
        author: 'Author',
        description: 'Description',
        coverUri: Uri.parse('comicnotes-document:$id'),
        createdAt: created,
        updatedAt: created,
      );
  final pages = [
    for (var index = 0; index < 3; index++)
      DocumentPage(
        id: PageId('$id-page-$index'),
        pageIndex: index,
        sourceName: '$index.png',
        locator: SourcePageLocator(
          entryName: '$index.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: 100,
          crc32: index + 1,
        ),
      ),
  ];
  return LibraryEntry(
    series: work,
    publication:
        publication ??
        Publication(
          id: PublicationId('publication-$id'),
          seriesId: work.id,
          title: 'Special volume $id',
          type: PublicationType.special,
          number: 7,
          sortOrder: 11,
          releaseDate: DateTime.utc(2024, 3, 4),
        ),
    document: Document(
      id: documentId,
      title: 'Document $id',
      format: DocumentFormat.cbz,
      pageCount: pages.length,
      fingerprint: 'a' * 64,
      pages: pages,
      createdAt: created,
      updatedAt: created,
    ),
    documentPages: pages,
    replica: DocumentReplica(
      id: DocumentReplicaId('replica-$id'),
      documentId: documentId,
      sourceId: const SourceId('local'),
      location: '${directory.path}/$id.cbz',
      kind: DocumentReplicaKind.managedLocal,
      fingerprint: 'a' * 64,
      cachedAt: created,
      updatedAt: created,
    ),
    progress: DocumentProgress(
      documentId: documentId,
      pageId: pages[1].id,
      pageIndex: 1,
      updatedAt: DateTime.utc(2026, 2, 3),
    ),
    readOverride: true,
    edition: '台版',
    editionIsManual: true,
    originLocations: ['${directory.path}/import-$id.cbz'],
    baiduUpload: BaiduUploadedReplica(accountKey: 'b' * 64, fsid: '12345'),
  );
}

Series _withStatus(Series series, PublicationStatus status) => Series(
  id: series.id,
  title: series.title,
  sortTitle: series.sortTitle,
  originalTitle: series.originalTitle,
  author: series.author,
  description: series.description,
  coverUri: series.coverUri,
  publicationStatus: status,
  createdAt: series.createdAt,
  updatedAt: DateTime.utc(2026, 3, 4),
);

// Compare persisted meaning, not object identity: SQLite reconstructs objects.
Object _bookWithoutCover(LibraryEntry entry) => {
  'series': [
    entry.series.id,
    entry.series.title,
    entry.series.sortTitle,
    entry.series.originalTitle,
    entry.series.author,
    entry.series.description,
    entry.series.coverUri,
    entry.series.publicationStatus,
    entry.series.createdAt,
    entry.series.updatedAt,
  ],
  'publication': [
    entry.publication.id,
    entry.publication.seriesId,
    entry.publication.title,
    entry.publication.type,
    entry.publication.number,
    entry.publication.sortOrder,
    entry.publication.releaseDate,
  ],
  'document': [
    entry.document.id,
    entry.document.title,
    entry.document.format,
    entry.document.pageCount,
    entry.document.fingerprint,
    entry.document.preparationError,
    entry.document.expectedRemoteSize,
    entry.document.expectedRemoteRevision,
    entry.document.createdAt,
    entry.document.updatedAt,
  ],
  'pages': [
    for (final page in entry.documentPages)
      [page.id, page.pageIndex, page.sourceName, page.locator.toJson()],
  ],
  'replica': [
    entry.replica?.id,
    entry.replica?.sourceId,
    entry.replica?.location,
    entry.replica?.kind,
    entry.replica?.availability,
    entry.replica?.fingerprint,
    entry.replica?.cachedAt,
    entry.replica?.updatedAt,
  ],
  'progress': [
    entry.progress?.documentId,
    entry.progress?.pageId,
    entry.progress?.pageIndex,
    entry.progress?.updatedAt,
    entry.progress?.completed,
  ],
  'readingAndEdition': [
    entry.readOverride,
    entry.edition,
    entry.editionIsManual,
    entry.originLocations,
    entry.isSyncedOnly,
    entry.baiduUpload,
  ],
};

OrganizationSnapshot _roundTrip(OrganizationSnapshot snapshot) =>
    OrganizationSnapshot.fromJson(jsonDecode(jsonEncode(snapshot.toJson())));

String? _documentCover(String value) =>
    value.startsWith('comicnotes-document:') ? value : null;

void main() {
  test(
    'v27 migration adopts known status and keeps absent evidence unknown',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      db.execute('ALTER TABLE series DROP COLUMN publication_status');
      dropCompanionSchema(db);
      db.userVersion = 27;
      final metadata = <String, String?>{
        'ongoing': '{"publicationStatus":"ongoing"}',
        'completed': '{"publicationStatus":"completed"}',
        'missing': '{}',
        'null': '{"publicationStatus":null}',
        'invalid': '{"publicationStatus":"finished"}',
        'malformed': 'invalid-json',
        'absent': null,
      };
      final time = DateTime.utc(2026).toIso8601String();
      for (final entry in metadata.entries) {
        db.execute(
          'INSERT INTO series (id,title,created_at,updated_at) VALUES (?,?,?,?)',
          [entry.key, entry.key, time, time],
        );
        if (entry.value != null) {
          db.execute('INSERT INTO series_metadata VALUES (?,?,?)', [
            entry.key,
            entry.value,
            time,
          ]);
        }
      }

      migrateComicNotesDatabase(db);

      expect(db.userVersion, comicNotesSchemaVersion);
      expect(
        {
          for (final row in db.select(
            'SELECT id,publication_status FROM series',
          ))
            row['id']: row['publication_status'],
        },
        {
          for (final id in metadata.keys)
            id: const ['ongoing', 'completed'].contains(id) ? id : 'unknown',
        },
      );
      expect({
        for (final row in db.select(
          'SELECT series_id,data FROM series_metadata',
        ))
          row['series_id']: row['data'],
      }, Map.of(metadata)..remove('absent'));
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('manual status survives reopen and every catalog summary path', () {
    final directory = _workspace();
    final path = '${directory.path}/library.sqlite';
    SqliteLibraryCatalog? opened;
    addTearDown(() => opened?.close());
    final original = opened = SqliteLibraryCatalog(sqlite3.open(path));
    final book = _book('book', directory);
    original.add(book);
    original.saveSeries(_withStatus(book.series, PublicationStatus.completed));
    original.close();
    opened = null;

    final reopenedDb = sqlite3.open(path);
    final reopened = opened = SqliteLibraryCatalog(reopenedDb);
    expect([
      reopened.findSeries(book.series.id)!.publicationStatus,
      reopened.entries.single.series.publicationStatus,
      reopened.summaryEntries.single.series.publicationStatus,
      reopened.summaryForDocument(book.document.id)!.series.publicationStatus,
      reopened.seriesSummaries.single.series.publicationStatus,
    ], everyElement(PublicationStatus.completed));
    expect(reopened.summaryEntries.single.documentPages, isEmpty);
    expect(reopened.entries.single.progress?.pageId, book.progress?.pageId);
    expect(
      reopenedDb.select(
        "SELECT field FROM series_field_locks WHERE series_id=? AND field='publication_status'",
        [book.series.id.value],
      ),
      hasLength(1),
    );

    reopened.saveSeries(_withStatus(book.series, PublicationStatus.unknown));
    reopened.close();
    opened = null;
    final cleared = opened = SqliteLibraryCatalog(sqlite3.open(path));
    expect(
      cleared.findSeries(book.series.id)!.publicationStatus,
      PublicationStatus.unknown,
    );
    expect(cleared.entries.single.progress?.pageId, book.progress?.pageId);
  });

  test(
    'organization transmits status and accepts snapshots without the field',
    () {
      final directory = _workspace();
      final source = _memoryDatabase();
      final peer = _memoryDatabase();
      final legacyPeer = _memoryDatabase();
      final book = _book('shared', directory);
      source.add(book);
      peer.add(book);
      source.saveSeries(_withStatus(book.series, PublicationStatus.ongoing));
      final ongoing = _roundTrip(
        source.organization.capture(_sender, encodeCover: _documentCover),
      );
      peer.organization.merge(
        [ongoing],
        encodeCover: _documentCover,
        decodeCover: (value) => value,
      );
      peer.organization.capture(_receiver, encodeCover: _documentCover);
      expect(
        peer.findSeries(book.series.id)!.publicationStatus,
        PublicationStatus.ongoing,
      );

      source.saveSeries(_withStatus(book.series, PublicationStatus.completed));
      final completed = _roundTrip(
        source.organization.capture(_sender, encodeCover: _documentCover),
      );
      peer.organization.merge(
        [completed],
        encodeCover: _documentCover,
        decodeCover: (value) => value,
      );
      expect(
        peer.findSeries(book.series.id)!.publicationStatus,
        PublicationStatus.completed,
      );

      final legacyJson = (jsonDecode(jsonEncode(ongoing.toJson())) as List)
        ..removeWhere((dynamic field) {
          final path = (field as List).first as List;
          return path.first == 'series' && path.last == 'publication_status' ||
              path.first == 'series_field_locks' &&
                  path[2] == 'publication_status';
        });
      final legacy = OrganizationSnapshot.fromJson(legacyJson);
      for (final receiver in [peer, legacyPeer]) {
        receiver.organization.merge(
          [legacy],
          encodeCover: _documentCover,
          decodeCover: (value) => value,
        );
      }
      expect(
        peer.findSeries(book.series.id)!.publicationStatus,
        PublicationStatus.completed,
      );
      expect(
        legacyPeer.findSeries(book.series.id)!.publicationStatus,
        PublicationStatus.unknown,
      );
    },
  );

  test(
    'library bootstrap preserves status without overwriting local edits',
    () {
      final directory = _workspace();
      final source = _memoryDatabase();
      final peer = _memoryDatabase();
      final book = _book('bootstrap', directory);
      source.add(book);
      source.saveSeries(_withStatus(book.series, PublicationStatus.completed));
      final entries = source.exportLibraryEntries().toList();
      expect(
        entries.single.series.publicationStatus,
        PublicationStatus.completed,
      );

      expect(peer.mergeLibraryEntries(entries), 1);
      expect(
        peer.summaryEntries.single.series.publicationStatus,
        PublicationStatus.completed,
      );
      peer.saveSeries(_withStatus(book.series, PublicationStatus.ongoing));
      expect(peer.mergeLibraryEntries(entries), 0);
      expect(
        peer.summaryEntries.single.series.publicationStatus,
        PublicationStatus.ongoing,
      );
    },
  );

  for (final backend in ['memory', 'sqlite']) {
    test(
      '$backend publication cover keeps both editions and unrelated data',
      () {
        final directory = _workspace();
        final LibraryCatalog catalog = backend == 'memory'
            ? MemoryLibraryCatalog()
            : _memoryDatabase();
        final book = _book('cover', directory);
        final alternate = _book(
          'alternate',
          directory,
          series: book.series,
          publication: book.publication,
        );
        final other = _book('other', directory);
        for (final entry in [book, alternate, other]) {
          catalog.add(entry);
          if (catalog is SqliteLibraryCatalog) {
            catalog.recordBaiduUpload(entry.document.id, entry.baiduUpload!);
          }
        }
        final before = {
          for (final entry in catalog.entries)
            entry.document.id: _bookWithoutCover(entry),
        };
        final selected = Uri.file('${directory.path}/cropped.png');
        for (final cover in [selected, null]) {
          catalog.savePublicationCover(book.publication.id, cover);
          expect(catalog.entries, hasLength(3));
          for (final entry in catalog.entries) {
            expect(_bookWithoutCover(entry), before[entry.document.id]);
            expect(
              entry.publication.coverUri,
              entry.publication.id == book.publication.id ? cover : null,
            );
          }
        }
      },
    );
  }

  test(
    'cropped publication cover syncs and restore wins over stale snapshots',
    () {
      final directory = _workspace();
      final source = _memoryDatabase();
      final peer = _memoryDatabase();
      final book = _book('synced-cover', directory);
      source.add(book);
      peer.add(book);
      final before = _bookWithoutCover(peer.entries.single);
      final digest = 'c' * 64;
      final reference = 'manjian-cover:$digest';
      final local = Uri.file('${directory.path}/source.png');
      final remote = Uri.file('${directory.path}/peer.png');
      String? encode(String value) =>
          value == local.toString() || value == remote.toString()
          ? reference
          : _documentCover(value);
      String decode(String value) =>
          value == reference ? remote.toString() : value;
      final initial = _roundTrip(
        source.organization.capture(_sender, encodeCover: encode),
      );
      peer.organization.merge(
        [initial],
        encodeCover: encode,
        decodeCover: decode,
      );
      peer.organization.capture(_receiver, encodeCover: encode);
      var notifications = 0;
      final subscription = source.organizationChanges.listen(
        (_) => notifications++,
      );
      addTearDown(subscription.cancel);

      source.savePublicationCover(book.publication.id, local);
      final cropped = _roundTrip(
        source.organization.capture(_sender, encodeCover: encode),
      );
      expect(cropped.coverDigests, [digest]);
      peer.organization.merge(
        [cropped],
        encodeCover: encode,
        decodeCover: decode,
      );
      expect(peer.entries.single.publication.coverUri, remote);
      expect(_bookWithoutCover(peer.entries.single), before);

      source.savePublicationCover(book.publication.id, null);
      final restored = _roundTrip(
        source.organization.capture(_sender, encodeCover: encode),
      );
      peer.organization.merge(
        [restored],
        encodeCover: encode,
        decodeCover: decode,
      );
      peer.organization.merge(
        [cropped],
        encodeCover: encode,
        decodeCover: decode,
      );
      expect(peer.entries.single.publication.coverUri, isNull);
      expect(_bookWithoutCover(peer.entries.single), before);
      expect(notifications, 2);
    },
  );
}
