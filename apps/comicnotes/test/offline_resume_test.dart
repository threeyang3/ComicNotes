import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes/features/offline/download_queue_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/animation.dart' show AlwaysStoppedAnimation;
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart' show OfflineFixture, FaultFiles, queuedState;
import 'remote_fixture.dart';

const _block = 65536;
const _network = SourceException(
  kind: SourceErrorKind.offline,
  message: 'Synthetic disconnected network',
  retryable: true,
);

final class _ResumeSource extends RemoteFixture {
  _ResumeSource(super.bytes, {required super.id});
  String? strongRevision = 'content-one';
  String representation = 'original';
  int? failAt;
  bool failed = false;
  final offsets = <int>[];
  Future<void> Function(int, CancellationToken?)? beforeBlock;

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    opens++;
    return _ResumeInput(this, locator, strongRevision, bytes);
  }
}

final class _ResumeInput
    implements CancellableRandomAccessDataSource, InitialSourceRevision {
  _ResumeInput(this.owner, this.locator, this.revision, this.bytes);
  final _ResumeSource owner;
  final SourceLocator locator;
  final String? revision;
  final Uint8List bytes;
  bool closed = false;
  @override
  String get identifier => '${owner.representation}:${locator.value}';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<String?> initialContentRevision() async => revision;
  @override
  Future<int> length() async => bytes.length;
  @override
  Future<Uint8List> read(int offset, int length) =>
      readCancellable(offset, length);
  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    if (closed) throw StateError('read after close');
    cancellation?.throwIfCancelled();
    owner.offsets.add(offset);
    await owner.beforeBlock?.call(offset, cancellation);
    cancellation?.throwIfCancelled();
    if (owner.failAt case final limit? when offset >= limit) {
      owner.failed = true;
      throw _network;
    }
    if (owner.strongRevision != revision) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Pinned representation changed',
        retryable: false,
      );
    }
    final end = min(offset + maxLength, bytes.length);
    owner.transferred += end - offset;
    return Uint8List.sublistView(bytes, offset, end);
  }

  @override
  Future<void> close() async {
    if (closed) throw StateError('double close');
    closed = true;
    owner.closes++;
  }
}

final class _WholeSource extends _ResumeSource
    implements DownloadStorageSource {
  _WholeSource(super.bytes, {required super.id});
  int downloadOpens = 0;

  @override
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async* {
    downloadOpens++;
    for (var offset = 0; offset < bytes.length; offset += _block) {
      cancellation?.throwIfCancelled();
      offsets.add(offset);
      if (failAt case final limit? when offset >= limit) throw _network;
      yield Uint8List.sublistView(
        bytes,
        offset,
        min(offset + _block, bytes.length),
      );
    }
  }
}

final class _GateFiles extends FaultFiles {
  _GateFiles(super.root);
  Future<void> Function(String)? beforeLength;
  Future<void> Function(String)? beforeCheckpointRead, beforeCheckpointDelete;
  String? undeletableId;
  @override
  Future<int?> length(String relative) async {
    await beforeLength?.call(relative);
    return super.length(relative);
  }

  @override
  Future<String?> readCheckpoint(String staging) async {
    await beforeCheckpointRead?.call(staging);
    return super.readCheckpoint(staging);
  }

  @override
  Future<void> deleteCheckpoint(String staging) async {
    await beforeCheckpointDelete?.call(staging);
    return super.deleteCheckpoint(staging);
  }

  @override
  Future<void> delete(String relative) async {
    if (undeletableId != null && relative.contains(undeletableId!)) {
      throw const FileSystemException('Synthetic inaccessible retained stage');
    }
    return super.delete(relative);
  }
}

void main() {
  late OfflineFixture f;
  late _ResumeSource source;
  late DateTime now;

  void configure({int bytes = 512 * 1024 * 1024, int count = 8}) {
    f.coordinator = OfflineCoordinator(
      store: f.store,
      documents: f.documents,
      replicas: f.documents,
      registry: f.registry,
      files: f.files,
      usage: f.usage,
      validateImage: checkImage,
      catalog: f.catalog,
      blockSize: _block,
      activeLocationId: () => f.activeLocationId,
      accounts: SqliteSourceAccountStore(f.db),
      maximumRetainedBytes: bytes,
      maximumRetainedDownloads: count,
      now: () => now,
    );
  }

  void register(_ResumeSource replacement) {
    f.registry.unregister(replacement.id);
    f.registry.register(replacement);
    source = replacement;
  }

  setUp(() async {
    now = DateTime.utc(2026, 11, 20);
    f = OfflineFixture();
    await f.init();
    register(_ResumeSource(f.remote.bytes, id: f.remote.id));
    SqliteSourceAccountStore(f.db).save(
      SourceAccount(
        id: source.id,
        provider: 'webdav',
        accountId: 'private-user@example.test',
        authProfileId: 'https://example.test/private-root/',
        displayName: 'Synthetic source',
        credentialRef: 'private-keychain-reference',
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
    configure();
  });
  tearDown(() => f.close());

  Future<OfflineOperation> interrupt([DocumentId? id]) async {
    source.failAt = 2 * _block;
    source.failed = false;
    final result = await f.coordinator.download(id ?? f.entry.document.id);
    expect(result.phase, OfflinePhase.failed);
    expect(result.error, 'offline');
    source.failAt = null;
    source.offsets.clear();
    return result;
  }

  Future<LibraryEntry> addBook(String locator) async =>
      (await AddRemotePublication(
            catalog: f.catalog,
            validateFirstPage: checkImage,
          ).execute(
            binding: SourceBinding(f.registry, source),
            entry: SourceEntry(
              locator: SourceLocator(locator),
              name: '$locator.cbz',
              kind: SourceEntryKind.file,
            ),
            title: locator,
            newSeriesTitle: locator,
            cancellation: CancellationController().token,
          ))
          .entry;

  test(
    'restart verifies a flushed prefix then transfers only remaining bytes',
    () async {
      final identities = f.identity();
      final first = await interrupt();
      expect(first.ownsStage, isTrue);
      expect(first.written, _block);
      expect(await f.files.length(first.staging), 2 * _block);
      final checkpoint = (await f.files.readCheckpoint(first.staging))!;
      for (final privateValue in [
        'private-user@example.test',
        'https://example.test/private-root/',
        'private-keychain-reference',
        candidate.locator.value,
      ]) {
        expect(checkpoint, isNot(contains(privateValue)));
      }

      // A process can stop after the last progress save and before unwinding.
      f.store.save(first.change(phase: OfflinePhase.transferring));
      f.db.dispose();
      f.openDb();
      register(_ResumeSource(f.remote.bytes, id: f.remote.id));
      configure();
      await f.coordinator.recover();
      await f.coordinator.recover();
      expect(source.stats, 0);
      expect(source.opens, 0);
      expect(f.coordinator.retainedBytes(first.documentId), _block);

      final result = await f.download();
      expect(result.phase, OfflinePhase.completed);
      expect(result.id, first.id);
      expect(source.offsets.first, _block);
      expect(source.transferred, source.bytes.length - _block);
      expect(
        await File(await f.files.path(result.target)).readAsBytes(),
        source.bytes,
      );
      expect(await f.files.readCheckpoint(first.staging), isNull);
      expect(f.identity(), identities);
      expect(source.closes, source.opens);
    },
  );

  test(
    'missing strong version retains no bytes even when stat has a revision',
    () async {
      source.strongRevision = null;
      final result = await interrupt();
      expect(result.ownsStage, isFalse);
      expect(await f.files.length(result.staging), isNull);
      expect(await f.files.readCheckpoint(result.staging), isNull);
      expect((await f.download()).phase, OfflinePhase.completed);
      expect(source.offsets.first, 0);
    },
  );

  test(
    'whole-file transport retries from zero despite a parallel Range capability',
    () async {
      final whole = _WholeSource(source.bytes, id: source.id);
      register(whole);
      final first = await interrupt();
      expect(first.ownsStage, isFalse);
      expect(await f.files.readCheckpoint(first.staging), isNull);
      final result = await f.download();
      expect(result.phase, OfflinePhase.completed);
      expect(source.offsets.first, 0);
      expect(whole.downloadOpens, 2);
      expect(whole.opens, 0);
    },
  );

  test(
    'resuming still runs full SHA readback before any replica is published',
    () async {
      final identities = f.identity();
      final first = await interrupt();
      f.files.fault = 'digest';
      final result = await f.download();
      expect(source.offsets.first, _block);
      expect(result.phase, OfflinePhase.failed);
      expect(result.error, 'digestMismatch');
      expect(result.ownsFinal, isFalse);
      expect(result.ownsStage, isFalse);
      expect(await f.files.readCheckpoint(first.staging), isNull);
      expect(f.identity(), identities);
      expect(
        f.documents
            .replicasForDocument(first.documentId)
            .every((replica) => replica.kind == DocumentReplicaKind.remote),
        isTrue,
      );
    },
  );

  for (final change in [
    'revision',
    'authorization',
    'locator',
    'representation',
    'size',
  ]) {
    test(
      '$change mismatch discards the old prefix before a new transfer',
      () async {
        final first = await interrupt();
        switch (change) {
          case 'revision':
            source.strongRevision = 'content-two';
          case 'authorization':
            final records = SqliteSourceAccountStore(f.db);
            records.save(records.all().single.change(generation: 1));
          case 'locator':
            final old = f.coordinator.remoteCandidates(first.documentId).single;
            f.documents.saveReplica(
              DocumentReplica(
                id: old.id,
                documentId: old.documentId,
                sourceId: old.sourceId,
                locator: SourceLocator('another-file'),
                kind: old.kind,
                fingerprint: old.fingerprint,
              ),
            );
          case 'representation':
            source.representation = 'another-original';
          case 'size':
            source.bytes = Uint8List.fromList([...source.bytes, 0]);
        }
        final result = await f.download();
        expect(source.offsets.first, 0);
        expect(result.id, isNot(first.id));
        expect(await f.files.length(first.staging), isNull);
        expect(await f.files.readCheckpoint(first.staging), isNull);
      },
    );
  }

  for (final damage in ['bytes', 'short', 'future', 'chain', 'missing']) {
    test(
      'damaged $damage checkpoint cannot enter the resumed output',
      () async {
        final first = await interrupt();
        final path = await f.files.path(first.staging);
        if (damage == 'bytes') {
          final bytes = await File(path).readAsBytes();
          bytes[10] ^= 1;
          await File(path).writeAsBytes(bytes, flush: true);
        } else if (damage == 'short') {
          final handle = await File(path).open(mode: FileMode.append);
          await handle.truncate(_block - 1);
          await handle.close();
        } else if (damage == 'missing') {
          await f.files.deleteCheckpoint(first.staging);
        } else {
          final data =
              jsonDecode((await f.files.readCheckpoint(first.staging))!) as Map;
          if (damage == 'future') data['version'] = 99;
          if (damage == 'chain') data['chain'] = '0' * 64;
          await f.files.writeCheckpoint(first.staging, jsonEncode(data));
        }
        final result = await f.download();
        expect(result.phase, OfflinePhase.completed);
        expect(source.offsets.first, 0);
        expect(result.id, isNot(first.id));
        expect(
          await File(await f.files.path(result.target)).readAsBytes(),
          source.bytes,
        );
      },
    );
  }

  test(
    'explicit cancel cleans the prefix and stays cancelled after recovery',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      source.beforeBlock = (offset, cancellation) async {
        if (offset < _block) return;
        if (!entered.isCompleted) entered.complete();
        await cancellation!.wait(release.future);
      };
      final work = f.download();
      await entered.future;
      f.coordinator.cancel(f.entry.document.id);
      final intent = f.store.latest(f.entry.document.id)!;
      expect(intent.phase, OfflinePhase.cancelled);
      expect(intent.error, 'cancelRequested');
      final result = await work;
      release.complete();
      expect(result.phase, OfflinePhase.cancelled);
      expect(result.ownsStage, isFalse);
      expect(await f.files.length(result.staging), isNull);
      await f.coordinator.recover();
      expect(f.coordinator.retainedBytes(result.documentId), 0);
    },
  );

  test(
    'cancel while retention awaits disk cannot overwrite cancellation intent',
    () async {
      final entered = Completer<void>(), release = Completer<void>();
      final files = _GateFiles(f.files.root);
      files.beforeLength = (relative) async {
        if (!source.failed ||
            !relative.endsWith('.part') ||
            entered.isCompleted) {
          return;
        }
        entered.complete();
        await release.future;
      };
      f.files = files;
      configure();
      source.failAt = 2 * _block;
      final work = f.download();
      await entered.future;
      f.coordinator.cancel(f.entry.document.id);
      release.complete();
      final result = await work;
      expect(result.phase, OfflinePhase.cancelled);
      expect(result.ownsStage, isFalse);
      expect(await files.length(result.staging), isNull);
      await f.coordinator.recover();
      expect(f.coordinator.retainedBytes(result.documentId), 0);
    },
  );

  test(
    'early cancel stays durable while prefix cleanup is still waiting',
    () async {
      final first = await interrupt();
      final readEntered = Completer<void>(), releaseRead = Completer<void>();
      final cleanupEntered = Completer<void>(),
          releaseCleanup = Completer<void>();
      final files = _GateFiles(f.files.root);
      f.files = files;
      configure();
      await f.coordinator.recover();
      expect(f.coordinator.retainedBytes(first.documentId), _block);
      files.beforeCheckpointRead = (_) async {
        readEntered.complete();
        await releaseRead.future;
      };
      files.beforeCheckpointDelete = (_) async {
        cleanupEntered.complete();
        await releaseCleanup.future;
      };
      final work = f.download();
      await readEntered.future;
      f.coordinator.cancel(first.documentId);
      releaseRead.complete();
      await cleanupEntered.future;
      expect(f.store.latest(first.documentId)!.phase, OfflinePhase.cancelled);
      expect(f.store.latest(first.documentId)!.error, 'cancelRequested');
      releaseCleanup.complete();
      final result = await work;
      expect(result.phase, OfflinePhase.cancelled);
      expect(result.ownsStage, isFalse);
      expect(source.offsets, isEmpty);
      expect(f.coordinator.retainedBytes(first.documentId), 0);
    },
  );

  test(
    'queue shutdown keeps a checked prefix; restart and reading never auto-start it',
    () async {
      final reading = ValueNotifier(false);
      addTearDown(reading.dispose);
      DownloadQueue queue() => DownloadQueue(
        store: SqliteDownloadQueueStore(f.db),
        offline: f.coordinator,
        readingActivity: reading,
        isReading: () => reading.value,
        inspect: (_, _, _) async => fail('already inspected'),
      )..recover();
      final first = queue();
      final entered = Completer<void>(), release = Completer<void>();
      source.beforeBlock = (offset, cancellation) async {
        if (offset < _block) return;
        if (!entered.isCompleted) entered.complete();
        await cancellation!.wait(release.future);
      };
      first.enqueue(f.entry.document.id);
      first.start();
      await entered.future;
      final settled = Completer<void>();
      final subscription = f.coordinator.changes.listen((_) {
        if (f.coordinator.active == null && !settled.isCompleted) {
          settled.complete();
        }
      });
      first.dispose();
      await settled.future;
      await subscription.cancel();
      release.complete();
      expect(
        f.store.latest(f.entry.document.id)!.phase,
        OfflinePhase.interrupted,
      );
      expect(f.coordinator.retainedBytes(f.entry.document.id), _block);

      source.beforeBlock = null;
      await f.coordinator.recover();
      final second = queue();
      addTearDown(second.dispose);
      expect(second.running, isFalse);
      final before = source.offsets.length;
      reading.value = true;
      second.start();
      await Future<void>.delayed(Duration.zero);
      expect(source.offsets.length, before);
      final completed = queuedState(
        second,
        f.entry.document.id,
        DownloadQueueState.completed,
      );
      reading.value = false;
      await completed;
      expect(source.offsets[before], _block);
    },
  );

  test(
    'queue removal cleans its prefix and rejects retries until cleanup finishes',
    () async {
      final first = await interrupt();
      final files = _GateFiles(f.files.root);
      f.files = files;
      configure();
      await f.coordinator.recover();
      final entered = Completer<void>(), release = Completer<void>();
      files.beforeCheckpointDelete = (_) async {
        entered.complete();
        await release.future;
      };
      final queue = DownloadQueue(
        store: SqliteDownloadQueueStore(f.db),
        offline: f.coordinator,
        readingActivity: const AlwaysStoppedAnimation(false),
        isReading: () => false,
        inspect: (_, _, _) async => fail('already inspected'),
      )..recover();
      addTearDown(queue.dispose);
      queue.enqueue(first.documentId);
      SqliteDownloadQueueStore(f.db).save([
        queue
            .itemFor(first.documentId)!
            .change(
              DownloadQueueState.needsAttention,
              reason: 'offline',
              operationId: first.id,
            ),
      ]);
      queue.recover();
      final removing = queue.remove(first.documentId);
      await entered.future;
      expect(queue.isRemoving(first.documentId), isTrue);
      queue.retry(first.documentId);
      expect(queue.retryRecoverable(), 0);
      expect(
        queue.itemFor(first.documentId)!.state,
        DownloadQueueState.needsAttention,
      );
      release.complete();
      await removing;
      expect(queue.items, isEmpty);
      expect(await f.files.length(first.staging), isNull);
      expect(await f.files.readCheckpoint(first.staging), isNull);
      expect(f.coordinator.retainedBytes(first.documentId), 0);
    },
  );

  test(
    'prefix larger than retention budget is cleaned on network failure',
    () async {
      configure(bytes: _block);
      final first = await interrupt();
      expect(first.ownsStage, isFalse);
      expect(await f.files.length(first.staging), isNull);
      expect(f.coordinator.retainedBytes(first.documentId), 0);
    },
  );

  test('retention count evicts only the oldest unpublished prefix', () async {
    final second = await addBook('second');
    configure(count: 1);
    final first = await interrupt();
    now = now.add(const Duration(minutes: 1));
    final next = await interrupt(second.document.id);
    expect(next.ownsStage, isTrue);
    expect(await f.files.length(first.staging), isNull);
    expect(f.coordinator.retainedBytes(first.documentId), 0);
    expect(f.coordinator.retainedBytes(next.documentId), _block);
  });

  test(
    'expired prefixes are pruned locally without opening their source',
    () async {
      final first = await interrupt();
      now = now.add(const Duration(days: 8));
      final requests = source.opens;
      await f.coordinator.recover();
      expect(source.opens, requests);
      expect(await f.files.length(first.staging), isNull);
      expect(f.coordinator.retainedBytes(first.documentId), 0);
    },
  );

  test(
    'uncleanable owned stage still consumes retention budget after restart',
    () async {
      final second = await addBook('second');
      configure(count: 1);
      final first = await interrupt();
      f.store.save(first.change(phase: OfflinePhase.cleanupRequired));
      final files = _GateFiles(f.files.root)..undeletableId = first.id;
      f.files = files;
      configure(count: 1);
      await f.coordinator.recover();
      expect(
        f.store.latest(first.documentId)!.phase,
        OfflinePhase.cleanupRequired,
      );
      final next = await interrupt(second.document.id);
      expect(next.ownsStage, isFalse);
      expect(await files.length(next.staging), isNull);
      expect(await files.length(first.staging), 2 * _block);
    },
  );
}
