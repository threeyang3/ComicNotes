import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/sync/portable_file_folder.dart';
import 'package:comicnotes/features/sync/portable_library_archive.dart';
import 'package:comicnotes/platform/library_folder_locations.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'writes separated readable files without copying managed comics',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'portable-library.',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final directory = Directory(p.join(workspace.path, 'portable'));
      final cloud = await Directory(p.join(workspace.path, 'cloud')).create();
      final imported = await Directory(
        p.join(workspace.path, 'documents'),
      ).create();
      final downloads = await Directory(
        p.join(workspace.path, 'offline'),
      ).create();
      final comic = await File(
        p.join(imported.path, 'fixture.cbz'),
      ).writeAsBytes([1, 2, 3]);
      final downloaded = await File(
        p.join(downloads.path, 'fixture.cbz'),
      ).writeAsBytes([4, 5]);
      final database = sqlite3.open(p.join(workspace.path, 'fixture.sqlite'));
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final notes = SqliteAnnotationStore(database);
      final links = SeriesRelatedLinksStore(database);
      final discovery = DiscoveryStore(database);
      const series = SeriesId('series-a');
      const publication = PublicationId('publication-a');
      const document = DocumentId('document-a');
      const otherSeries = SeriesId('series-b');
      const otherPublication = PublicationId('publication-b');
      const otherDocument = DocumentId('document-b');
      final now = DateTime.utc(2026, 11, 16);
      final fingerprint = 'a' * 64;
      final otherFingerprint = 'pdf-sha256:${'b' * 64}';
      catalog.add(
        LibraryEntry(
          series: Series(
            id: series,
            title: 'Fixture work',
            description: 'Fixture summary',
          ),
          publication: const Publication(
            id: publication,
            seriesId: series,
            title: 'Volume one',
          ),
          document: Document(
            id: document,
            format: DocumentFormat.cbz,
            pageCount: 4,
            fingerprint: fingerprint,
          ),
          originLocations: [comic.path],
        ),
      );
      catalog.updateProgress(
        DocumentProgress(documentId: document, pageIndex: 1, updatedAt: now),
      );
      catalog.add(
        LibraryEntry(
          series: Series(id: otherSeries, title: 'Other work'),
          publication: Publication(
            id: otherPublication,
            seriesId: otherSeries,
            title: 'Other volume',
            fullTitle: 'Other volume full title',
            number: 4,
            coverUri: Uri.file(p.join(workspace.path, 'private-cover.png')),
          ),
          document: Document(
            id: otherDocument,
            format: DocumentFormat.pdf,
            pageCount: 12,
            fingerprint: otherFingerprint,
          ),
        ),
      );
      catalog.updateProgress(
        DocumentProgress(
          documentId: otherDocument,
          pageIndex: 7,
          completed: true,
          updatedAt: now,
        ),
      );
      database.execute(
        'DELETE FROM publication_documents WHERE document_id=?',
        [otherDocument.value],
      );
      notes.save(
        Annotation(
          id: const AnnotationId('portable-a'),
          documentId: document,
          publicationId: publication,
          pageId: const PageId('page-one'),
          pageIndex: 0,
          kind: AnnotationKind.pageNote,
          title: 'Fixture note',
          body: 'A readable note.',
          createdAt: now,
          updatedAt: now,
        ),
      );
      links.add(
        series,
        url: 'https://example.invalid/fixture',
        label: 'Fixture link',
      );
      final folders = LibraryFolderLocations();
      addTearDown(folders.dispose);
      final archive = PortableLibraryArchive(
        localDirectory: directory,
        catalog: catalog,
        notes: notes,
        attachments: NoteAttachments(p.join(workspace.path, 'attachments')),
        links: links,
        discovery: discovery,
        folders: folders,
      );
      addTearDown(archive.dispose);

      await archive.refreshLocal();
      expect(archive.message, isNull);
      final cloudFolder = PortableFileFolder(cloud.path);
      await archive.refreshCloud(
        cloudFolder,
        cloudFolder.replaceIfMatches,
        'device-a',
        stillAuthorized: () => true,
      );
      expect(archive.message, isNull);

      for (final (root, filename) in [
        (directory, '本机.json'),
        (cloud, 'device-a.json'),
      ]) {
        final bookData = await File(
          p.join(root.path, '书库', filename),
        ).readAsString();
        final metadata = jsonDecode(bookData) as Map;
        expect(metadata['series'], hasLength(2));
        final works = {for (final work in metadata['series']) work['id']: work};
        expect(works[otherSeries.value]['title'], 'Other work');
        expect(works[series.value]['description'], 'Fixture summary');
        expect(
          works[series.value]['links'].single['url'],
          'https://example.invalid/fixture',
        );
        final linkedVolume = metadata['volumes'].single;
        expect(linkedVolume['document']['id'], document.value);
        final unlinked = metadata['publicationsWithoutDocuments'].single;
        expect(unlinked['id'], otherPublication.value);
        expect(unlinked['seriesId'], otherSeries.value);
        expect(unlinked['title'], 'Other volume');
        expect(unlinked['fullTitle'], 'Other volume full title');
        expect(unlinked['number'], 4);
        expect(bookData, isNot(contains(comic.path)));
        expect(bookData, isNot(contains('private-cover.png')));
        expect(bookData, isNot(contains('accounts')));
        final reading =
            jsonDecode(
                  await File(p.join(root.path, '阅读', filename)).readAsString(),
                )
                as Map;
        expect(reading['progress'], hasLength(2));
        final progress = {
          for (final item in reading['progress']) item['documentId']: item,
        };
        expect(progress[document.value]['page'], 2);
        expect(progress[document.value]['volume'], 'Volume one');
        final unlinkedProgress = progress[otherDocument.value] as Map;
        expect(unlinkedProgress['page'], 8);
        expect(unlinkedProgress['completed'], isTrue);
        expect(unlinkedProgress['fingerprint'], otherFingerprint);
        expect(unlinkedProgress, isNot(contains('work')));
        expect(unlinkedProgress, isNot(contains('volume')));
        final note = await Directory(p.join(root.path, '漫笺笔记'))
            .list()
            .where((entry) => entry is File && entry.path.endsWith('.md'))
            .cast<File>()
            .single;
        expect(await note.readAsString(), contains('A readable note.'));
        expect(
          await Directory(p.join(root.path, 'documents')).exists(),
          isFalse,
        );
        expect(await Directory(p.join(root.path, 'offline')).exists(), isFalse);
      }
      expect(await comic.readAsBytes(), [1, 2, 3]);
      expect(await downloaded.readAsBytes(), [4, 5]);
    },
  );

  test('scheduled reading refresh skips the library and notes', () async {
    final workspace = await Directory.systemTemp.createTemp(
      'portable-reading.',
    );
    addTearDown(() => workspace.delete(recursive: true));
    final database = sqlite3.openInMemory();
    final catalog = _CountingCatalog(database);
    addTearDown(catalog.close);
    final notes = _CountingNotes(database);
    final folders = LibraryFolderLocations();
    addTearDown(folders.dispose);
    final directory = Directory(p.join(workspace.path, 'portable'));
    final archive = PortableLibraryArchive(
      localDirectory: directory,
      catalog: catalog,
      notes: notes,
      attachments: NoteAttachments(p.join(workspace.path, 'attachments')),
      links: SeriesRelatedLinksStore(database),
      discovery: DiscoveryStore(database),
      folders: folders,
    );
    addTearDown(archive.dispose);

    final series = Series(id: const SeriesId('series'), title: 'Fixture work');
    const linked = DocumentId('linked');
    const unlinked = DocumentId('unlinked');
    for (final (document, title) in [
      (linked, 'Linked volume'),
      (unlinked, 'Unlinked volume'),
    ]) {
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId(document.value),
            seriesId: series.id,
            title: title,
          ),
          document: Document(
            id: document,
            format: DocumentFormat.cbz,
            pageCount: 10,
            fingerprint: document.value,
          ),
        ),
      );
    }
    void savePage(DocumentId document, int index) => catalog.updateProgress(
      DocumentProgress(
        documentId: document,
        pageIndex: index,
        updatedAt: DateTime.utc(2026, 11, 30, 0, 0, index),
      ),
    );

    savePage(linked, 1);
    savePage(unlinked, 6);
    database.execute('DELETE FROM publication_documents WHERE document_id=?', [
      unlinked.value,
    ]);
    final readingFile = File(p.join(directory.path, '阅读', '本机.json'));
    final libraryFile = File(p.join(directory.path, '书库', '本机.json'));
    Future<Map<String, Map>> readProgress() async {
      if (!await readingFile.exists()) return {};
      final reading = jsonDecode(await readingFile.readAsString()) as Map;
      return {
        for (final record in reading['progress'] as List)
          record['documentId'] as String: record as Map,
      };
    }

    archive.scheduleLocal(readingOnly: true);
    await _waitForArchive(() async => (await readProgress()).isNotEmpty);
    expect(archive.message, isNull);
    expect(await libraryFile.exists(), isFalse);
    expect(catalog.libraryExports, 0);
    expect(catalog.chapterExports, 0);
    expect(notes.syncReads, 0);
    final reading = await readProgress();
    expect(reading[linked.value], containsPair('work', 'Fixture work'));
    expect(reading[linked.value], containsPair('volume', 'Linked volume'));
    expect(reading[linked.value], containsPair('page', 2));
    expect(reading[unlinked.value], containsPair('fingerprint', 'unlinked'));
    expect(reading[unlinked.value], containsPair('page', 7));
    expect(reading[unlinked.value], isNot(contains('work')));
    expect(reading[unlinked.value], isNot(contains('volume')));

    archive.scheduleLocal();
    savePage(linked, 2);
    archive.scheduleLocal(readingOnly: true);
    await _waitForArchive(
      () async =>
          await libraryFile.exists() &&
          (await readProgress())[linked.value]?['page'] == 3 &&
          notes.syncReads == 1,
    );
    expect(archive.message, isNull);
    expect(catalog.libraryExports, 1);
    expect(catalog.chapterExports, 1);
  });
}

Future<void> _waitForArchive(Future<bool> Function() complete) async {
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 5)) {
    if (await complete()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  fail('Scheduled portable archive did not complete');
}

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog(super.database);

  int libraryExports = 0;
  int chapterExports = 0;

  @override
  Iterable<LibraryEntry> exportLibraryEntries({bool includeSynced = false}) {
    libraryExports++;
    return super.exportLibraryEntries(includeSynced: includeSynced);
  }

  @override
  List<LibraryChapterDirectory> exportChapterDirectories() {
    chapterExports++;
    return super.exportChapterDirectories();
  }
}

class _CountingNotes extends SqliteAnnotationStore {
  _CountingNotes(super.database);

  int syncReads = 0;

  @override
  List<AnnotationSyncState> readAllForSync() {
    syncReads++;
    return super.readAllForSync();
  }
}
