import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<RemoteImportResult> register(
    AddRemotePublication importer,
    SourceRegistry registry,
    RemoteFixture remote,
    String name,
  ) => importer.register(
    binding: SourceBinding(registry, remote),
    entry: SourceEntry(
      locator: SourceLocator(name),
      name: '$name.cbz',
      kind: SourceEntryKind.file,
      size: remote.bytes.length,
      revision: remote.revision,
    ),
    title: name,
    newSeriesTitle: 'Series',
    cancellation: CancellationController().token,
  );

  test(
    'quick batch registration uses zero network calls and survives SQLite reopen',
    () async {
      final dir = Directory.systemTemp.createTempSync('manjian-pending-');
      final file = '${dir.path}/library.sqlite';
      var db = sqlite3.open(file);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      var catalog = SqliteLibraryCatalog(db);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      var queued = 0;
      final controller = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        onRegistered: () => queued++,
        deferredImport: true,
        describeSources: () => [
          BrowseSourceInfo(remote.id, 'Test', SourceLocator('root'), ''),
        ],
      );
      await controller.select(controller.sources.single);
      final results = await controller.addBatch([
        candidate,
        SourceEntry(
          locator: SourceLocator('two'),
          name: 'two.cbz',
          kind: SourceEntryKind.file,
        ),
      ], newSeriesTitle: 'Series');
      expect(results.every((r) => r.result?.created == true), isTrue);
      expect(
        [remote.stats, remote.opens, remote.reads, remote.transferred],
        [0, 0, 0, 0],
      );
      expect(queued, 2);
      expect(catalog.seriesSummaries, hasLength(1));
      final ids = catalog.entries.map((e) => e.document.id).toSet();
      controller.dispose();
      db.dispose();
      db = sqlite3.open(file);
      catalog = SqliteLibraryCatalog(db);
      expect(catalog.entries.map((e) => e.document.id).toSet(), ids);
      expect(catalog.entries.every((e) => e.document.needsPreparation), isTrue);
      final duplicate =
          await AddRemotePublication(
            catalog: catalog,
            validateFirstPage: checkImage,
          ).register(
            binding: SourceBinding(registry, remote),
            entry: candidate,
            title: 'renamed',
            newSeriesTitle: 'wrong',
            cancellation: CancellationController().token,
          );
      expect(duplicate.created, isFalse);
      expect(catalog.seriesSummaries.single.series.title, 'Series');
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.dispose();
      dir.deleteSync(recursive: true);
    },
  );

  test(
    'background batches avoid per-book library scans and recheck queued work',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = _CountingCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 1));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final ids = <DocumentId>[];
      for (var i = 0; i < 12; i++) {
        ids.add(
          (await register(
            importer,
            registry,
            remote,
            'book-$i',
          )).entry.document.id,
        );
      }
      final skipped = catalog.summaryEntries[1].document.id;
      catalog.fullScans = 0;
      final entered = Completer<void>(), resume = Completer<void>();
      remote.beforeStat = () async {
        if (!entered.isCompleted) {
          entered.complete();
          await resume.future;
        }
      };
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) => throw StateError('background work opened a reader'),
      );
      addTearDown(coordinator.dispose);
      final ready = Completer<void>();
      coordinator.addListener(() {
        if (!ready.isCompleted &&
            ids
                .where((id) => id != skipped)
                .every(
                  (id) =>
                      !catalog.browseDocument(id)!.document.needsPreparation,
                )) {
          ready.complete();
        }
      });
      await entered.future.timeout(const Duration(seconds: 5));
      try {
        // Changes after the first snapshot must take effect before work starts.
        catalog.setPreparationError(skipped, 'requires explicit retry');
        ids.add(
          (await register(
            importer,
            registry,
            remote,
            'late-book',
          )).entry.document.id,
        );
        coordinator.schedule();
        await Future<void>.delayed(Duration.zero);
      } finally {
        resume.complete();
      }
      await ready.future.timeout(const Duration(seconds: 10));
      await Future<void>.delayed(Duration.zero);
      // Initial batch, late arrival and at most one empty follow-up scan.
      expect(catalog.fullScans, lessThanOrEqualTo(3));
      expect(
        catalog.browseDocument(skipped)!.document.preparationError,
        'requires explicit retry',
      );
      expect(remote.opens, 12);
      expect(remote.closes, remote.opens);
    },
  );

  test(
    'background resumes pending jobs, preserves IDs and records failed inspection',
    () async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final added = await register(importer, registry, remote, 'one');
      final done = Completer<void>();
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) => throw StateError('not opening'),
      );
      coordinator.addListener(() {
        if (!catalog.entries.single.document.needsPreparation &&
            !done.isCompleted) {
          done.complete();
        }
      });
      await done.future.timeout(const Duration(seconds: 5));
      final ready = catalog.entries.single;
      expect(ready.document.pageCount, 2);
      expect(ready.documentPages, hasLength(2));
      expect(ready.publication.id, added.entry.publication.id);
      expect(ready.replica!.id, added.entry.replica!.id);
      expect(ready.replica!.fingerprint, ready.document.fingerprint);
      coordinator.dispose();
      db.dispose();
    },
  );

  test(
    'a hidden window defers automatic inspection but permits explicit opens',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final first = await register(importer, registry, remote, 'one');
      final second = await register(importer, registry, remote, 'two');
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      );
      addTearDown(coordinator.dispose);
      coordinator.setWindowHidden(true);
      coordinator.schedule();
      await Future<void>.delayed(Duration.zero);
      expect(remote.stats, 0);

      final opened = await coordinator.open(first.entry.document.id);
      expect(opened.pageCount, 2);
      await opened.close();
      await Future<void>.delayed(Duration.zero);
      final secondId = second.entry.document.id;
      expect(catalog.browseDocument(secondId)!.document.needsPreparation, true);

      final ready = Completer<void>();
      coordinator.addListener(() {
        if (!ready.isCompleted &&
            !catalog.browseDocument(secondId)!.document.needsPreparation) {
          ready.complete();
        }
      });
      coordinator.setWindowHidden(false);
      await ready.future.timeout(const Duration(seconds: 5));
      expect(catalog.browseDocument(secondId)!.document.pageCount, 2);
    },
  );

  test(
    'foreground bypasses slow unrelated job and pauses remaining background work',
    () async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final slow = RemoteFixture(
        remoteArchive(count: 2),
        id: const SourceId('slow'),
      );
      final fast = RemoteFixture(
        remoteArchive(count: 2),
        id: const SourceId('fast'),
      );
      final registry = SourceRegistry([slow, fast]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      await register(importer, registry, slow, 'one');
      final firstGate = Completer<void>(), entered = Completer<void>();
      slow.beforeStat = () async {
        if (!entered.isCompleted) entered.complete();
        await firstGate.future;
      };
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      );
      await entered.future.timeout(const Duration(seconds: 5));
      final target = await register(importer, registry, fast, 'two');
      final third = await register(importer, registry, fast, 'three');
      final opened = await coordinator
          .open(target.entry.document.id)
          .timeout(const Duration(seconds: 5));
      expect(opened.pageCount, 2);
      firstGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        catalog.entries
            .firstWhere((e) => e.document.id == third.entry.document.id)
            .document
            .needsPreparation,
        isTrue,
      );
      final ready = Completer<void>();
      coordinator.addListener(() {
        if (!catalog.entries
                .firstWhere((e) => e.document.id == third.entry.document.id)
                .document
                .needsPreparation &&
            !ready.isCompleted) {
          ready.complete();
        }
      });
      await opened.close();
      await ready.future.timeout(const Duration(seconds: 5));
      coordinator.dispose();
      db.dispose();
    },
  );

  test(
    'failed entry is retained and explicitly opening retries without duplicate',
    () async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final added = await register(importer, registry, remote, 'one');
      remote.readError = StateError('synthetic failure');
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      );
      final failed = Completer<void>();
      coordinator.addListener(() {
        if (catalog.entries.single.document.preparationError != null &&
            !failed.isCompleted) {
          failed.complete();
        }
      });
      await failed.future.timeout(const Duration(seconds: 5));
      expect(catalog.entries.single.document.needsPreparation, isTrue);
      remote.readError = null;
      final opened = await coordinator.open(added.entry.document.id);
      expect(opened.pageCount, 2);
      expect(catalog.entries, hasLength(1));
      expect(catalog.entries.single.document.preparationError, isNull);
      await opened.close();
      coordinator.dispose();
      db.dispose();
    },
  );
  test(
    'changed pending file is reported; explicit retry can inspect current version',
    () async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final added = await register(importer, registry, remote, 'one');
      remote.revision = 'v2';
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      );
      await expectLater(
        coordinator.open(added.entry.document.id),
        throwsA(isA<RemoteImportException>()),
      );
      expect(catalog.entries.single.document.preparationError, contains('版本'));
      expect(catalog.entries.single.document.needsPreparation, isTrue);
      final document = await coordinator.open(added.entry.document.id);
      expect(document.pageCount, 2);
      expect(catalog.entries.single.publication.id, added.entry.publication.id);
      await document.close();
      coordinator.dispose();
      db.dispose();
    },
  );

  test('cancelled foreground inspection preserves a pending entry', () async {
    final catalog = MemoryLibraryCatalog();
    final remote = RemoteFixture(remoteArchive(count: 2));
    final registry = SourceRegistry([remote]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
    );
    final added = await register(importer, registry, remote, 'one');
    final id = added.entry.document.id;
    // Cancelling a retry must preserve the original failure and must not
    // publish a synthetic "cancelled" preparation failure.
    catalog.setPreparationError(id, '此前的解析失败');
    final entered = Completer<void>(), releaseOpen = Completer<void>();
    remote.beforeOpen = () {
      entered.complete();
      return releaseOpen.future;
    };
    final coordinator = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: importer,
      openRaw: (_) => throw StateError('cancelled inspection must not open'),
    );
    addTearDown(coordinator.dispose);
    final cancellation = CancellationController();
    final result = expectLater(
      coordinator.open(id, cancellation: cancellation.token),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
    await entered.future.timeout(const Duration(seconds: 5));
    cancellation.cancel();
    expect(coordinator.isReading, isTrue);
    releaseOpen.complete();
    await result;
    expect(coordinator.isReading, isFalse);
    expect(catalog.entries.single.document.needsPreparation, isTrue);
    expect(catalog.entries.single.document.preparationError, '此前的解析失败');
    expect(remote.opens, 1);
    expect(remote.closes, 1);
    expect(remote.reads, 0);
  });

  test(
    'download inspection uses the selected replica without opening a reader',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final documents = SqliteDocumentStore(db);
      final archive = remoteArchive(count: 2);
      final preferred = RemoteFixture(archive);
      final selected = RemoteFixture(archive, id: const SourceId('account-B'));
      final registry = SourceRegistry([preferred, selected]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final added = await register(importer, registry, preferred, 'volume');
      final id = added.entry.document.id;
      final replica = DocumentReplica(
        id: const DocumentReplicaId('alternate'),
        documentId: id,
        sourceId: selected.id,
        locator: SourceLocator('alternate'),
        kind: DocumentReplicaKind.remote,
        updatedAt: DateTime.utc(2000),
      );
      documents.saveReplica(replica);
      expect(catalog.entries.single.replica?.sourceId, preferred.id);
      final preparations = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) =>
            throw StateError('download preparation opened a reader'),
      );
      addTearDown(preparations.dispose);
      await preparations.prepareForDownload(
        id,
        replica,
        CancellationController().token,
      );

      expect(preparations.isReading, isFalse);
      expect(catalog.entries.single.document.id, id);
      expect(documents.documentById(id)?.pages, hasLength(2));
      expect(documents.replicasForDocument(id), hasLength(2));
      expect(preferred.opens, 0);
      expect(selected.opens, 1);
      expect(selected.closes, 1);
    },
  );

  test(
    'cancelled raw opener closes a late document before releasing',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final added = await register(importer, registry, remote, 'one');
      final id = added.entry.document.id;
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final entered = Completer<CancellationToken?>();
      final releaseOpen = Completer<void>();
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
        openRawCancellable: (id, {cancellation}) async {
          // Model an underlying open that already acquired the document, and
          // cannot cancel its return even after the caller cancels.
          final document = await opener.execute(id);
          entered.complete(cancellation);
          await releaseOpen.future;
          return document;
        },
      );
      addTearDown(coordinator.dispose);
      final initial = await coordinator.open(id);
      await initial.close();
      final closes = remote.closes;

      final cancellation = CancellationController();
      final result = expectLater(
        coordinator.open(id, cancellation: cancellation.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      expect(
        await entered.future.timeout(const Duration(seconds: 5)),
        same(cancellation.token),
      );
      cancellation.cancel();
      expect(coordinator.isReading, isTrue);
      expect(remote.closes, closes);
      releaseOpen.complete();
      await result;
      expect(remote.closes, closes + 1);
      expect(coordinator.isReading, isFalse);
      expect(catalog.entries.single.document.preparationError, isNull);
    },
  );
}

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog(super.database);

  int fullScans = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    fullScans++;
    return super.summaryEntries;
  }

  @override
  List<LibraryEntry> get entries =>
      throw StateError('background preparation loaded whole-library page maps');
}
