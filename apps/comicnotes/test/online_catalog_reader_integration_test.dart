import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/editorial/editorial_catalog_document.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/notes/note_source_link.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

class _TrackedPageDocument extends ComicDocument {
  _TrackedPageDocument(this.id);
  @override
  final DocumentId id;
  @override
  String get fingerprint => 'opds-observation-v1:test-version';
  int closes = 0, reads = 0;
  @override
  List<DocumentPage> get documentPages => [
    const DocumentPage(
      id: PageId('opds-page-v1-test-page'),
      pageIndex: 0,
      sourceName: 'page-1',
      locator: SourcePageLocator.remote(
        resourceId: 'resource',
        contentVersion: 'version',
        pageIndex: 0,
        renditionMaxWidth: 2048,
      ),
    ),
  ];
  @override
  List<ComicPage> get pages => [
    for (final p in documentPages)
      ComicPage(
        id: p.id,
        index: p.pageIndex,
        locator: p.locator,
        sourceName: p.sourceName,
        size: 0,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    reads++;
    return Uint8List(0);
  }

  @override
  Future<void> close() async {
    closes++;
  }
}

class _ObservedCoverCache extends CoverCache {
  _ObservedCoverCache(String directory)
    : super(
        directory: directory,
        openDocument: (_) => throw StateError('unexpected cover source read'),
      );
  int loadCalls = 0;
  bool sourcePaused = false;
  @override
  void setSourceWorkPaused(bool paused) {
    sourcePaused = paused;
    super.setSourceWorkPaused(paused);
  }

  @override
  Future<File?> load(
    Document document, {
    bool cachedOnly = false,
    CoverPriority priority = CoverPriority.normal,
  }) async {
    loadCalls++;
    return null;
  }
}

LibraryEntry _entry(Document document, {DocumentReplica? replica}) {
  final series = Series(
    id: SeriesId('series-${document.id.value}'),
    title: 'Existing series',
  );
  return LibraryEntry(
    series: series,
    publication: Publication(
      id: PublicationId('publication-${document.id.value}'),
      seriesId: series.id,
      title: document.title ?? 'Existing title',
      type: PublicationType.other,
    ),
    document: document,
    documentPages: document.pages,
    replica: replica,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({SqliteLibraryCatalog catalog, _ObservedCoverCache covers})>
  setupLibrary() async {
    final directory = await Directory.systemTemp.createTemp(
      'manjian-opds-reader-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final catalog = SqliteLibraryCatalog(database);
    final covers = _ObservedCoverCache(directory.path);
    addTearDown(covers.dispose);
    return (catalog: catalog, covers: covers);
  }

  test(
    'external opens retain foreground and cover pause until every reader closes',
    () async {
      final library = await setupLibrary();
      final registry = SourceRegistry();
      final importer = AddRemotePublication(
        catalog: library.catalog,
        validateFirstPage: checkImage,
      );
      var ordinaryOpens = 0, previewOpens = 0;
      final controller = RemotePreparationController(
        catalog: library.catalog,
        registry: registry,
        importer: importer,
        covers: library.covers,
        openRaw: (_) async {
          ordinaryOpens++;
          throw StateError('wrong reader');
        },
        openPreview: (_, {cancellation, required readMobiByPage}) async {
          previewOpens++;
          return null;
        },
      );
      addTearDown(controller.dispose);
      final waiting = Completer<ComicDocument>();
      var opens = 0;
      final first = _TrackedPageDocument(const DocumentId('opds-a'));
      final second = _TrackedPageDocument(const DocumentId('opds-b'));
      controller.isCatalogDocument = (id) => id.value.startsWith('opds-');
      controller.openCatalogDocument = (id, token) async {
        opens++;
        return opens == 1 ? waiting.future : second;
      };
      final opening = controller.open(first.id);
      expect(controller.isReading, isTrue);
      expect(library.covers.sourcePaused, isTrue);
      waiting.complete(first);
      final a = await opening;
      final b = await controller.open(second.id);
      expect(a, isA<LeasedDocument>());
      expect(ordinaryOpens, 0);
      expect(previewOpens, 0);
      expect(
        first.reads,
        0,
        reason: 'Opening the adapter does not pre-read a cover',
      );
      await a.close();
      expect(first.closes, 1);
      expect(controller.isReading, isTrue);
      expect(library.covers.sourcePaused, isTrue);
      await a.close();
      expect(first.closes, 1);
      await b.close();
      expect(second.closes, 1);
      expect(controller.isReading, isFalse);
      expect(library.covers.sourcePaused, isFalse);
    },
  );

  test(
    'cancelling an opening rejects and closes a late catalog document',
    () async {
      final library = await setupLibrary();
      final controller = RemotePreparationController(
        catalog: library.catalog,
        registry: SourceRegistry(),
        importer: AddRemotePublication(
          catalog: library.catalog,
          validateFirstPage: checkImage,
        ),
        covers: library.covers,
        openRaw: (_) => throw StateError('unexpected opener'),
      );
      addTearDown(controller.dispose);
      final waiting = Completer<ComicDocument>();
      CancellationToken? delivered;
      controller.openCatalogDocument = (_, token) {
        delivered = token;
        return waiting.future;
      };
      final cancel = CancellationController();
      final opening = controller.open(
        const DocumentId('opds-late'),
        cancellation: cancel.token,
      );
      final check = expectLater(
        opening,
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      cancel.cancel();
      expect(delivered?.isCancelled, isTrue);
      final late = _TrackedPageDocument(const DocumentId('opds-late'));
      waiting.complete(late);
      await check;
      expect(late.closes, 1);
      expect(controller.isReading, isFalse);
      expect(library.covers.sourcePaused, isFalse);
    },
  );

  test(
    'disposing preparation cancels its catalog callback and releases the lease',
    () async {
      final library = await setupLibrary();
      final controller = RemotePreparationController(
        catalog: library.catalog,
        registry: SourceRegistry(),
        importer: AddRemotePublication(
          catalog: library.catalog,
          validateFirstPage: checkImage,
        ),
        covers: library.covers,
        openRaw: (_) => throw StateError('unexpected opener'),
      );
      CancellationToken? delivered;
      controller.openCatalogDocument = (_, token) {
        delivered = token;
        return token!.wait(Completer<ComicDocument>().future);
      };
      final opening = controller.open(const DocumentId('opds-cancelled'));
      final check = expectLater(
        opening,
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      controller.dispose();
      await check;
      expect(delivered?.isCancelled, isTrue);
      expect(controller.isReading, isFalse);
    },
  );

  test(
    'promoted OPDS never enters background, cover or sidecar preparation before hooks attach',
    () async {
      final library = await setupLibrary();
      final remote = RemoteFixture(remoteArchive(count: 1));
      final registry = SourceRegistry([remote]);
      const id = DocumentId('opds-unprepared');
      final replica = DocumentReplica(
        id: const DocumentReplicaId('opds-replica'),
        documentId: id,
        sourceId: remote.id,
        location: 'opaque-file',
        kind: DocumentReplicaKind.remote,
      );
      library.catalog.add(
        _entry(
          Document(id: id, format: DocumentFormat.cbz, pageCount: 0),
          replica: replica,
        ),
      );
      var sidecarReads = 0, rawOpens = 0;
      final controller = RemotePreparationController(
        catalog: library.catalog,
        registry: registry,
        importer: AddRemotePublication(
          catalog: library.catalog,
          validateFirstPage: checkImage,
        ),
        covers: library.covers,
        openRaw: (_) async {
          rawOpens++;
          throw StateError('unexpected opener');
        },
        readMangaTagMetadata: (_, {cancellation}) async {
          sidecarReads++;
          return null;
        },
      );
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);
      controller.schedule();
      await Future<void>.delayed(Duration.zero);
      expect(remote.opens, 0);
      expect(remote.stats, 0);
      expect(
        library.catalog.browseDocument(id)?.document.needsPreparation,
        isTrue,
      );
      expect(await controller.prepareForCover(id, retryFailed: true), isNull);
      await controller.prepareForDownload(
        id,
        replica,
        CancellationController().token,
      );
      expect(await controller.repairCovers([id]), (ready: 0, failed: 1));
      expect(await controller.fillMangaTagMetadata([id]), (
        updated: 0,
        unchanged: 0,
        missing: 1,
        failed: 0,
      ));
      expect(remote.opens, 0);
      expect(rawOpens, 0);
      expect(sidecarReads, 0);
      expect(library.covers.loadCalls, 0);
      expect(controller.isReading, isFalse);
      await expectLater(
        controller.open(id),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.unavailable,
          ),
        ),
      );
      expect(controller.isReading, isFalse);
    },
  );

  test(
    'existing cloud CBZ keeps its original preparation and close path',
    () async {
      final library = await setupLibrary();
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: library.catalog,
        validateFirstPage: checkImage,
      );
      final imported = await importer.register(
        binding: SourceBinding(registry, remote),
        entry: candidate,
        title: 'Existing comic',
        newSeriesTitle: 'Existing series',
        cancellation: CancellationController().token,
      );
      var catalogCalls = 0;
      final controller = RemotePreparationController(
        catalog: library.catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) => throw StateError('Must retain the inspected handle'),
      )..setWindowHidden(true);
      addTearDown(controller.dispose);
      controller.isCatalogDocument = (_) => false;
      controller.openCatalogDocument = (_, _) async {
        catalogCalls++;
        throw StateError('wrong opener');
      };
      final document = await controller.open(imported.entry.document.id);
      addTearDown(document.close);
      expect(controller.isReading, isTrue);
      expect(remote.opens, 1);
      expect(catalogCalls, 0);
      expect(document.pageCount, 2);
      expect(document.pageAt(0).locator.isArchive, isTrue);
      await checkImage(await document.readPage(0));
      expect(
        library.catalog.browseDocument(document.id)?.document.needsPreparation,
        isFalse,
      );
      await document.close();
      expect(controller.isReading, isFalse);
      expect(remote.closes, 1);
    },
  );

  test(
    'typed remote pages can form read-only metadata snapshots and stable note links',
    () async {
      final library = await setupLibrary();
      const id = DocumentId('opds-page-source');
      final remote = _TrackedPageDocument(id);
      library.catalog.add(
        _entry(
          Document(
            id: id,
            format: DocumentFormat.remotePages,
            pageCount: 1,
            fingerprint: remote.fingerprint,
            pages: remote.documentPages,
          ),
        ),
      );
      final snapshot = editorialCatalogSnapshot(library.catalog, id);
      addTearDown(snapshot.close);
      expect(snapshot.pageAt(0).size, 0);
      expect(snapshot.pageAt(0).locator.isArchive, isFalse);
      expect(snapshot.pageAt(0).id, remote.pageAt(0).id);
      final link = NoteSourceLink(
        documentId: id,
        annotationId: const AnnotationId('note-a'),
        pageId: remote.pageAt(0).id,
      );
      final parsed = NoteSourceLink.parse(link.uri.toString());
      expect(parsed.documentId, id);
      expect(parsed.pageId, remote.pageAt(0).id);
      expect(parsed.annotationId, const AnnotationId('note-a'));
    },
  );

  test(
    'editorial sessions reject remote formats and typed pages before any sidecar work',
    () async {
      final library = await setupLibrary();
      for (final format in [DocumentFormat.remotePages, DocumentFormat.cbz]) {
        final id = DocumentId('opds-editorial-${format.name}');
        final remote = _TrackedPageDocument(id);
        library.catalog.add(
          _entry(
            Document(
              id: id,
              format: format,
              pageCount: 1,
              fingerprint: remote.fingerprint,
              pages: remote.documentPages,
            ),
          ),
        );
        expect(
          () => EditorialSession(
            catalog: library.catalog,
            document: remote,
            native: NativeEditorial(),
            localPath: null,
            readable: false,
          ),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('在线按页漫画'),
            ),
          ),
        );
        expect(remote.reads, 0);
      }
    },
  );
}
