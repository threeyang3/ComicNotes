import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/notes/note_workspace_sources.dart';
import 'package:comicnotes/features/sync/library_sync_codec.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/portable_file_folder.dart';
import 'package:comicnotes/features/sync/portable_library_archive.dart';
import 'package:comicnotes/features/sync/reading_progress_sync.dart';
import 'package:comicnotes/platform/library_folder_locations.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

import 'online_catalog_test_fixture.dart';

const _accessMaterial = 'fixture-only-signed-access-material';
final _time = DateTime.utc(2026, 11, 18);
final _png = image.encodePng(image.Image(width: 8, height: 8));

class _Records {
  const _Records({
    required this.fixture,
    required this.connection,
    required this.resource,
    required this.pages,
    required this.note,
    required this.attachments,
    required this.data,
  });
  final CatalogTestFixture fixture;
  final CatalogConnection connection;
  final CatalogResource resource;
  final List<DocumentPage> pages;
  final Annotation note;
  final NoteAttachments attachments;
  final Directory data;
}

Future<_Records> _records() async {
  final fixture = await CatalogTestFixture.create();
  addTearDown(fixture.close);
  final data = await Directory('${fixture.dir.path}/data').create();
  final attachments = NoteAttachments('${data.path}/note-attachments');
  final connection = CatalogConnection(
    id: 'record-source',
    name: '保留记录的在线书库',
    uri: Uri.parse('https://catalog.example/opds'),
    accountScope: 'anonymous',
  );
  await fixture.service.saveConnection(connection, username: '', password: '');
  final entry = CatalogEntry(
    id: 'urn:record:pse',
    title: '独立的外部阅读记录',
    sourceUri: connection.uri,
    pse: CatalogPseLink(
      template:
          '${connection.uri.origin}/pages/{pageNumber}?signature=$_accessMaterial',
      count: 3,
      mediaType: 'image/png',
    ),
  );
  await fixture.service.remember(connection, entry, favorite: true);
  final resource = await fixture.service.prepare(
    connection,
    entry,
    fixture.service.choices(entry).single,
  );
  final pages = fixture.catalog.pagesForDocument(resource.documentId);
  expect(pages, hasLength(3));
  expect(pages.every((page) => !page.locator.isArchive), isTrue);
  final view = fixture.catalog.browseDocument(resource.documentId)!;
  final note = Annotation(
    id: 'external-personal-note',
    documentId: resource.documentId,
    pageId: pages[1].id,
    pageIndex: 1,
    kind: AnnotationKind.region,
    region: NormalizedRect(.1, .2, .7, .8),
    body: '只保留在本机的外部漫画摘录。',
    source: AnnotationSourceSnapshot(
      seriesTitle: view.series.title,
      publicationTitle: view.publication.title,
      fingerprint: resource.fingerprint,
    ),
    createdAt: _time,
    updatedAt: _time,
  );
  SqliteAnnotationStore(fixture.db).save(note);
  fixture.catalog.updateProgress(
    DocumentProgress(
      documentId: resource.documentId,
      pageId: pages[1].id,
      pageIndex: 1,
      updatedAt: _time,
    ),
  );
  await attachments.restoreExact(
    note,
    ResolvedAnnotationImage(
      bytes: _png,
      quality: AnnotationImageQuality.original,
      alreadyCropped: true,
      provenance: {'fingerprint': resource.fingerprint},
    ),
  );
  return _Records(
    fixture: fixture,
    connection: connection,
    resource: resource,
    pages: pages,
    note: note,
    attachments: attachments,
    data: data,
  );
}

void _expectStableSource(
  SqliteLibraryCatalog catalog,
  SqliteAnnotationStore notes,
  _Records records,
) {
  final savedNote = notes.forDocument(records.resource.documentId).single;
  final sources = NoteWorkspaceSources(
    catalog,
    notes,
    kinds: const [AnnotationKind.region],
  );
  final readable = sources.readableEntryFor(savedNote, catalog)!;
  expect(readable.document.id, records.resource.documentId);
  expect(readable.document.format, DocumentFormat.remotePages);
  expect(readable.document.title, '独立的外部阅读记录');
  expect(sources.registeredEntryFor(savedNote.documentId), isNotNull);
  expect(
    catalog.pagesForDocument(readable.document.id).map((page) => page.id),
    records.pages.map((page) => page.id),
  );
  expect(
    catalog
        .pagesForDocument(readable.document.id)
        .map((page) => page.locator.toJson()),
    records.pages.map((page) => page.locator.toJson()),
  );
  final progress = catalog.browseDocument(readable.document.id)!.progress!;
  expect(progress.pageId, records.pages[1].id);
  expect(progress.pageIndex, 1);
  expect(savedNote.toJson(), records.note.toJson());
  final sourceLink = NoteSourceLink.parse(
    NoteSourceLink.fromAnnotation(savedNote).uri.toString(),
  );
  expect(sourceLink.documentId, records.resource.documentId);
  expect(sourceLink.pageId, records.pages[1].id);
  expect(sourceLink.annotationId, records.note.id);
}

void main() {
  test(
    'PSE notes resolve without membership and a full LibraryBackup restores their original identities',
    () async {
      final records = await _records();
      final fixture = records.fixture;
      final notes = SqliteAnnotationStore(fixture.db);
      expect(fixture.catalog.entries, isEmpty);
      _expectStableSource(fixture.catalog, notes, records);

      // Leaving the source and removing a favorite does not discard a record
      // that the ordinary notes workspace must still be able to resolve.
      await fixture.service.disconnect(records.connection);
      fixture.service.store.setFavorite(
        records.connection.id,
        records.resource.entryId,
        false,
      );
      _expectStableSource(fixture.catalog, notes, records);
      expect((await records.attachments.read(records.note))!.bytes, _png);

      // The shared fixture is in memory. Materialize it inside the test's own
      // data directory, then use the production snapshot/restore workflow.
      final databasePath = '${records.data.path}/comicnotes.sqlite';
      final disk = sqlite3.open(databasePath);
      try {
        await fixture.db.backup(disk).drain<void>();
      } finally {
        disk.dispose();
      }
      final destination = await Directory(
        '${fixture.dir.path}/backups',
      ).create();
      final backup = LibraryBackup(records.data.path);
      final saved = await backup.create(destination.path);
      expect((await backup.inspect(saved))['includesCredentials'], isFalse);
      expect(
        latin1.decode(await File('$saved/comicnotes.sqlite').readAsBytes()),
        isNot(contains(_accessMaterial)),
      );
      await backup.prepareRestore(saved);
      final changed = sqlite3.open(databasePath);
      try {
        SqliteAnnotationStore(changed).delete(records.note.id);
        changed.execute('DELETE FROM reading_progress');
        changed.execute(
          "UPDATE catalog_connections SET name='Changed after backup'",
        );
      } finally {
        changed.dispose();
      }
      await Directory(records.attachments.directory).delete(recursive: true);
      expect(await backup.applyPendingRestore(), isNotNull);

      final restoredDb = sqlite3.open(databasePath);
      final restored = SqliteLibraryCatalog(restoredDb);
      try {
        for (final table in [
          'catalog_connections',
          'catalog_entries',
          'catalog_resources',
          'catalog_local_objects',
          'catalog_local_annotation_ids',
        ]) {
          expect(
            restoredDb.select('SELECT * FROM $table ORDER BY 1'),
            fixture.db.select('SELECT * FROM $table ORDER BY 1'),
            reason: '$table must survive the full SQLite backup',
          );
        }
        final binding = restored.onlineCatalogs.resourceForDocument(
          records.resource.documentId,
        )!;
        expect(binding.contentVersion, records.resource.contentVersion);
        expect(binding.resourceKey, records.resource.resourceKey);
        expect(
          restored.onlineCatalogs.isConnected(records.connection.id),
          isFalse,
        );
        expect(restored.entries, isEmpty);
        _expectStableSource(
          restored,
          SqliteAnnotationStore(restoredDb),
          records,
        );
        expect((await records.attachments.read(records.note))!.bytes, _png);
      } finally {
        restored.close();
      }
    },
  );

  test(
    'promoted PSE records stay out of portable files and old sync payloads while normal records still export',
    () async {
      final records = await _records();
      final fixture = records.fixture;
      final notes = SqliteAnnotationStore(fixture.db);
      const ordinaryId = DocumentId('ordinary-document');
      const ordinaryPage = PageId('ordinary-page');
      fixture.catalog.add(
        LibraryEntry(
          series: Series(
            id: const SeriesId('ordinary-series'),
            title: '原有馆藏作品',
          ),
          publication: const Publication(
            id: PublicationId('ordinary-publication'),
            seriesId: SeriesId('ordinary-series'),
            title: '原有卷册',
          ),
          document: Document(
            id: ordinaryId,
            format: DocumentFormat.cbz,
            fingerprint: 'b' * 64,
            pageCount: 3,
          ),
        ),
      );
      fixture.catalog.updateProgress(
        DocumentProgress(
          documentId: ordinaryId,
          pageId: ordinaryPage,
          pageIndex: 2,
          updatedAt: _time,
        ),
      );
      final ordinaryNote = Annotation(
        id: 'ordinary-note',
        documentId: ordinaryId,
        pageId: ordinaryPage,
        pageIndex: 2,
        kind: AnnotationKind.pageNote,
        body: '原有漫画的笔记仍按既有方式导出。',
        createdAt: _time,
        updatedAt: _time,
      );
      notes.save(ordinaryNote);
      await records.attachments.restoreExact(
        ordinaryNote,
        ResolvedAnnotationImage(
          bytes: _png,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      fixture.service.store.promote(
        records.resource.documentId,
        newSeriesTitle: '明确加入的外部作品',
      );
      expect(fixture.catalog.entries, hasLength(2));

      final folders = LibraryFolderLocations();
      addTearDown(folders.dispose);
      final local = Directory('${fixture.dir.path}/portable');
      final cloud = await Directory(
        '${fixture.dir.path}/portable-cloud',
      ).create();
      final archive = PortableLibraryArchive(
        localDirectory: local,
        catalog: fixture.catalog,
        notes: notes,
        attachments: records.attachments,
        links: SeriesRelatedLinksStore(fixture.db),
        discovery: DiscoveryStore(fixture.db),
        folders: folders,
      );
      addTearDown(archive.dispose);
      await archive.refreshLocal();
      final cloudFolder = PortableFileFolder(cloud.path);
      await archive.refreshCloud(
        cloudFolder,
        cloudFolder.replaceIfMatches,
        'fixture-device',
        stillAuthorized: () => true,
      );
      expect(archive.message, isNull);
      for (final (directory, filename) in [
        (local, '本机.json'),
        (cloud, 'fixture-device.json'),
      ]) {
        final library =
            jsonDecode(
                  await File('${directory.path}/书库/$filename').readAsString(),
                )
                as Map;
        expect(
          (library['volumes'] as List).single['document']['id'],
          ordinaryId.value,
        );
        expect((library['series'] as List).single['title'], '原有馆藏作品');
        final reading =
            jsonDecode(
                  await File('${directory.path}/阅读/$filename').readAsString(),
                )
                as Map;
        expect(
          (reading['progress'] as List).single['documentId'],
          ordinaryId.value,
        );
        final textFiles = await directory
            .list(recursive: true)
            .where(
              (entry) =>
                  entry is File &&
                  (entry.path.endsWith('.json') || entry.path.endsWith('.md')),
            )
            .cast<File>()
            .toList();
        final allText = (await Future.wait(
          textFiles.map((file) => file.readAsString()),
        )).join('\n');
        expect(allText, contains(ordinaryNote.body));
        expect(allText, isNot(contains(records.resource.documentId.value)));
        expect(allText, isNot(contains(records.note.id.value)));
        expect(allText, isNot(contains(records.note.body)));
        expect(allText, isNot(contains(_accessMaterial)));
      }

      final encodedReading = encodeReadingSyncSnapshot(
        fixture.catalog.exportReadingProgress(),
        library: encodeLibraryEntries(fixture.catalog.exportLibraryEntries()),
      );
      final oldSnapshot = jsonDecode(encodedReading) as Map;
      expect((oldSnapshot['progress'] as List).single[1], 'b' * 64);
      expect(
        (oldSnapshot['library'] as List).single['document']['id'],
        ordinaryId.value,
      );
      expect(encodedReading, isNot(contains(records.resource.fingerprint)));
      final uploaded = <String>[];
      final notesSnapshot = await NotesSyncData(
        store: notes,
        attachments: records.attachments,
      ).snapshot(uploadAsset: (digest, _) async => uploaded.add(digest));
      expect(notesSnapshot.records.single.note.id, ordinaryNote.id);
      expect(uploaded, hasLength(1));
      expect(notesSnapshot.encode(), isNot(contains(records.note.id.value)));
      expect(
        notesSnapshot.encode(),
        isNot(contains(records.resource.documentId.value)),
      );
    },
  );
}
