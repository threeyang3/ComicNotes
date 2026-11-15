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
      final now = DateTime.utc(2026, 11, 16);
      final fingerprint = 'a' * 64;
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
        expect(metadata['series'].single['description'], 'Fixture summary');
        expect(
          metadata['series'].single['links'].single['url'],
          'https://example.invalid/fixture',
        );
        expect(bookData, isNot(contains(comic.path)));
        expect(bookData, isNot(contains('accounts')));
        final reading =
            jsonDecode(
                  await File(p.join(root.path, '阅读', filename)).readAsString(),
                )
                as Map;
        expect(reading['progress'].single['page'], 2);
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
}
