import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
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

  test('foreground joins the verified body, not a blocked companion', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db);
    final remote = _BlockedCompanionRemote(remoteArchive(count: 2));
    final registry = SourceRegistry([remote]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
    );
    final id = (await register(
      importer,
      registry,
      remote,
      'joining',
    )).entry.document.id;
    final archivedStarted = Completer<void>();
    final releaseArchive = Completer<void>();
    remote.beforeOpen = () async {
      if (!archivedStarted.isCompleted) archivedStarted.complete();
      await releaseArchive.future;
    };
    final documents = SqliteDocumentStore(db);
    final opener = OpenDocumentUseCase(
      documents: documents,
      replicas: documents,
      pageMaps: catalog,
      sources: registry,
    );
    final coordinator = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: importer,
      openRaw: opener.execute,
      openReadyForReading: opener.openForReading,
    );
    addTearDown(coordinator.dispose);
    addTearDown(() {
      if (!releaseArchive.isCompleted) releaseArchive.complete();
      if (!remote.releaseCompanion.isCompleted) {
        remote.releaseCompanion.complete();
      }
    });

    await archivedStarted.future.timeout(const Duration(seconds: 3));
    final opening = coordinator.open(id, deferCompanion: true);
    addTearDown(() async {
      if (!remote.releaseCompanion.isCompleted) {
        remote.releaseCompanion.complete();
      }
      await (await opening).close();
    });
    releaseArchive.complete();
    final document = await opening.timeout(const Duration(seconds: 3));
    expect(document.pageCount, 2);
    await checkImage(await document.readPage(0));
    expect(catalog.browseDocument(id)!.document.needsPreparation, isFalse);
    expect(remote.releaseCompanion.isCompleted, isFalse);
    expect(catalog.chapterCache(id), isNull);
    remote.releaseCompanion.complete();
    await document.close();
    for (var attempt = 0; attempt < 100 && remote.closes < 2; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(remote.closes, 2);
  });

  test(
    'series cover repair retries failed entries once and reuses thumbnails',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'manjian-cover-repair-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final book = await register(importer, registry, remote, 'retry');
      final id = book.entry.document.id;
      catalog.setPreparationError(id, 'previous PDF preparation failure');
      late final RemotePreparationController controller;
      final covers = CoverCache(
        directory: directory.path,
        openDocument: (_) =>
            throw StateError('already-open cover should be reused'),
        prepareDocument: (id) => controller.prepareForCover(id),
      );
      controller = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        covers: covers,
        openRaw: (_) =>
            throw StateError('cover retry must not open the reader'),
      );
      addTearDown(() async {
        controller.dispose();
        await covers.dispose();
      });
      expect(await controller.prepareForCover(id), isNull);
      expect(remote.opens, 0);
      expect(await controller.repairCovers([id, id]), (ready: 1, failed: 0));
      expect(remote.opens, 1);
      expect(remote.closes, 1);
      final document = catalog.browseDocument(id)!.document;
      expect(document.needsPreparation, isFalse);
      expect(document.preparationError, isNull);
      expect(await covers.load(document, cachedOnly: true), isNotNull);
      expect(await controller.repairCovers([id]), (ready: 1, failed: 0));
      expect(remote.opens, 1);
    },
  );

  test(
    'foreground preparation opens once and hands off its first page',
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
      final usage = ReplicaUsage();
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        usage: usage,
        openRaw: (_) => throw StateError('prepared archive was reopened'),
      )..setWindowHidden(true);
      addTearDown(coordinator.dispose);

      final document = await coordinator.open(added.entry.document.id);
      addTearDown(document.close);
      expect(remote.opens, 1);
      expect(remote.closes, 0);
      expect(
        catalog.browseDocument(document.id)!.document.needsPreparation,
        false,
      );
      expect(
        (document as LeasedDocument).replicaKind,
        DocumentReplicaKind.remote,
      );
      final reads = remote.reads;
      await checkImage(await document.readPage(0));
      expect(
        remote.reads,
        reads,
        reason: 'first page is handed over without IO',
      );
      final replica = catalog.browseDocument(document.id)!.replica!;
      expect(
        () => usage.deleting(replica.id),
        throwsA(isA<OfflineException>()),
      );
      await document.close();
      expect(remote.closes, 1);
      expect(coordinator.isReading, false);
      usage.deleting(replica.id)();
    },
  );

  test(
    'concurrent foreground readers never share document ownership',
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
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final entered = Completer<void>(), resume = Completer<void>();
      remote.beforeStat = () async {
        if (!entered.isCompleted) entered.complete();
        await resume.future;
      };
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      )..setWindowHidden(true);
      addTearDown(coordinator.dispose);
      final firstOpen = coordinator.open(added.entry.document.id);
      await entered.future;
      final secondOpen = coordinator.open(added.entry.document.id);
      await Future<void>.delayed(Duration.zero);
      resume.complete();
      final documents = await Future.wait([firstOpen, secondOpen]);
      for (final document in documents) {
        addTearDown(document.close);
      }
      expect(
        remote.opens,
        2,
        reason: 'one preparation and one independent reader',
      );
      expect(remote.closes, 0);
      await documents.first.close();
      expect(remote.closes, 1);
      expect(coordinator.isReading, true);
      await checkImage(await documents.last.readPage(1));
      await documents.last.close();
      expect(remote.closes, 2);
      expect(coordinator.isReading, false);
    },
  );

  test(
    'foreground joins background preparation without taking its handle',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(remoteArchive(count: 2));
      final registry = SourceRegistry([remote]);
      var validations = 0;
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (bytes) async {
          validations++;
          await checkImage(bytes);
        },
      );
      final added = await register(importer, registry, remote, 'one');
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final entered = Completer<void>(), resume = Completer<void>();
      remote.beforeStat = () async {
        if (!entered.isCompleted) entered.complete();
        await resume.future;
      };
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      );
      addTearDown(coordinator.dispose);
      await entered.future;
      final opening = coordinator.open(added.entry.document.id);
      await Future<void>.delayed(Duration.zero);
      resume.complete();
      final document = await opening;
      addTearDown(document.close);
      expect(validations, 1);
      expect(remote.opens, 2);
      expect(
        remote.closes,
        1,
        reason: 'background work retains its own lifecycle',
      );
      await checkImage(await document.readPage(0));
      await document.close();
      expect(remote.closes, 2);
    },
  );

  test('disposed controller rejects opens before starting source IO', () async {
    final catalog = MemoryLibraryCatalog();
    final registry = SourceRegistry([]);
    var opens = 0;
    final coordinator = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      openRaw: (_) {
        opens++;
        throw StateError('disposed opener');
      },
    );
    coordinator.dispose();
    await expectLater(
      coordinator.open(const DocumentId('already-prepared')),
      throwsA(isA<SourceException>()),
    );
    expect(opens, 0);
    expect(coordinator.isReading, false);
  });

  test(
    'dispose closes a late raw document instead of handing it to a reader',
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
      final store = SqliteDocumentStore(db);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final entered = Completer<void>(), resume = Completer<void>();
      final coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (id) async {
          final document = await opener.execute(id);
          entered.complete();
          await resume.future;
          return document;
        },
      )..setWindowHidden(true);
      final first = await coordinator.open(added.entry.document.id);
      await first.close();
      final opening = expectLater(
        coordinator.open(added.entry.document.id),
        throwsA(isA<SourceException>()),
      );
      await entered.future;
      coordinator.dispose();
      resume.complete();
      await opening;
      expect(remote.opens, 2);
      expect(remote.closes, 2);
      expect(coordinator.isReading, false);
    },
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
      final dir = await Directory.systemTemp.createTemp(
        'manjian-batch-covers-',
      );
      addTearDown(() => dir.delete(recursive: true));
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
        covers: CoverCache(
          directory: dir.path,
          openDocument: (_) =>
              throw StateError('cover reopened an inspected book'),
        ),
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
      for (final id in ids.where((id) => id != skipped)) {
        expect(
          await coordinator.covers!.load(
            catalog.browseDocument(id)!.document,
            cachedOnly: true,
          ),
          isNotNull,
        );
      }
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
    'detail cover bypasses a blocked batch and uses one source open',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'manjian-detail-cover-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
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
      final first = await register(importer, registry, slow, 'first');
      final entered = Completer<void>(), release = Completer<void>();
      slow.beforeStat = () async {
        if (!entered.isCompleted) entered.complete();
        await release.future;
      };
      late final RemotePreparationController coordinator;
      var reopened = 0;
      final covers = CoverCache(
        directory: dir.path,
        openDocument: (_) {
          reopened++;
          throw StateError('prepared cover must reuse its inspection');
        },
        prepareDocument: (id) => coordinator.prepareForCover(id),
      );
      coordinator = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) => throw StateError('cover must not open a reader'),
        covers: covers,
      );
      addTearDown(() async {
        // Join the existing inspection so no late work can outlive the DB.
        final stopped = coordinator
            .prepareForDownload(
              first.entry.document.id,
              first.entry.replica!,
              CancellationController().token,
            )
            .then<void>((_) {}, onError: (_) {});
        coordinator.dispose();
        if (!release.isCompleted) release.complete();
        await stopped;
      });
      await entered.future.timeout(const Duration(seconds: 5));
      final others = <Document>[];
      for (var i = 0; i < 12; i++) {
        others.add(
          (await register(importer, registry, fast, 'book-$i')).entry.document,
        );
      }
      final target = others.last;
      final loading = covers.load(target, priority: CoverPriority.foreground);
      expect(
        covers.load(target, priority: CoverPriority.foreground),
        same(loading),
      );
      final file = await loading.timeout(const Duration(seconds: 5));
      expect(file, isNotNull);
      expect(release.isCompleted, isFalse);
      expect(fast.opens, 1);
      expect(fast.closes, 1);
      expect(slow.opens, 0);
      expect(reopened, 0);
      expect(
        others
            .take(11)
            .every(
              (book) =>
                  catalog.browseDocument(book.id)!.document.needsPreparation,
            ),
        isTrue,
      );

      final prepared = catalog.browseDocument(target.id)!.document;
      final restarted = CoverCache(
        directory: dir.path,
        openDocument: (_) => throw StateError('disk hit opened a source'),
        prepareDocument: (_) => throw StateError('disk hit prepared a book'),
      );
      addTearDown(restarted.dispose);
      expect(
        (await restarted.load(
          prepared,
          priority: CoverPriority.foreground,
        ))?.path,
        file!.path,
      );
      // A still-mounted caller can hold the old pending record during rebuild.
      expect(
        (await covers.load(target, priority: CoverPriority.foreground))?.path,
        file.path,
      );
      expect(fast.opens, 1);
    },
  );

  for (final interruption in [
    'dispose',
    'source replacement',
    'file revision',
  ]) {
    test(
      '$interruption during a shared cover inspection closes without publishing',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'manjian-cover-close-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final catalog = SqliteLibraryCatalog(db);
        final remote = RemoteFixture(remoteArchive(count: 2));
        final registry = SourceRegistry([remote]);
        final importer = AddRemotePublication(
          catalog: catalog,
          validateFirstPage: checkImage,
        );
        final added = await register(importer, registry, remote, 'book');
        final entered = Completer<void>(), release = Completer<void>();
        Future<void> pause() async {
          if (!entered.isCompleted) entered.complete();
          await release.future;
        }

        if (interruption == 'dispose') {
          remote.beforeRead = pause;
        } else {
          // Cover bytes have already been read and the document closed. They
          // must still remain unpublished until this final validation succeeds.
          remote.beforeStat = () async {
            if (remote.stats == 2) await pause();
          };
        }
        late final RemotePreparationController coordinator;
        final covers = CoverCache(
          directory: dir.path,
          openDocument: (_) =>
              throw StateError('cancelled cover reopened its source'),
          prepareDocument: (id) => coordinator.prepareForCover(id),
        );
        coordinator = RemotePreparationController(
          catalog: catalog,
          registry: registry,
          importer: importer,
          openRaw: (_) => throw StateError('cover opened a reader'),
          covers: covers,
        );
        var disposed = false;
        Future<File?>? loading;
        Future<void>? inspection;
        addTearDown(() async {
          if (!disposed) coordinator.dispose();
          if (!release.isCompleted) release.complete();
          await loading;
          await inspection;
        });
        await entered.future.timeout(const Duration(seconds: 5));
        // The cover may stop waiting as soon as its owner is disposed. Join the
        // original inspection too, which still owns the late source document.
        inspection = coordinator
            .prepareForDownload(
              added.entry.document.id,
              added.entry.replica!,
              CancellationController().token,
            )
            .then<void>((_) {}, onError: (_) {});
        loading = covers.load(
          added.entry.document,
          priority: CoverPriority.foreground,
        );
        expect(
          covers.load(added.entry.document, priority: CoverPriority.foreground),
          same(loading),
        );
        final replacement = RemoteFixture(remote.bytes, id: remote.id);
        if (interruption == 'dispose') {
          coordinator.dispose();
          disposed = true;
        } else if (interruption == 'source replacement') {
          registry.unregister(remote.id);
          registry.register(replacement);
        } else {
          remote.revision = 'v2';
        }
        release.complete();
        expect(await loading.timeout(const Duration(seconds: 5)), isNull);
        await inspection.timeout(const Duration(seconds: 5));
        expect(remote.opens, 1);
        expect(remote.closes, 1);
        expect(replacement.opens, 0);
        expect(
          catalog
              .browseDocument(added.entry.document.id)!
              .document
              .needsPreparation,
          isTrue,
        );
        expect(dir.listSync(), isEmpty);
      },
    );
  }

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

  test('cover extraction waits until all reader leases are released', () async {
    final dir = await Directory.systemTemp.createTemp('manjian-cover-reader-');
    addTearDown(() => dir.delete(recursive: true));
    final file = await File(
      '${dir.path}/book.cbz',
    ).writeAsBytes(remoteArchive());
    final catalog = MemoryLibraryCatalog();
    final registry = SourceRegistry([]);
    var coverOpens = 0;
    final covers = CoverCache(
      directory: '${dir.path}/covers',
      openDocument: (id) {
        coverOpens++;
        return CbzDocument.open(file.path, id: id);
      },
    );
    addTearDown(covers.dispose);
    final coordinator = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      ),
      openRaw: (id) => CbzDocument.open(file.path, id: id),
      covers: covers,
    );
    addTearDown(coordinator.dispose);
    final first = await coordinator.open(const DocumentId('reader-one'));
    final second = await coordinator.open(const DocumentId('reader-two'));
    final cover = Document(
      id: const DocumentId('waiting-cover'),
      format: DocumentFormat.cbz,
      pageCount: 1,
    );
    final request = covers.request(cover);
    await covers.load(cover, cachedOnly: true);
    expect(coverOpens, 0);
    await first.close();
    await covers.load(cover, cachedOnly: true);
    expect(coverOpens, 0);
    await second.close();
    expect(await request.future, isNotNull);
    expect(coverOpens, 1);
    request.dispose();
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

class _BlockedCompanionRemote extends RemoteFixture
    implements SiblingStorageSource {
  _BlockedCompanionRemote(super.bytes);

  final releaseCompanion = Completer<void>();

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    await (cancellation?.wait(releaseCompanion.future) ??
        releaseCompanion.future);
    return null;
  }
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
