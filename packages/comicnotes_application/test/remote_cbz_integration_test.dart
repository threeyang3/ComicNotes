import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'opens a CBZ from fake remote without downloading the full archive',
    () async {
      final random = Random(42);
      final pages = <Uint8List>[
        for (var page = 0; page < 6; page++)
          Uint8List.fromList(
            List<int>.generate(256 * 1024, (_) => random.nextInt(256)),
          ),
      ];
      final archive = Archive();
      for (var page = 0; page < pages.length; page++) {
        archive.addFile(ArchiveFile.bytes('${page + 1}.png', pages[page]));
      }
      final archiveBytes = Uint8List.fromList(ZipEncoder().encode(archive));

      final document = Document(
        id: const DocumentId('remote-document'),
        format: DocumentFormat.cbz,
        pageCount: pages.length,
      );
      final publication = Publication(
        id: const PublicationId('publication'),
        seriesId: const SeriesId('series'),
        title: 'Remote volume',
      );
      final catalog = MemoryLibraryCatalog([
        LibraryEntry(
          series: Series(id: const SeriesId('series'), title: 'Remote Series'),
          publication: publication,
          document: document,
        ),
      ]);
      final store = MemoryDocumentStore(
        documents: [document],
        replicas: [
          DocumentReplica(
            id: const DocumentReplicaId('remote-replica'),
            documentId: document.id,
            sourceId: const SourceId('remote'),
            locator: SourceLocator('/books/remote.cbz'),
            kind: DocumentReplicaKind.remote,
          ),
        ],
      );
      final remote = FakeRemoteStorageSource(
        id: const SourceId('remote'),
        maxBytesPerRead: 4096,
      );
      remote.addFile(SourceLocator('/books/remote.cbz'), archiveBytes);
      final open = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: SourceRegistry([remote]),
        remoteCacheBlockSize: 64 * 1024,
        remoteCacheMaxBytes: 256 * 1024,
      );

      final opened = await open.execute(document.id);
      addTearDown(opened.close);

      expect(opened.id, document.id);
      expect(opened.pageCount, pages.length);
      expect(await opened.readPage(0), pages.first);
      expect(
        opened.pages.map((page) => page.id).toSet(),
        hasLength(pages.length),
      );
      expect(remote.bytesRead, lessThan(archiveBytes.length));
      expect(remote.requestCount, greaterThan(1));
    },
  );
}
