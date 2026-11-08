import 'dart:typed_data';

import 'package:comicnotes/features/documents/document_capabilities.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes/features/offline/download_queue_ui.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/source_errors.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart'
    show OfflineFixture, StreamedRemote, queuedState;
import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iPad blocks PDF without changing the default desktop capabilities',
    () {
      for (final format in [
        DocumentFormat.cbz,
        DocumentFormat.epub,
        DocumentFormat.mobi,
      ]) {
        expect(DocumentCapabilities.ipad.supports(format), isTrue);
      }
      expect(DocumentCapabilities.all.supports(DocumentFormat.pdf), isTrue);
      expect(DocumentCapabilities.ipad.supports(DocumentFormat.pdf), isFalse);
      const error = DocumentCapabilityException(
        DocumentCapabilities.ipadPdfUnavailable,
      );
      expect(sourceMessage(error), DocumentCapabilities.ipadPdfUnavailable);
      expect(downloadQueueReason(error.code), error.message);
      expect(
        const LocalDocumentFactory().capabilities,
        DocumentCapabilities.all,
      );
    },
  );

  test(
    'iPad factory rejects direct PDF open and inspection before reading',
    () async {
      const factory = LocalDocumentFactory(
        capabilities: DocumentCapabilities.ipad,
      );
      final source = _UnusedDataSource();
      await expectLater(
        factory.open(
          document: _pdfEntry(const SourceId('source'), 3).document,
          source: source,
          pageMap: const [],
        ),
        throwsA(isA<DocumentCapabilityException>()),
      );
      final inspectionSource = _UnusedDataSource();
      await expectLater(
        factory.inspect(
          id: const DocumentId('unprepared-pdf'),
          format: DocumentFormat.pdf,
          source: inspectionSource,
        ),
        throwsA(isA<DocumentCapabilityException>()),
      );
      for (final input in [source, inspectionSource]) {
        expect(input.accesses, 0);
        expect(input.closes, 1);
      }
    },
  );

  for (final pageCount in [0, 3]) {
    test(
      'iPad preserves a $pageCount-page PDF without preparing or opening it',
      () async {
        final remote = RemoteFixture(Uint8List(0));
        final registry = SourceRegistry([remote]);
        final entry = _pdfEntry(remote.id, pageCount);
        final catalog = MemoryLibraryCatalog([entry]);
        var rawOpens = 0, previewOpens = 0;
        final preparations = RemotePreparationController(
          catalog: catalog,
          registry: registry,
          importer: AddRemotePublication(
            catalog: catalog,
            validateFirstPage: checkImage,
          ),
          capabilities: DocumentCapabilities.ipad,
          openRaw: (_) async {
            rawOpens++;
            throw StateError('unsupported PDF reached the native opener');
          },
          openPreview: (_, {cancellation, required readMobiByPage}) async {
            previewOpens++;
            throw StateError('unsupported PDF reached a preview opener');
          },
        );
        addTearDown(preparations.dispose);
        // Let the scheduled background drain run against the synced entry.
        await Future<void>.delayed(Duration.zero);
        await expectLater(
          preparations.open(entry.document.id),
          throwsA(isA<DocumentCapabilityException>()),
        );
        await expectLater(
          preparations.prepareForDownload(
            entry.document.id,
            entry.replica!,
            CancellationController().token,
          ),
          throwsA(isA<DocumentCapabilityException>()),
        );
        expect(preparations.isReading, isFalse);
        expect(
          preparations.status(entry.document),
          DocumentCapabilities.ipadPdfUnavailable,
        );
        expect(
          [rawOpens, previewOpens, remote.stats, remote.opens, remote.reads],
          [0, 0, 0, 0, 0],
        );
        final preserved = catalog.entries.single;
        expect(preserved.document.id, entry.document.id);
        expect(preserved.document.pageCount, pageCount);
        expect(preserved.document.preparationError, isNull);
        expect(preserved.progress, same(entry.progress));
      },
    );

    test(
      'restored $pageCount-page PDF queue blocks whole-file downloads',
      () async {
        final fixture = OfflineFixture();
        await fixture.init();
        addTearDown(fixture.close);
        final remote = StreamedRemote(Uint8List(0));
        fixture.registry.register(remote);
        final entry = _pdfEntry(remote.id, pageCount);
        fixture.catalog.add(entry);
        final offline = OfflineCoordinator(
          store: fixture.store,
          documents: fixture.documents,
          replicas: fixture.documents,
          registry: fixture.registry,
          files: fixture.files,
          usage: fixture.usage,
          validateImage: checkImage,
          catalog: fixture.catalog,
          validateFormat: DocumentCapabilities.ipad.requireSupported,
        );
        final store = SqliteDownloadQueueStore(fixture.db);
        store.save([
          DownloadQueueItem(
            documentId: entry.document.id,
            position: 0,
            state: DownloadQueueState.waiting,
            sourceReplicaId: entry.replica!.id,
            sourceId: remote.id,
          ),
        ]);
        final queue = DownloadQueue(
          store: store,
          offline: offline,
          readingActivity: const AlwaysStoppedAnimation(false),
          isReading: () => false,
          inspect: (_, _, _) async =>
              fail('this queue entry skips preparation'),
        )..recover();
        addTearDown(queue.dispose);
        queue.start();
        await queuedState(
          queue,
          entry.document.id,
          DownloadQueueState.needsAttention,
        ).timeout(const Duration(seconds: 5));
        expect(
          queue.itemFor(entry.document.id)?.reason,
          'formatUnavailableOnDevice',
        );
        expect(
          [remote.stats, remote.downloadOpens, remote.opens, remote.reads],
          [0, 0, 0, 0],
        );
        expect(offline.status(entry.document.id), isNull);
        final preserved = fixture.catalog.browseDocument(entry.document.id)!;
        expect(preserved.document.pageCount, pageCount);
        expect(preserved.progress?.pageIndex, entry.progress?.pageIndex);
        expect(
          fixture.documents.replicasForDocument(entry.document.id),
          hasLength(1),
        );
      },
    );
  }

  testWidgets(
    'iPad explains PDF rows and excludes them from folder imports',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pdf = SourceEntry(
        locator: SourceLocator('synced-pdf'),
        name: '已同步.pdf',
        kind: SourceEntryKind.file,
      );
      final nested = SourceEntry(
        locator: SourceLocator('nested'),
        name: '子文件夹',
        kind: SourceEntryKind.directory,
      );
      final otherPdf = SourceEntry(
        locator: SourceLocator('nested-pdf'),
        name: '尚未入库.pdf',
        kind: SourceEntryKind.file,
      );
      final remote = RemoteFixture(Uint8List(0));
      remote.directories[childDirectory.locator] = [candidate, pdf, nested];
      remote.directories[nested.locator] = [otherPdf];
      final catalog = MemoryLibraryCatalog();
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final saved = await importer.register(
        binding: SourceBinding(registry, remote),
        entry: pdf,
        title: '已有 PDF',
        newSeriesTitle: 'Series',
        cancellation: CancellationController().token,
      );
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        deferredImport: true,
        describeSources: () => [
          BrowseSourceInfo(
            remote.id,
            'Synthetic',
            SourceLocator('opaque-root'),
            '',
          ),
        ],
      );
      addTearDown(sources.dispose);
      await sources.select(sources.sources.single);
      await sources.enter(childDirectory);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SourcesScreen(
              controller: sources,
              capabilities: DocumentCapabilities.ipad,
              onShow: (_) => fail('PDF must not launch a reader'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(DocumentCapabilities.ipadPdfUnavailable),
        findsOneWidget,
      );
      expect(find.byType(Checkbox), findsOneWidget);
      final existingAction = tester.widget<TextButton>(
        find.widgetWithText(TextButton, '在书库显示'),
      );
      expect(existingAction.onPressed, isNull);
      await tester.tap(find.text(pdf.name));
      await tester.pumpAndSettle();
      expect(find.text('加入书库'), findsNothing);
      await tester.tap(find.text('选择可导入漫画'));
      await tester.pumpAndSettle();
      expect(find.text('导入所选 1 本'), findsOneWidget);
      await tester.tap(find.text('清除选择'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入当前文件夹'));
      await tester.pumpAndSettle();
      expect(find.text('导入 1 本漫画'), findsOneWidget);
      await tester.tap(find.text('加入书库'));
      await tester.pumpAndSettle();
      expect(catalog.entries, hasLength(2));
      expect(
        catalog.findRemote(remote.id, pdf.locator)?.document.id,
        saved.entry.document.id,
      );
      expect(catalog.findRemote(remote.id, candidate.locator), isNotNull);
      expect(catalog.findRemote(remote.id, otherPdf.locator), isNull);
      expect([remote.stats, remote.opens, remote.reads], [0, 0, 0]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

LibraryEntry _pdfEntry(SourceId source, int pageCount) {
  const id = DocumentId('synced-pdf');
  final series = Series(id: const SeriesId('series'), title: 'Series');
  final pages = List<DocumentPage>.generate(
    pageCount,
    (index) => DocumentPage(
      id: PageId('pdf-$index'),
      pageIndex: index,
      sourceName: 'Page $index',
      locator: SourcePageLocator(
        entryName: '$index',
        entryOccurrence: 0,
        archiveOrder: index,
        uncompressedSize: 1,
        crc32: 0,
      ),
    ),
  );
  return LibraryEntry(
    series: series,
    publication: Publication(
      id: const PublicationId('pdf-publication'),
      seriesId: series.id,
      title: 'Synced PDF',
    ),
    document: Document(
      id: id,
      format: DocumentFormat.pdf,
      pageCount: pageCount,
      fingerprint: pageCount == 0 ? null : 'pdf-range-v1:fixture',
      pages: pages,
    ),
    documentPages: pages,
    replica: DocumentReplica(
      id: const DocumentReplicaId('pdf-replica'),
      documentId: id,
      sourceId: source,
      locator: SourceLocator('synced-pdf'),
      kind: DocumentReplicaKind.remote,
      updatedAt: DateTime.utc(2026),
    ),
    progress: pageCount == 0
        ? null
        : DocumentProgress(
            documentId: id,
            pageId: pages[1].id,
            pageIndex: 1,
            updatedAt: DateTime.utc(2026),
          ),
  );
}

class _UnusedDataSource implements RandomAccessDataSource {
  int accesses = 0;
  int closes = 0;

  @override
  String get identifier => 'unsupported-pdf';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    accesses++;
    throw StateError('unsupported PDF must not read its source');
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    accesses++;
    throw StateError('unsupported PDF must not read its source');
  }

  @override
  Future<void> close() async {
    closes++;
  }
}
