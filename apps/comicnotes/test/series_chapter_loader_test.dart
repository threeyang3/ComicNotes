import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/pdf_comic_document.dart';
import 'package:comicnotes/features/library/series_chapter_loader.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'PDF chapter loading reads native bookmarks without rendering pages',
    () async {
      final working = await Directory.systemTemp.createTemp(
        'pdf-series-chapters-',
      );
      addTearDown(() => working.delete(recursive: true));
      const channel = MethodChannel('comicnotes/pdf');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'open' => {
            'handle': 'directory-pdf',
            'pageCount': 10,
            'chapters': [
              {'title': '正常书签', 'page': 4},
              {'title': '越界书签', 'page': 10},
            ],
          },
          'close' => true,
          _ => throw StateError('Directory requested ${call.method}'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const input = '%PDF-test';
      final file = await File(
        '${working.path}/volume.pdf',
      ).writeAsString(input);
      final chapters = await loadSeriesVolumeChapters(
        const DocumentId('pdf-bookmarks'),
        openDocument: (id) async => PdfComicDocument.open(
          await LocalFileDataSource.open(file.path),
          id: id,
        ),
        cancellation: CancellationController().token,
      );

      expect(chapters.single.title, '正常书签');
      expect(chapters.single.pageIndex, 4);
      expect(calls, ['open', 'close']);
      expect(await file.readAsString(), input);
    },
  );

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
