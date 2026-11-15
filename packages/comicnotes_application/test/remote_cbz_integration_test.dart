import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  for (final deferred in [false, true]) {
    test(
      'saves chapter cache on ${deferred ? 'deferred preparation' : 'direct import'}',
      () async {
        final catalog = MemoryLibraryCatalog();
        final source = FakeRemoteStorageSource();
        final binding = SourceBinding(SourceRegistry([source]), source);
        final importer = AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
        );
        final cancellation = CancellationController().token;
        final locator = SourceLocator('/books/volume.cbz');
        final archive = Archive()
          ..addFile(ArchiveFile.bytes('1.png', [1, 2, 3]))
          ..addFile(ArchiveFile.bytes('2.png', [4, 5, 6]));
        final bytes = ZipEncoder().encode(archive);
        source.addFile(locator, bytes);
        if (deferred) {
          source.addFile(
            SourceLocator('${locator.value}.mangatag.json'),
            utf8.encode(
              jsonEncode({
                'version': 1,
                'format': 'cbz',
                'chapters': [
                  {
                    'title': 'Chapter two',
                    'start': {'index': 1, 'resource': '2.png'},
                  },
                ],
              }),
            ),
          );
        }
        final entry = SourceEntry(
          locator: locator,
          name: 'volume.cbz',
          kind: SourceEntryKind.file,
          size: bytes.length,
        );
        if (deferred) {
          final registered = await importer.register(
            binding: binding,
            entry: entry,
            title: 'Volume',
            newSeriesTitle: 'Series',
            cancellation: cancellation,
          );
          expect(catalog.chapterCache(registered.entry.document.id), isNull);
          expect(source.requestCount, 0);
        }

        final imported = await importer.execute(
          binding: binding,
          entry: entry,
          title: 'Volume',
          newSeriesTitle: 'Series',
          cancellation: cancellation,
        );

        expect(imported.created, !deferred);
        expect(imported.entry.document.pageCount, 2);
        expect(
          catalog.chapterCache(imported.entry.document.id)?.chapters,
          deferred ? [(title: 'Chapter two', pageIndex: 1)] : isEmpty,
        );
      },
    );
  }

  for (final disconnect in [false, true]) {
    test(
      '${disconnect ? 'disconnecting' : 'cancelling'} a reader aborts its pending sidecar lookup',
      () async {
        final remote = FakeRemoteStorageSource();
        final locator = SourceLocator('/books/volume.cbz');
        remote.addFile(
          locator,
          ZipEncoder().encode(
            Archive()..addFile(ArchiveFile.bytes('1.png', [1, 2, 3])),
          ),
        );
        final source = _GatedSiblingSource(remote);
        const documentId = DocumentId('volume');
        const replicaId = DocumentReplicaId('remote');
        final store = MemoryDocumentStore(
          documents: [
            Document(id: documentId, format: DocumentFormat.cbz, pageCount: 1),
          ],
          replicas: [
            DocumentReplica(
              id: replicaId,
              documentId: documentId,
              sourceId: source.id,
              locator: locator,
              kind: DocumentReplicaKind.remote,
            ),
          ],
        );
        final usage = ReplicaUsage();
        final open = OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: MemoryLibraryCatalog(),
          sources: SourceRegistry([source]),
          usage: usage,
        );
        final cancellation = CancellationController();
        final opening = expectLater(
          open.execute(documentId, cancellation: cancellation.token),
          throwsA(
            isA<SourceException>().having(
              (error) => error.kind,
              'kind',
              SourceErrorKind.cancelled,
            ),
          ),
        );
        await source.requestsAtLookup.future;
        if (disconnect) {
          source.session.revoke();
        } else {
          cancellation.cancel();
        }
        await opening;
        expect(await source.lookupCancelled.future, isTrue);
        expect(source.releaseLookup.isCompleted, isFalse);
        usage.deleting(replicaId)();
      },
    );
  }

  test(
    'opens a fallback remote CBZ without downloading the full archive',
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
      const savedPageId = PageId('saved-page');
      catalog.saveDocumentPages(document.id, [
        DocumentPage(
          id: savedPageId,
          pageIndex: 0,
          sourceName: '1.png',
          locator: SourcePageLocator(
            entryName: '1.png',
            entryOccurrence: 0,
            archiveOrder: 0,
            uncompressedSize: pages.first.length,
            crc32: getCrc32(pages.first),
          ),
        ),
      ]);
      final store = MemoryDocumentStore(
        documents: [document],
        replicas: [
          DocumentReplica(
            id: const DocumentReplicaId('missing-local-replica'),
            documentId: document.id,
            sourceId: const SourceId('remote'),
            locator: SourceLocator('/missing-local.cbz'),
            kind: DocumentReplicaKind.managedLocal,
          ),
          DocumentReplica(
            id: const DocumentReplicaId('remote-replica'),
            documentId: document.id,
            sourceId: const SourceId('remote'),
            locator: SourceLocator('/books/remote.cbz'),
            kind: DocumentReplicaKind.remote,
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
          DocumentReplica(
            id: const DocumentReplicaId('stale-remote-replica'),
            documentId: document.id,
            sourceId: const SourceId('remote'),
            locator: SourceLocator('/books/stale.cbz'),
            kind: DocumentReplicaKind.remote,
            updatedAt: DateTime.utc(2026, 1, 2),
          ),
        ],
      );
      final remote = FakeRemoteStorageSource(
        id: const SourceId('remote'),
        maxBytesPerRead: 4096,
      );
      remote.addFile(SourceLocator('/books/remote.cbz'), archiveBytes);
      remote.addFile(
        SourceLocator('/books/remote.cbz.mangatag.json'),
        utf8.encode(
          jsonEncode({
            'version': 1,
            'format': 'cbz',
            'fields': {
              'title': {'value': 'Supplemented volume'},
            },
            'chapters': [
              {
                'title': 'Chapter two',
                'start': {'index': 1, 'resource': '2.png'},
              },
            ],
          }),
        ),
      );
      final gatedSource = _GatedSiblingSource(remote);
      final open = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: SourceRegistry([gatedSource]),
        remoteCacheBlockSize: 64 * 1024,
        remoteCacheMaxBytes: 256 * 1024,
      );

      final opening = open.execute(document.id);
      try {
        expect(await gatedSource.requestsAtLookup.future, 0);
        await Future<void>.delayed(Duration.zero);
        expect(remote.requestCount, greaterThan(0));
      } finally {
        gatedSource.releaseLookup.complete();
      }
      final opened = await opening;
      addTearDown(opened.close);

      expect(opened.id, document.id);
      expect(
        (opened as LeasedDocument).replicaKind,
        DocumentReplicaKind.remote,
      );
      expect(
        store
            .replicasForDocument(document.id)
            .singleWhere(
              (replica) => replica.kind == DocumentReplicaKind.managedLocal,
            )
            .availability,
        DocumentAvailability.missing,
      );
      expect(opened.pageCount, pages.length);
      expect(opened.embeddedComicInfo?.title, 'Supplemented volume');
      expect(opened.embeddedComicInfo?.chapters.single.pageIndex, 1);
      expect(opened.pages.first.id, savedPageId);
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

final class _GatedSiblingSource extends SessionStorageSource {
  _GatedSiblingSource(this.remote) : super(remote, SourceSession());

  final FakeRemoteStorageSource remote;
  final requestsAtLookup = Completer<int>();
  final releaseLookup = Completer<void>();
  final lookupCancelled = Completer<bool>();

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    if (!requestsAtLookup.isCompleted) {
      requestsAtLookup.complete(remote.requestCount);
    }
    final released = releaseLookup.future;
    try {
      await (cancellation?.wait(released) ?? released);
    } finally {
      if (!lookupCancelled.isCompleted) {
        lookupCancelled.complete(cancellation?.isCancelled ?? false);
      }
    }
    return super.siblingWithSuffix(file, suffix, cancellation: cancellation);
  }
}
