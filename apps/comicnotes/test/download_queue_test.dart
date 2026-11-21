import 'dart:async';

import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart' show OfflineFixture;
import 'remote_fixture.dart';

void main() {
  late OfflineFixture f;
  late DownloadQueue queue;
  late ValueNotifier<bool> reading, restoring;
  late AddRemotePublication importer;

  Future<void> inspect(
    DocumentId id,
    DocumentReplica source,
    CancellationToken token,
  ) async {
    final entry = f.catalog.entries.firstWhere((e) => e.document.id == id);
    await importer.execute(
      binding: SourceBinding(f.registry, f.registry.require(source.sourceId)),
      entry: SourceEntry(
        locator: source.locator,
        name: '${entry.publication.title}.cbz',
        kind: SourceEntryKind.file,
      ),
      title: entry.publication.title,
      cancellation: token,
    );
  }

  DownloadQueue openQueue({
    Future<void> Function(DocumentId, DocumentReplica, CancellationToken)?
    inspection,
    bool Function(SourceId)? sourceNeedsReauthorization,
  }) => DownloadQueue(
    store: SqliteDownloadQueueStore(f.db),
    offline: f.coordinator,
    readingActivity: reading,
    isReading: () => reading.value,
    inspect: inspection ?? inspect,
    accountActivity: restoring,
    accountsRestoring: () => restoring.value,
    sourceNeedsReauthorization: sourceNeedsReauthorization,
  )..recover();

  setUp(() async {
    f = OfflineFixture();
    await f.init();
    importer = AddRemotePublication(
      catalog: f.catalog,
      validateFirstPage: checkImage,
    );
    reading = ValueNotifier(false);
    restoring = ValueNotifier(false);
    queue = openQueue();
  });

  tearDown(() async {
    queue.dispose();
    reading.dispose();
    restoring.dispose();
    await f.close();
  });

  Future<DocumentId> add(
    String locator, {
    SourceId? account,
    bool deferred = false,
  }) async {
    final entry = SourceEntry(
      locator: SourceLocator(locator),
      name: '$locator.cbz',
      kind: SourceEntryKind.file,
    );
    final binding = SourceBinding(
      f.registry,
      f.registry.require(account ?? f.remote.id),
    );
    final token = CancellationController().token;
    final result = deferred
        ? await importer.register(
            binding: binding,
            entry: entry,
            title: locator,
            seriesId: f.entry.series.id,
            cancellation: token,
          )
        : await importer.execute(
            binding: binding,
            entry: entry,
            title: locator,
            seriesId: f.entry.series.id,
            cancellation: token,
          );
    return result.entry.document.id;
  }

  Future<void> until(bool Function() predicate) async {
    if (predicate()) return;
    final complete = Completer<void>();
    void changed() {
      if (!complete.isCompleted && predicate()) complete.complete();
    }

    queue.addListener(changed);
    try {
      await complete.future.timeout(const Duration(seconds: 5));
    } finally {
      queue.removeListener(changed);
    }
  }

  test(
    'batch retry preserves source, order, cancellation and integrity holds',
    () async {
      final ids = [
        f.entry.document.id,
        await add('offline'),
        await add('cancelled'),
        await add('changed-content'),
      ];
      for (final id in ids) {
        queue.enqueue(id);
      }
      final original = queue.items;
      SqliteDownloadQueueStore(f.db).save([
        original[0].change(
          DownloadQueueState.needsAttention,
          reason: 'timeout',
        ),
        original[1].change(
          DownloadQueueState.needsAttention,
          reason: 'offline',
        ),
        original[2].change(DownloadQueueState.cancelled),
        original[3].change(
          DownloadQueueState.needsAttention,
          reason: 'integrity',
        ),
      ]);
      queue.recover();
      final opens = f.remote.opens;
      expect(queue.recoverableCount, 2);
      expect(queue.retryRecoverable(), 2);
      expect(queue.running, isFalse);
      expect(f.remote.opens, opens);
      expect(
        queue.items.map((item) => item.position),
        original.map((item) => item.position),
      );
      expect(
        queue.items.map((item) => item.sourceReplicaId),
        original.map((item) => item.sourceReplicaId),
      );
      expect(queue.itemFor(ids[0])?.state, DownloadQueueState.waiting);
      expect(queue.itemFor(ids[1])?.state, DownloadQueueState.waiting);
      expect(queue.itemFor(ids[2])?.state, DownloadQueueState.cancelled);
      expect(queue.itemFor(ids[3])?.reason, 'integrity');
      queue.recover();
      expect(queue.itemFor(ids[0])?.state, DownloadQueueState.waiting);
      expect(queue.retryRecoverable(), 0);
    },
  );

  test(
    'batch retry rechecks connected original account and authorization',
    () async {
      final id = f.entry.document.id;
      queue.enqueue(id);
      final original = queue.itemFor(id)!;
      SqliteDownloadQueueStore(f.db).save([
        original.change(
          DownloadQueueState.needsAttention,
          reason: 'authRequired',
        ),
      ]);
      var needsRepair = true;
      queue.dispose();
      queue = openQueue(sourceNeedsReauthorization: (_) => needsRepair);
      expect(queue.recoverableCount, 0);
      expect(queue.retryRecoverable(), 0);
      needsRepair = false;
      restoring.value = true;
      expect(queue.retryRecoverable(), 0);
      restoring.value = false;
      expect(queue.recoverableCount, 1);
      // A source can disappear after the button's last build.
      f.registry.unregister(original.sourceId!);
      expect(queue.retryRecoverable(), 0);
      expect(queue.itemFor(id)?.reason, 'authRequired');
      f.registry.register(f.remote);
      expect(queue.retryRecoverable(), 1);
      expect(queue.itemFor(id)?.sourceReplicaId, original.sourceReplicaId);
    },
  );

  test('batch retry rolls back all tasks if its durable save fails', () async {
    final ids = [f.entry.document.id, await add('second-network-failure')];
    for (final id in ids) {
      queue.enqueue(id);
    }
    SqliteDownloadQueueStore(f.db).save([
      for (final item in queue.items)
        item.change(DownloadQueueState.needsAttention, reason: 'offline'),
    ]);
    queue.recover();
    final opens = f.remote.opens;
    f.db.execute('''
      CREATE TRIGGER block_batch_retry BEFORE UPDATE ON download_queue_items
      WHEN OLD.position = 1
      BEGIN SELECT RAISE(ABORT, 'synthetic second-item save failure'); END
    ''');
    expect(queue.retryRecoverable(), 0);
    expect(queue.problem, 'queueStorage');
    expect(queue.running, isFalse);
    expect(f.remote.opens, opens);
    expect(
      queue.items.map((item) => item.state),
      everyElement(DownloadQueueState.needsAttention),
    );
    expect(
      SqliteDownloadQueueStore(f.db).load().map((item) => item.state),
      everyElement(DownloadQueueState.needsAttention),
    );
  });

  test(
    'live download speed decays during a stall and clears after transfer',
    () async {
      final id = f.entry.document.id;
      final readsBeforeDownload = f.remote.reads;
      final resume = Completer<void>();
      f.remote.beforeRead = () async {
        if (f.remote.reads > readsBeforeDownload) await resume.future;
      };
      queue.enqueue(id);
      queue.start();
      try {
        await until(() => (f.coordinator.transferBytesPerSecond ?? 0) > 0);
        final initialRate = f.coordinator.transferBytesPerSecond!;
        await until(() => f.coordinator.transferBytesPerSecond! < initialRate);
        expect(f.coordinator.transferBytesPerSecond, initialRate / 2);
      } finally {
        resume.complete();
        await until(() => queue.active == null);
      }
      expect(queue.itemFor(id)?.state, DownloadQueueState.completed);
      expect(f.coordinator.transferBytesPerSecond, isNull);
    },
  );

  test(
    'ordered intent, stable source choice, and stop survive reopening',
    () async {
      final first = f.entry.document.id;
      final second = await add('second');
      final alternate = RemoteFixture(
        f.remote.bytes,
        id: const SourceId('account-B'),
      );
      f.registry.register(alternate);
      const alternativeId = DocumentReplicaId('second-replica');
      f.documents.saveReplica(
        DocumentReplica(
          id: alternativeId,
          documentId: first,
          sourceId: alternate.id,
          locator: SourceLocator('alternate'),
          kind: DocumentReplicaKind.remote,
        ),
      );
      final before = f.remote.opens;
      expect(queue.enqueue(first), DownloadEnqueueResult.needsSource);
      expect(queue.itemFor(first)?.reason, 'chooseSource');
      queue.retry(first, sourceReplica: alternativeId);
      expect(queue.enqueue(first), DownloadEnqueueResult.alreadyQueued);
      expect(queue.enqueue(second), DownloadEnqueueResult.added);
      queue.move(second, -1);
      expect(f.remote.opens, before);
      expect(alternate.opens, 0);

      queue.dispose();
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      queue = openQueue();
      expect(queue.items.map((item) => item.documentId), [second, first]);
      expect(queue.itemFor(first)?.sourceReplicaId, alternativeId);
      expect(queue.itemFor(first)?.sourceId, alternate.id);
      expect(queue.running, isFalse);

      f.registry.unregister(alternate.id);
      queue.start();
      await until(
        () =>
            queue.itemFor(second)?.state == DownloadQueueState.completed &&
            queue.itemFor(first)?.reason == 'sourceUnavailable',
      );
      expect(queue.itemFor(first)?.sourceId, alternate.id);
      expect(f.remote.opens, before + 1);
      expect(alternate.opens, 0);
    },
  );

  test(
    'failure returned without a throw does not block a different source',
    () async {
      final first = f.entry.document.id;
      final sameSource = await add('same-source');
      final alternate = RemoteFixture(
        f.remote.bytes,
        id: const SourceId('account-B'),
      );
      f.registry.register(alternate);
      final otherSource = await add('other-source', account: alternate.id);
      final before = f.remote.opens;
      f.remote.readError = const SourceException(
        kind: SourceErrorKind.timeout,
        message: 'synthetic timeout',
        retryable: false,
      );
      queue.enqueue(first);
      queue.enqueue(sameSource);
      queue.enqueue(otherSource);
      queue.start();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(otherSource)?.state == DownloadQueueState.completed,
      );
      expect(f.store.latest(first)?.phase, OfflinePhase.failed);
      expect(queue.itemFor(first)?.state, DownloadQueueState.needsAttention);
      expect(queue.itemFor(first)?.reason, 'timeout');
      expect(queue.itemFor(first)?.operationId, f.store.latest(first)?.id);
      expect(queue.itemFor(sameSource)?.state, DownloadQueueState.waiting);
      expect(f.remote.opens, before + 1);

      f.remote.readError = null;
      queue.retry(first);
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(sameSource)?.state == DownloadQueueState.completed,
      );
      expect(queue.itemFor(first)?.state, DownloadQueueState.completed);
      expect(f.remote.opens, before + 3);
    },
  );

  test(
    'stop keeps the current transfer and reader exit does not resume it',
    () async {
      final first = f.entry.document.id;
      final second = await add('second');
      final before = f.remote.opens;
      final read = Completer<void>(), release = Completer<void>();
      f.remote.beforeRead = () {
        if (!read.isCompleted) read.complete();
        return release.future;
      };
      reading.value = true;
      queue.enqueue(first);
      queue.enqueue(second);
      queue.start();
      expect(queue.blockedByReading, isTrue);
      expect(f.remote.opens, before);
      reading.value = false;
      await read.future;
      expect(queue.active?.documentId, first);
      queue.stop();
      reading.value = true;
      release.complete();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(first)?.state == DownloadQueueState.completed,
      );
      reading.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(f.remote.opens, before + 1);
      expect(queue.itemFor(second)?.state, DownloadQueueState.waiting);
      queue.start();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(second)?.state == DownloadQueueState.completed,
      );
      expect(f.remote.peakFlight, 1);
    },
  );

  test(
    'selected inspection waits to transfer if reading starts in flight',
    () async {
      final document = await add('deferred', deferred: true);
      final selected = f.coordinator.remoteCandidates(document).single;
      final entered = Completer<void>(), release = Completer<void>();
      final before = f.remote.opens;
      var inspections = 0;
      queue.dispose();
      queue = openQueue(
        inspection: (id, replica, token) async {
          inspections++;
          expect(replica.id, selected.id);
          entered.complete();
          await release.future;
          await inspect(id, replica, token);
        },
      );
      queue.enqueue(document);
      expect(f.remote.opens, before);
      queue.start();
      await entered.future;
      reading.value = true;
      release.complete();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(document)?.state == DownloadQueueState.waiting,
      );
      expect(f.store.latest(document), isNull);
      expect(f.documents.documentById(document)?.needsPreparation, isFalse);
      reading.value = false;
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(document)?.state == DownloadQueueState.completed,
      );
      expect(inspections, 1);
    },
  );

  test(
    'user cancellation persists while source revocation waits for attention',
    () async {
      final first = f.entry.document.id;
      final second = await add('second');
      var read = Completer<void>(), release = Completer<void>();
      f.remote.beforeRead = () {
        if (!read.isCompleted) read.complete();
        return release.future;
      };
      queue.enqueue(first);
      queue.enqueue(second);
      queue.start();
      await read.future;
      queue.stop();
      queue.cancelCurrent();
      expect(
        SqliteDownloadQueueStore(f.db).load().first.reason,
        'cancelRequested',
      );
      release.complete();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(first)?.state == DownloadQueueState.cancelled,
      );

      read = Completer<void>();
      release = Completer<void>();
      queue.start();
      await read.future;
      f.session.revoke();
      release.complete();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(second)?.state == DownloadQueueState.needsAttention,
      );
      expect(queue.itemFor(second)?.reason, 'sourceUnavailable');
      expect(f.store.latest(second)?.phase, OfflinePhase.cancelled);
      expect(queue.itemFor(first)?.state, DownloadQueueState.cancelled);
    },
  );

  test(
    'authorization repair stops the active transfer and keeps waiting intent',
    () async {
      final first = f.entry.document.id;
      final second = await add('second');
      final firstReplica = f.coordinator.remoteCandidates(first).single;
      final secondReplica = f.coordinator.remoteCandidates(second).single;
      var needsRepair = false;
      queue.dispose();
      queue = openQueue(
        sourceNeedsReauthorization: (id) =>
            id == firstReplica.sourceId && needsRepair,
      );

      final read = Completer<void>(), release = Completer<void>();
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      f.remote.beforeRead = () {
        if (!read.isCompleted) read.complete();
        return release.future;
      };
      final opens = f.remote.opens;
      queue.enqueue(first);
      queue.enqueue(second);
      queue.start();
      await read.future.timeout(const Duration(seconds: 5));
      final operation = f.store.latest(first)!;
      expect(operation.phase, OfflinePhase.transferring);

      needsRepair = true;
      restoring.value = true;
      f.registry.unregister(firstReplica.sourceId);
      release.complete();
      await until(() => queue.itemFor(second)?.reason == 'sourceRestoring');
      expect(queue.itemFor(first)?.state, DownloadQueueState.needsAttention);
      expect(queue.itemFor(first)?.reason, 'authRequired');
      expect(queue.itemFor(first)?.sourceId, firstReplica.sourceId);
      expect(queue.itemFor(first)?.sourceReplicaId, firstReplica.id);
      expect(queue.itemFor(first)?.operationId, operation.id);
      expect(f.store.all().map((item) => item.id), [operation.id]);
      expect(f.store.latest(first)?.phase, OfflinePhase.cancelled);
      expect(f.documents.replicasForDocument(first).single.id, firstReplica.id);
      expect(f.remote.opens, opens + 1);

      restoring.value = false;
      await until(() => queue.itemFor(second)?.reason == 'authRequired');
      expect(queue.itemFor(second)?.state, DownloadQueueState.waiting);
      expect(queue.itemFor(second)?.sourceReplicaId, secondReplica.id);
      expect(f.store.latest(second), isNull);

      final replacement = RemoteFixture(
        f.remote.bytes,
        id: secondReplica.sourceId,
      );
      needsRepair = false;
      f.registry.register(replacement);
      await until(
        () => queue.itemFor(second)?.state == DownloadQueueState.completed,
      );
      expect(queue.itemFor(second)?.sourceId, secondReplica.sourceId);
      expect(queue.itemFor(second)?.sourceReplicaId, secondReplica.id);
      expect(queue.itemFor(first)?.state, DownloadQueueState.needsAttention);
      expect(replacement.opens, 1);
    },
  );

  test(
    'recover reconciles published replicas and keeps waiting intent',
    () async {
      final first = f.entry.document.id;
      final second = await add('second');
      final third = await add('third');
      final identity = f.identity();
      queue.enqueue(first);
      queue.enqueue(second);
      queue.enqueue(third);
      queue.remove(third);
      final store = SqliteDownloadQueueStore(f.db);
      final staged = queue.itemFor(first)!.change(DownloadQueueState.active);
      final published = await f.download();
      store.save([staged]);
      final before = f.remote.opens;
      queue.dispose();
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      queue = openQueue();

      expect(queue.running, isFalse);
      expect(queue.itemFor(first)?.state, DownloadQueueState.completed);
      expect(queue.itemFor(first)?.operationId, published.id);
      expect(queue.itemFor(second)?.state, DownloadQueueState.waiting);
      expect(queue.itemFor(third), isNull);
      f.registry.unregister(f.remote.id);
      final offline = await f.open();
      await checkImage(await offline.readPage(1));
      await offline.close();
      expect(f.identity(), identity);
      expect(f.remote.opens, before);

      await f.coordinator.remove(first);
      expect(queue.itemFor(first)?.state, DownloadQueueState.completed);
      expect(queue.enqueue(first), DownloadEnqueueResult.added);
      expect(queue.itemFor(first)?.state, DownloadQueueState.waiting);
      expect(queue.running, isFalse);
    },
  );

  test(
    'reopening after a transfer interruption keeps the intent without I/O',
    () async {
      final document = f.entry.document;
      final source = f.entry.replica!;
      final interrupted = OfflineOperation(
        id: generateUuidV4(),
        documentId: document.id,
        sourceReplicaId: source.id,
        sourceId: source.sourceId,
        fingerprint: document.fingerprint!,
        pageMap: pageMapSignature(document.pages),
        size: f.remote.bytes.length,
        written: 16,
        phase: OfflinePhase.transferring,
        ownsStage: true,
      );
      final writer = await f.files.create(interrupted.staging);
      await writer.write(f.remote.bytes.sublist(0, 16));
      await writer.close();
      f.store.save(interrupted);
      queue.enqueue(document.id);
      SqliteDownloadQueueStore(f.db).save([
        queue
            .itemFor(document.id)!
            .change(DownloadQueueState.active, operationId: interrupted.id),
      ]);
      final opens = f.remote.opens;
      queue.dispose();
      f.db.dispose();
      f.openDb();
      await f.coordinator.recover();
      queue = openQueue();
      expect(await f.files.length(interrupted.staging), isNull);
      expect(f.store.latest(document.id)?.phase, OfflinePhase.interrupted);
      expect(queue.itemFor(document.id)?.state, DownloadQueueState.waiting);
      expect(queue.itemFor(document.id)?.reason, 'interrupted');
      expect(queue.itemFor(document.id)?.operationId, interrupted.id);
      expect(queue.running, isFalse);
      expect(f.remote.opens, opens);
      queue.start();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(document.id)?.state == DownloadQueueState.completed,
      );
      expect(queue.itemFor(document.id)?.operationId, isNot(interrupted.id));
      expect(f.remote.opens, opens + 1);
    },
  );

  test(
    'a late cancel never deletes a committed copy; clearing only drops intent',
    () async {
      final document = f.entry.document.id;
      queue.enqueue(document);
      f.store.committed = queue.cancelCurrent;
      queue.start();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(document)?.state == DownloadQueueState.completed,
      );
      queue.clearFinished();
      expect(queue.items, isEmpty);
      expect(f.store.latest(document)?.phase, OfflinePhase.completed);
      final opened = await f.open();
      await checkImage(await opened.readPage(0));
      await opened.close();
    },
  );

  test(
    'storage write failure stops dispatch before any new network request',
    () async {
      final document = f.entry.document.id;
      queue.enqueue(document);
      final before = f.remote.opens;
      f.db.execute('''
      CREATE TRIGGER block_queue_update BEFORE UPDATE ON download_queue_items
      BEGIN SELECT RAISE(ABORT, 'synthetic queue write failure'); END
    ''');
      queue.start();
      await until(() => queue.problem == 'queueStorage');
      expect(f.remote.opens, before);
      expect(queue.running, isFalse);
      expect(queue.itemFor(document)?.state, DownloadQueueState.waiting);
      f.db.execute('DROP TRIGGER block_queue_update');
      queue.start();
      await until(
        () =>
            queue.active == null &&
            queue.itemFor(document)?.state == DownloadQueueState.completed,
      );
      expect(queue.problem, isNull);
    },
  );
}
