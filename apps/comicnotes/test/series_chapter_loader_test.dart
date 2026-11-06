import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/library/series_chapter_loader.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads remote chapter metadata and releases its source', () async {
    final random = Random(42);
    final archive = Archive();
    for (var index = 0; index < 3; index++) {
      archive.addFile(
        ArchiveFile.bytes(
          '$index.png',
          List.generate(256 * 1024, (_) => random.nextInt(256)),
        ),
      );
    }
    archive.addFile(
      ArchiveFile.bytes(
        'ComicInfo.xml',
        utf8.encode('''
<ComicInfo><Title>卷册</Title></ComicInfo>
'''),
      ),
    );
    final bytes = ZipEncoder().encode(archive);
    final locator = SourceLocator('/volume.cbz');
    final remote = FakeRemoteStorageSource()
      ..addFile(locator, bytes)
      ..addFile(
        SourceLocator('/volume.cbz.mangatag.json'),
        utf8.encode(
          jsonEncode({
            'version': 1,
            'format': 'cbz',
            'chapters': [
              {
                'title': '第一话',
                'start': {'index': 1, 'resource': '1.png'},
              },
            ],
          }),
        ),
      );
    final document = Document(
      id: const DocumentId('volume'),
      format: DocumentFormat.cbz,
      pageCount: 3,
    );
    final replica = DocumentReplica(
      id: const DocumentReplicaId('remote-volume'),
      documentId: document.id,
      sourceId: remote.id,
      locator: locator,
      kind: DocumentReplicaKind.remote,
    );
    final store = MemoryDocumentStore(
      documents: [document],
      replicas: [replica],
    );
    final catalog = MemoryLibraryCatalog();
    final usage = ReplicaUsage();
    final open = OpenDocumentUseCase(
      documents: store,
      replicas: store,
      pageMaps: catalog,
      sources: SourceRegistry([remote]),
      usage: usage,
      remoteCacheBlockSize: 64 * 1024,
    );
    final cancellation = CancellationController();

    final chapters = await loadSeriesVolumeChapters(
      document.id,
      openDocument: open.execute,
      openVolumeDocument: (id, token) => open.execute(id, cancellation: token),
      cancellation: cancellation.token,
    );

    expect(chapters.single.title, '第一话');
    expect(chapters.single.pageIndex, 1);
    expect(remote.bytesRead, lessThan(bytes.length ~/ 2));
    expect(catalog.pagesForDocument(document.id), isEmpty);
    // Deleting is blocked while a lease is still held by the open document.
    usage.deleting(replica.id)();
  });
}
