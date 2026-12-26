import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'document_factory.dart';
import 'source_registry.dart';
import 'remote_library.dart';
import 'replica_usage.dart';
import 'offline_resume.dart';
import 'offline_verification.dart';

class OfflineRecoveryProgress {
  const OfflineRecoveryProgress({
    required this.completed,
    required this.total,
    this.verifiedBytes = 0,
    this.fileBytes = 0,
  });

  final int completed;
  final int total;
  final int verifiedBytes;
  final int fileBytes;

  double get fraction => total == 0
      ? 1
      : (completed + (fileBytes == 0 ? 0 : verifiedBytes / fileBytes)) / total;
}

class OfflineCoordinator {
  OfflineCoordinator({
    required this.store,
    required this.documents,
    required this.replicas,
    required this.registry,
    required this.files,
    required this.usage,
    required this.validateImage,
    this.blockSize = 1024 * 1024,
    this.inspector = const DefaultDocumentFactory(),
    this.catalog,
    this.validateFormat,
    this.activeLocationId,
    this.accounts,
    this.maximumRetainedBytes = 512 * 1024 * 1024,
    this.maximumRetainedDownloads = 8,
    this.maximumCheckpointAge = const Duration(days: 7),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    if (blockSize <= 0) throw ArgumentError.value(blockSize);
    if (maximumRetainedBytes < 0 ||
        maximumRetainedDownloads < 0 ||
        maximumCheckpointAge <= Duration.zero) {
      throw ArgumentError('Invalid offline retention limits');
    }
  }
  final OfflineStore store;
  final DocumentStore documents;
  final DocumentReplicaStore replicas;
  final SourceRegistry registry;
  final OfflineFiles files;
  final ReplicaUsage usage;
  final Future<void> Function(Uint8List) validateImage;
  final int blockSize;
  final DocumentInspector inspector;
  final LibraryCatalog? catalog;
  final void Function(DocumentFormat)? validateFormat;
  final String? Function()? activeLocationId;
  final SourceAccountStore? accounts;
  final int maximumRetainedBytes, maximumRetainedDownloads;
  final Duration maximumCheckpointAge;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast(sync: true);
  Stream<void> get changes => _changes.stream;
  // Only active download controls subscribe. A verification tick must not
  // invalidate the library or cause a queue/database write.
  final _verificationChanges =
      StreamController<OfflineVerificationProgress>.broadcast(sync: true);
  Stream<OfflineVerificationProgress> get verificationChanges =>
      _verificationChanges.stream;
  OfflineVerificationProgress? _verificationProgress;
  OfflineVerificationProgress? get verificationProgress =>
      _verificationProgress;
  Future<OfflineOperation>? _running;
  DocumentId? _active;
  CancellationController? _cancellation;
  OfflineOperation? _currentOperation;
  bool _retainOnCancel = false;
  final _retained = <DocumentId, _RetainedPrefix>{};
  final _uncleared = <String, int>{};
  double? _transferBytesPerSecond;
  bool _recovering = false;
  final Set<DocumentId> _deleting = {};
  DocumentId? get active => _active;
  double? get transferBytesPerSecond => _transferBytesPerSecond;
  OfflineStatus? status(DocumentId id) => store.summary(id);

  /// Locally owned bytes pending fresh source and prefix verification.
  int retainedBytes(DocumentId id) => _retained[id]?.checkpoint.written ?? 0;
  List<DocumentReplica> remoteCandidates(DocumentId id) => replicas
      .replicasForDocument(id)
      .where(
        (r) =>
            r.kind == DocumentReplicaKind.remote &&
            r.availability == DocumentAvailability.available,
      )
      .toList();
  void cancel(DocumentId id, {bool retainCheckpoint = false}) {
    final cancellation = _cancellation;
    if (_active != id || cancellation == null) return;
    // An explicit cancellation always wins over an earlier shutdown request.
    if (!cancellation.token.isCancelled || !retainCheckpoint) {
      _retainOnCancel = retainCheckpoint;
    }
    try {
      final current = _currentOperation;
      final saved = store.latest(id);
      if (saved != null &&
          (current == null
              ? saved.ownsStage && !saved.ownsFinal
              : saved.id == current.id) &&
          saved.phase != OfflinePhase.completed) {
        // Persist intent before returning to the UI. A process exit while the
        // network unwinds must not turn an explicit cancel into a resume.
        store.save(
          saved.change(
            phase: _retainOnCancel
                ? OfflinePhase.interrupted
                : OfflinePhase.cancelled,
            error: _retainOnCancel ? 'interrupted' : 'cancelRequested',
          ),
        );
      }
    } finally {
      _verificationProgress = null;
      cancellation.cancel();
    }
  }

  void _notify() {
    _changes.add(null);
  }

  Future<OfflineOperation> download(
    DocumentId id, {
    DocumentReplicaId? sourceReplica,
  }) {
    if (_recovering || _deleting.contains(id))
      throw const OfflineException('busy');
    if (_running != null) {
      if (_active == id) return _running!;
      throw const OfflineException('busy');
    }
    final prior = status(id);
    if (prior?.error == 'storageUnavailable' &&
        (prior!.ownsFinal || !prior.terminal)) {
      throw const OfflineException('storageUnavailable');
    }
    if (prior != null && !prior.terminal)
      throw const OfflineException('cleanupRequired');
    final locationId = activeLocationId?.call();
    _active = id;
    _retainOnCancel = false;
    final cancel = _cancellation = CancellationController();
    // Assign the future before starting work or notifying listeners.
    final result = Completer<OfflineOperation>();
    _running = result.future;
    () async {
      try {
        result.complete(await _download(id, sourceReplica, cancel, locationId));
      } catch (e, st) {
        result.completeError(e, st);
      } finally {
        _running = null;
        _active = null;
        _cancellation = null;
        _currentOperation = null;
        _verificationProgress = null;
        _notify();
      }
    }();
    return result.future;
  }

  Future<OfflineOperation> _download(
    DocumentId id,
    DocumentReplicaId? requested,
    CancellationController cancel,
    String? locationId,
  ) async {
    final document = documents.documentById(id);
    if (document == null ||
        !const {
          DocumentFormat.cbz,
          DocumentFormat.epub,
          DocumentFormat.mobi,
          DocumentFormat.pdf,
        }.contains(document.format)) {
      throw const OfflineException('needsInspection');
    }
    validateFormat?.call(document.format);
    if (replicas
        .replicasForDocument(id)
        .any(
          (r) =>
              r.kind != DocumentReplicaKind.remote &&
              r.availability == DocumentAvailability.available,
        )) {
      throw const OfflineException('alreadyLocal');
    }
    final candidates = remoteCandidates(id);
    if (requested == null && candidates.length != 1)
      throw const OfflineException('chooseSource');
    final replica = candidates
        .where((r) => requested == null || r.id == requested)
        .firstOrNull;
    if (replica == null) throw const OfflineException('sourceUnavailable');
    final binding = SourceBinding(registry, registry.require(replica.sourceId));
    final runtime = binding.source;
    final streamSource = runtime is DownloadStorageSource
        ? runtime as DownloadStorageSource
        : null;
    if (streamSource == null && !runtime.capabilities.randomAccess) {
      throw const OfflineException('unsupported');
    }
    final needsPreparation = document.needsPreparation;
    if (needsPreparation
        ? streamSource == null || catalog == null
        : document.fingerprint == null ||
              document.fingerprint!.isEmpty ||
              document.pages.length != document.pageCount) {
      throw const OfflineException('needsInspection');
    }
    final resumeBinding = streamSource == null
        ? _resumeBinding(document, replica, locationId)
        : null;
    final resumeAccount = resumeBinding == null
        ? null
        : _accountBinding(replica.sourceId);
    void check() {
      binding.check(cancel.token);
      if (resumeBinding != null &&
          _accountBinding(replica.sourceId) != resumeAccount) {
        throw const OfflineException('sourceUnavailable');
      }
    }

    final subscription = registry.changes.listen((_) {
      try {
        binding.check();
      } catch (_) {
        cancel.cancel();
      }
    });
    final remove = runtime is SessionBoundSource
        ? (runtime as SessionBoundSource).session.cancellation.onCancel(
            cancel.cancel,
          )
        : () {};
    OfflineOperation? operation;
    RandomAccessDataSource? raw;
    OfflineWriter? writer;
    Timer? transferSampler;
    var committed = false;
    Document? prepared;
    OfflineResumeCheckpoint? durableCheckpoint;
    void update(OfflineOperation next) {
      store.save(next);
      operation = next;
      _currentOperation = next;
      _notify();
    }

    void stopTransferSampling() {
      transferSampler?.cancel();
      _transferBytesPerSecond = null;
    }

    try {
      await _trimRetained();
      OfflineOperation draft() => OfflineOperation(
        id: generateUuidV4(),
        locationId: locationId,
        documentId: id,
        sourceReplicaId: replica.id,
        sourceId: replica.sourceId,
        fingerprint: document.fingerprint ?? '',
        pageMap: pageMapSignature(document.pages),
        size: 0,
      );
      final prior = store.latest(id);
      _retained.remove(id);
      if (prior != null && prior.ownsStage && !prior.ownsFinal) {
        operation = _currentOperation = prior;
        durableCheckpoint = await _readCheckpoint(prior);
        check();
        if (durableCheckpoint?.binding != resumeBinding ||
            prior.locationId != locationId) {
          durableCheckpoint = null;
        }
        if (durableCheckpoint == null) {
          await _discardPartial(prior);
          operation = null;
        } else {
          operation = prior.change(
            phase: OfflinePhase.preparing,
            written: durableCheckpoint.written,
          );
        }
      }
      operation ??= draft();
      if (locationId != null) {
        try {
          await files.path(operation!.staging);
        } on OfflineLocationUnavailable {
          throw const OfflineException('storageUnavailable');
        }
      }
      check();
      update(operation!);
      check();
      final before = await binding.source.stat(
        replica.locator,
        cancellation: cancel.token,
      );
      check();
      if (before.kind != SourceEntryKind.file ||
          before.size == null ||
          before.size! <= 0)
        throw const OfflineException('invalidLength');
      if (needsPreparation &&
          ((document.expectedRemoteSize != null &&
                  document.expectedRemoteSize != before.size) ||
              (document.expectedRemoteRevision != null &&
                  document.expectedRemoteRevision != before.revision))) {
        throw const OfflineException('versionChanged');
      }
      update(operation!.change(size: before.size!, revision: before.revision));
      var digestResult = OfflineDigestSink();
      var hash = sha256.startChunkedConversion(digestResult);
      OfflineResumeCheckpoint? checkpoint;
      final Stream<List<int>> chunks;
      if (streamSource != null) {
        chunks = streamSource.openDownload(
          replica.locator,
          cancellation: cancel.token,
        );
      } else {
        final input = raw = await runtime.openRandomAccess(
          replica.locator,
          cancellation: cancel.token,
        );
        check();
        final revision = resumeBinding != null && input is InitialSourceRevision
            ? await input.initialContentRevision()
            : null;
        check();
        if (await input.length() != before.size) {
          throw const OfflineException('versionChanged');
        }
        check();
        if (resumeBinding != null &&
            revision != null &&
            revision.isNotEmpty &&
            revision.length <= 4096) {
          checkpoint = OfflineResumeCheckpoint(
            binding: resumeBinding,
            representation: OfflineResumeCheckpoint.digest([
              input.identifier,
              revision,
              before.size,
              blockSize,
            ]),
            size: before.size!,
            blockSize: blockSize,
            written: 0,
            chain: OfflineResumeCheckpoint.initialChain,
            updatedAt: _now().toUtc(),
          );
        }
        final saved = durableCheckpoint;
        if (saved != null) {
          var verified = false;
          if (checkpoint?.representation == saved.representation &&
              checkpoint?.size == saved.size &&
              checkpoint?.blockSize == saved.blockSize) {
            try {
              verified = await saved.verifyPrefix(
                files,
                operation!.staging,
                cancellation: cancel.token,
                onBytes: hash.add,
              );
            } on FormatException {
              // An incomplete/corrupt local prefix is disposable, never input.
            }
          }
          check();
          if (verified) {
            checkpoint = saved;
            writer = await files.resume(operation!.staging, saved.written);
          } else {
            hash.close();
            digestResult = OfflineDigestSink();
            hash = sha256.startChunkedConversion(digestResult);
            await _discardPartial(operation!);
            durableCheckpoint = null;
            update(
              draft().change(size: before.size!, revision: before.revision),
            );
          }
        }
        chunks = _readBlocks(
          input,
          before.size!,
          cancel.token,
          offset: writer == null ? 0 : operation!.written,
        );
      }
      check();
      writer ??= await files.create(operation!.staging);
      // Remember ownership in memory before a possibly failing DB write.
      operation = operation!.change(ownsStage: true);
      update(operation!.change(phase: OfflinePhase.transferring));
      check();
      final checkpointClock = Stopwatch()..start();
      var checkpointWritten = operation!.written;
      var durableWritten = durableCheckpoint?.written ?? 0;
      final durableClock = Stopwatch()..start();
      final transferClock = Stopwatch()..start();
      var sampledWritten = operation!.written;
      var sampledMicros = 0;
      transferSampler = Timer.periodic(const Duration(seconds: 1), (_) {
        final written = operation!.written;
        final micros = transferClock.elapsedMicroseconds;
        if (micros <= sampledMicros) return;
        final intervalRate =
            (written - sampledWritten) *
            Duration.microsecondsPerSecond /
            (micros - sampledMicros);
        sampledWritten = written;
        sampledMicros = micros;
        final previous = _transferBytesPerSecond;
        _transferBytesPerSecond = previous == null
            ? intervalRate
            : (previous + intervalRate) / 2;
        _notify();
      });
      await for (final chunk in chunks) {
        check();
        if (chunk.isEmpty) continue;
        if (operation!.written + chunk.length > operation!.size) {
          throw const OfflineException('invalidLength');
        }
        await writer.write(
          chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        );
        check();
        hash.add(chunk);
        final written = operation!.written + chunk.length;
        operation = operation!.change(written: written);
        if (checkpoint != null) {
          if (written > maximumRetainedBytes) {
            // The active user-requested transfer may grow, but its implicit
            // retained prefix must never exceed the separate retention budget.
            await files.deleteCheckpoint(operation!.staging);
            checkpoint = durableCheckpoint = null;
          } else {
            checkpoint = checkpoint.append(chunk, _now());
            if (durableWritten == 0 ||
                written - durableWritten >= 4 * 1024 * 1024 ||
                durableClock.elapsedMilliseconds >= 1000 ||
                written == operation!.size) {
              await writer.flush();
              check();
              await files.writeCheckpoint(
                operation!.staging,
                checkpoint.encode(),
              );
              durableCheckpoint = checkpoint;
              durableWritten = written;
              durableClock.reset();
              check();
            }
          }
        }
        // UI/database progress may advance beyond the flushed resume offset.
        if (checkpointWritten == 0 ||
            written - checkpointWritten >= 1024 * 1024 ||
            checkpointClock.elapsedMilliseconds >= 250) {
          update(operation!);
          checkpointWritten = written;
          checkpointClock.reset();
        }
      }
      if (operation!.written != operation!.size) {
        throw const OfflineException('invalidLength');
      }
      hash.close();
      await writer.flush();
      check();
      final closing = writer;
      writer = null;
      await closing.close();
      check();
      final closingRaw = raw;
      raw = null;
      await closingRaw?.close();
      check();
      stopTransferSampling();
      update(
        operation!.change(
          phase: OfflinePhase.verifying,
          digest: digestResult.value.toString(),
        ),
      );
      final clock = Stopwatch()..start();
      final verification = OfflineVerificationReporter(
        operationId: operation!.id,
        elapsedMilliseconds: () => clock.elapsedMilliseconds,
        publish: (progress) {
          cancel.token.throwIfCancelled();
          _verificationProgress = progress;
          _verificationChanges.add(progress);
          // A synchronous observer may have cancelled from this notification.
          cancel.token.throwIfCancelled();
        },
      );
      final fileSize = operation!.size;
      var hashed = 0;
      verification.report(OfflineVerificationStage.file, 0, fileSize);
      if (await files.length(operation!.staging) != fileSize)
        throw const OfflineException('invalidLength');
      check();
      final diskResult = OfflineDigestSink();
      final diskHash = sha256.startChunkedConversion(diskResult);
      await for (final chunk in files.read(
        operation!.staging,
        chunkSize: blockSize,
      )) {
        check();
        diskHash.add(chunk);
        hashed += chunk.length;
        if (hashed < fileSize) {
          verification.report(OfflineVerificationStage.file, hashed, fileSize);
        }
      }
      diskHash.close();
      check();
      if (diskResult.value.toString() != operation!.digest)
        throw const OfflineException('digestMismatch');
      verification.report(OfflineVerificationStage.file, hashed, fileSize);
      verification.report(OfflineVerificationStage.pages, 0);
      final local = await LocalFileDataSource.open(
        await files.path(operation!.staging),
      );
      // The factory owns local from this call, including failure.
      final checked = await inspector.inspect(
        id: id,
        format: document.format,
        source: local,
        pageMap: document.pages,
        expectedFingerprint: document.fingerprint,
      );
      try {
        check();
        if (needsPreparation) {
          if (checked.pageCount < 1 ||
              checked.fingerprint.isEmpty ||
              checked.documentPages.length != checked.pageCount) {
            throw const OfflineException('pageMapMismatch');
          }
          prepared = Document(
            id: id,
            format: document.format,
            pageCount: checked.pageCount,
            fingerprint: checked.fingerprint,
            pages: checked.documentPages,
          );
          update(
            operation!.change(
              fingerprint: checked.fingerprint,
              pageMap: pageMapSignature(checked.documentPages),
            ),
          );
        } else if (pageMapSignature(checked.documentPages) !=
            operation!.pageMap) {
          throw const OfflineException('pageMapMismatch');
        }
        final pageCount = checked.pageCount;
        verification.report(OfflineVerificationStage.pages, 0, pageCount);
        for (var i = 0; i < pageCount; i++) {
          check();
          final publication = checked.epubPublication;
          if (publication == null) {
            final bytes = await checked.readPage(i);
            check();
            if (i == 0) await validateImage(bytes);
          } else {
            await checked.readEpubResource(publication.spine[i].path);
          }
          await Future<void>.delayed(Duration.zero);
          check();
          verification.report(OfflineVerificationStage.pages, i + 1, pageCount);
        }
      } catch (_) {
        try {
          await checked.close();
        } catch (_) {}
        rethrow;
      }
      await checked.close();
      check();
      verification.report(OfflineVerificationStage.source, 0);
      final after = await binding.source.stat(
        replica.locator,
        cancellation: cancel.token,
      );
      check();
      if (after.kind != SourceEntryKind.file ||
          after.size != operation!.size ||
          (operation!.revision != null &&
              after.revision != operation!.revision))
        throw const OfflineException('versionChanged');
      if (durableCheckpoint != null) {
        await files.deleteCheckpoint(operation!.staging);
        durableCheckpoint = null;
        check();
      }
      _verificationProgress = null;
      update(operation!.change(phase: OfflinePhase.publishing));
      check();
      final movesStaging = files.movesStagingOnPublish(operation!.target);
      await files.publish(operation!.staging, operation!.target);
      operation = operation!.change(ownsFinal: true, ownsStage: !movesStaging);
      update(operation!);
      check();
      if (operation!.ownsStage) {
        await files.delete(operation!.staging);
        operation = operation!.change(ownsStage: false);
        update(operation!);
        check();
      }
      final path = await files.path(operation!.target);
      check();
      if (prepared case final verified?) {
        final library = catalog!;
        if (library
                .findRemote(replica.sourceId, replica.locator)
                ?.document
                .id !=
            id) {
          throw const OfflineException('sourceUnavailable');
        }
        library.completePreparation(verified, verified.pages);
      }
      store.publish(operation!, path, check);
      committed = true;
      operation = operation!.change(phase: OfflinePhase.completed);
      _currentOperation = operation;
      _notify();
      return operation!;
    } catch (error) {
      _verificationProgress = null;
      stopTransferSampling();
      if (raw != null) {
        try {
          await raw.close();
        } catch (_) {}
        raw = null;
      }
      if (writer != null) {
        try {
          await writer.close();
        } catch (_) {}
        writer = null;
      }
      if (committed) return operation!;
      final o = operation;
      if (o == null) rethrow;
      final code = switch (error) {
        OfflineException(:final code) => code,
        OfflineLocationUnavailable() => 'storageUnavailable',
        SourceException(:final kind) => kind.name,
        AccountException(
          problem: AccountProblem.needsReauth || AccountProblem.repairRequired,
        ) =>
          'authRequired',
        AccountException(:final problem)
            when problem == AccountProblem.offline ||
                problem == AccountProblem.timeout =>
          problem.name,
        FileSystemException(osError: OSError(errorCode: 28)) => 'diskFull',
        FileSystemException(osError: OSError(errorCode: 1 || 13 || 30)) =>
          'permissionDenied',
        FileSystemException(osError: OSError(errorCode: 18 || 45 || 95))
            when o.locationId != null =>
          'storageUnsupported',
        _ => 'ioOrValidation',
      };
      final checkpoint = durableCheckpoint;
      final retryableNetwork = switch (error) {
        SourceException(:final kind, retryable: true)
            when kind == SourceErrorKind.offline ||
                kind == SourceErrorKind.timeout =>
          true,
        AccountException(:final problem)
            when problem == AccountProblem.offline ||
                problem == AccountProblem.timeout =>
          true,
        _ => false,
      };
      int? retainedLength;
      if (checkpoint != null &&
          o.ownsStage &&
          !o.ownsFinal &&
          ((!cancel.token.isCancelled && retryableNetwork) ||
              (cancel.token.isCancelled && _retainOnCancel)) &&
          checkpoint.binding == _resumeBinding(document, replica, locationId)) {
        try {
          retainedLength = await _retainPrefix(o, checkpoint);
          if ((cancel.token.isCancelled && !_retainOnCancel) ||
              checkpoint.binding !=
                  _resumeBinding(document, replica, locationId)) {
            retainedLength = null;
          }
        } catch (_) {
          // A prefix is optional. Failure to establish safe retention falls
          // back to the existing owned-artifact cleanup, never publication.
        }
      }
      var clean = true;
      if (retainedLength == null) {
        try {
          await _clean(o);
          if (_retained[id]?.operation.id == o.id) _retained.remove(id);
          _uncleared.remove(o.id);
        } catch (_) {
          clean = false;
          await _accountUncleared(o);
        }
      }
      final ended = o.change(
        phase: !clean
            ? OfflinePhase.cleanupRequired
            : retainedLength != null && cancel.token.isCancelled
            ? OfflinePhase.interrupted
            : cancel.token.isCancelled
            ? OfflinePhase.cancelled
            : OfflinePhase.failed,
        written: retainedLength == null ? o.written : checkpoint!.written,
        ownsStage: retainedLength != null || (!clean && o.ownsStage),
        ownsFinal: clean ? false : o.ownsFinal,
        error: retainedLength != null && cancel.token.isCancelled
            ? 'interrupted'
            : code,
      );
      store.save(ended);
      if (retainedLength != null) {
        _retained[id] = _RetainedPrefix(ended, checkpoint!, retainedLength);
      }
      _notify();
      return ended;
    } finally {
      remove();
      await subscription.cancel();
    }
  }

  Stream<List<int>> _readBlocks(
    RandomAccessDataSource input,
    int size,
    CancellationToken token, {
    int offset = 0,
  }) async* {
    while (offset < size) {
      token.throwIfCancelled();
      final length = min(blockSize, size - offset);
      final block = Uint8List(length);
      var received = 0;
      while (received < length) {
        token.throwIfCancelled();
        final remaining = length - received;
        final chunk = input is CancellableRandomAccessDataSource
            ? await input.readCancellable(
                offset + received,
                remaining,
                cancellation: token,
              )
            : await input.read(offset + received, remaining);
        if (chunk.isEmpty || chunk.length > remaining) {
          throw const OfflineException('invalidRead');
        }
        block.setRange(received, received + chunk.length, chunk);
        received += chunk.length;
      }
      offset += length;
      yield block;
    }
  }

  String? _resumeBinding(
    Document document,
    DocumentReplica replica,
    String? locationId,
  ) {
    if (maximumRetainedBytes < blockSize ||
        maximumRetainedDownloads == 0 ||
        blockSize > OfflineResumeCheckpoint.maximumBlockSize) {
      return null;
    }
    final account = _accountBinding(replica.sourceId);
    if (account == null) return null;
    return OfflineResumeCheckpoint.digest([
      'offline-resume-binding-v1',
      account,
      replica.id.value,
      replica.locator.value,
      document.id.value,
      document.format.name,
      document.fingerprint,
      pageMapSignature(document.pages),
      locationId,
    ]);
  }

  String? _accountBinding(SourceId id) {
    final account = accounts?.all().where((row) => row.id == id).firstOrNull;
    if (account == null ||
        !account.enabled ||
        account.lifecycle != SourceLifecycle.configured ||
        account.generation < 0 ||
        [
          account.provider,
          account.accountId,
          account.authProfileId,
        ].any((value) => value.isEmpty || value.length > 4096)) {
      return null;
    }
    return OfflineResumeCheckpoint.digest([
      'offline-resume-account-v1',
      account.id.value,
      account.provider,
      account.accountId,
      account.authProfileId,
      account.generation,
    ]);
  }

  Future<OfflineResumeCheckpoint?> _readCheckpoint(OfflineOperation o) async {
    if (!o.ownsStage ||
        o.ownsFinal ||
        !const {
          OfflinePhase.preparing,
          OfflinePhase.transferring,
          OfflinePhase.verifying,
          OfflinePhase.failed,
          OfflinePhase.interrupted,
        }.contains(o.phase) ||
        o.error == 'cancelRequested' ||
        maximumRetainedDownloads == 0) {
      return null;
    }
    try {
      final text = await files.readCheckpoint(o.staging);
      if (text == null) return null;
      final checkpoint = OfflineResumeCheckpoint.decode(text);
      final length = await files.length(o.staging);
      if (checkpoint.size != o.size ||
          checkpoint.blockSize != blockSize ||
          checkpoint.expired(_now().toUtc(), maximumCheckpointAge) ||
          length == null ||
          length < checkpoint.written ||
          length > checkpoint.size ||
          length > maximumRetainedBytes ||
          await files.length(o.target) != null) {
        return null;
      }
      return checkpoint;
    } on FormatException {
      return null;
    }
  }

  Future<void> _discardPartial(OfflineOperation o) async {
    if (!o.ownsStage || o.ownsFinal) return;
    // This durable phase cannot be mistaken for a resumable transfer after a
    // crash in deletion or while the selected storage location is unavailable.
    store.save(o.change(phase: OfflinePhase.cleanupRequired));
    await _clean(o);
    store.save(
      o.change(phase: OfflinePhase.interrupted, written: 0, ownsStage: false),
    );
    _retained.remove(o.documentId);
    _uncleared.remove(o.id);
  }

  Future<void> _accountUncleared(OfflineOperation o) async {
    if (!o.ownsStage || o.ownsFinal) return;
    var bytes = max(o.size, o.written);
    try {
      bytes = await files.length(o.staging) ?? 0;
    } catch (_) {
      // An inaccessible selected volume is not proof that its bytes vanished.
    }
    if (_retained[o.documentId]?.operation.id == o.id) {
      _retained.remove(o.documentId);
    }
    _uncleared[o.id] = bytes;
  }

  Future<int?> _retainPrefix(
    OfflineOperation o,
    OfflineResumeCheckpoint checkpoint,
  ) async {
    final length = await files.length(o.staging);
    if (length == null ||
        length < checkpoint.written ||
        length > o.size ||
        length > maximumRetainedBytes ||
        checkpoint.size != o.size ||
        checkpoint.written <= 0 ||
        checkpoint.expired(_now().toUtc(), maximumCheckpointAge) ||
        await files.length(o.target) != null) {
      return null;
    }
    if (!await _trimRetained(incomingBytes: length, incomingCount: 1)) {
      return null;
    }
    return length;
  }

  Future<bool> _trimRetained({
    int incomingBytes = 0,
    int incomingCount = 0,
  }) async {
    final oldest = _retained.values.toList()
      ..sort(
        (a, b) => a.checkpoint.updatedAt.compareTo(b.checkpoint.updatedAt),
      );
    int totalBytes() =>
        _retained.values.fold(0, (sum, item) => sum + item.bytes) +
        _uncleared.values.fold(0, (sum, bytes) => sum + bytes);
    bool fits() =>
        totalBytes() + incomingBytes <= maximumRetainedBytes &&
        _retained.length + _uncleared.length + incomingCount <=
            maximumRetainedDownloads;
    for (final entry in oldest) {
      final o = entry.operation;
      if (_active == o.documentId) continue;
      if (!_deleting.add(o.documentId)) continue;
      try {
        final current = store.latest(o.documentId);
        if (current?.id != o.id || current!.ownsFinal || !current.ownsStage) {
          _retained.remove(o.documentId);
          continue;
        }
        if (!entry.checkpoint.expired(_now().toUtc(), maximumCheckpointAge) &&
            fits()) {
          continue;
        }
        try {
          await _discardPartial(current);
        } catch (_) {
          // The failed deletion remains cleanupRequired and still consumes its
          // budget. Never create more retained data by pretending it was freed.
          final latest = store.latest(o.documentId);
          if (latest != null && latest.ownsStage && !latest.ownsFinal) {
            await _accountUncleared(latest);
          }
        }
      } finally {
        _deleting.remove(o.documentId);
      }
    }
    return fits();
  }

  /// Explicit queue removal discards only an unpublished, owned staging file.
  Future<void> discardPartial(DocumentId id) async {
    if (_recovering || _active == id || !_deleting.add(id)) {
      throw const OfflineException('busy');
    }
    try {
      final o = store.latest(id);
      if (o == null || !o.ownsStage || o.ownsFinal) return;
      await _discardPartial(o);
      store.save(
        o.change(phase: OfflinePhase.cancelled, ownsStage: false, written: 0),
      );
    } on OfflineLocationUnavailable {
      throw const OfflineException('storageUnavailable');
    } finally {
      _deleting.remove(id);
      _notify();
    }
  }

  Future<void> _clean(OfflineOperation o) async {
    if (o.ownsStage) {
      await files.deleteCheckpoint(o.staging);
      await files.delete(o.staging);
    }
    if (o.ownsFinal) await files.delete(o.target);
    // A crash between file creation/link and ownership save is ambiguous.
    if (!o.ownsStage && await files.length(o.staging) != null ||
        !o.ownsFinal && await files.length(o.target) != null)
      throw const OfflineException('unknownArtifact');
  }

  // Older direct downloads persisted their draft identity even after the
  // publication transaction installed a verified document and local replica.
  // Only this precise, fully written draft is eligible for repair.
  bool _legacyDraft(OfflineOperation o) =>
      o.fingerprint.isEmpty &&
      o.pageMap == '[]' &&
      o.ownsFinal &&
      !o.ownsStage &&
      o.size > 0 &&
      o.written == o.size &&
      o.digest != null;

  Future<OfflineOperation> _repairDraft(
    OfflineOperation o,
    DocumentReplica replica,
    String path,
  ) async {
    final document = documents.documentById(o.documentId);
    final fingerprint = document?.fingerprint;
    if (document == null ||
        fingerprint == null ||
        fingerprint.isEmpty ||
        replica.fingerprint != fingerprint ||
        document.needsPreparation ||
        document.pages.length != document.pageCount ||
        store.latest(o.documentId)?.id != o.id) {
      throw const OfflineException('versionChanged');
    }
    final checked = await inspector.inspect(
      id: document.id,
      format: document.format,
      source: await LocalFileDataSource.open(path),
      pageMap: document.pages,
      expectedFingerprint: fingerprint,
    );
    try {
      final pageMap = pageMapSignature(document.pages);
      if (checked.fingerprint != fingerprint ||
          checked.pageCount != document.pageCount ||
          pageMapSignature(checked.documentPages) != pageMap) {
        throw const OfflineException('pageMapMismatch');
      }
      return o.change(
        fingerprint: fingerprint,
        pageMap: pageMap,
        phase: OfflinePhase.completed,
      );
    } finally {
      await checked.close();
    }
  }

  Future<void> _recoverCompleted(
    OfflineOperation o, {
    void Function(int)? onVerified,
  }) async {
    usage.quarantine(o.replicaId);
    final length = await files.length(o.target);
    if (length == null) {
      store.missing(o);
      usage.clearQuarantine(o.replicaId);
      return;
    }
    final replica = replicas
        .replicasForDocument(o.documentId)
        .where((r) => r.id == o.replicaId)
        .firstOrNull;
    if (length != o.size || replica == null) {
      store.quarantine(o);
      return;
    }

    final path = await files.path(o.target);
    final repair = _legacyDraft(o);
    if (repair || replica.location != path || o.error == 'storageUnavailable') {
      // Match the content before rebinding after a container move or after
      // a selected folder has become accessible again.
      final expected = o.digest;
      if (!o.ownsFinal ||
          replica.kind != DocumentReplicaKind.managedLocal ||
          replica.sourceId != const SourceId('local') ||
          (!repair && replica.fingerprint != o.fingerprint) ||
          expected == null ||
          await _recoveryDigest(o, onVerified) != expected) {
        store.quarantine(o);
        return;
      }
      if (repair) o = await _repairDraft(o, replica, path);
      replicas.saveReplica(
        DocumentReplica(
          id: replica.id,
          documentId: replica.documentId,
          sourceId: replica.sourceId,
          location: path,
          kind: replica.kind,
          availability: replica.availability,
          fingerprint: replica.fingerprint,
          cachedAt: replica.cachedAt,
          updatedAt: replica.updatedAt,
        ),
      );
    }
    if (repair || o.error == 'storageUnavailable') store.locationRestored(o);
    usage.clearQuarantine(o.replicaId);
  }

  Future<bool> _recoverExclusivePublication(OfflineOperation o) async {
    if (o.phase != OfflinePhase.publishing ||
        !o.ownsStage ||
        o.ownsFinal ||
        !files.movesStagingOnPublish(o.target) ||
        await files.length(o.staging) != null) {
      return false;
    }
    final length = await files.length(o.target);
    if (length == null) return false;
    // Exclusive rename removed the stage. Reconcile only an exact final copy
    // of the verified download. Otherwise preserve the ambiguous artifact.
    if (length != o.size ||
        o.digest == null ||
        await _recoveryDigest(o, null) != o.digest) {
      throw const OfflineException('unknownArtifact');
    }
    store.publish(
      o.change(ownsStage: false, ownsFinal: true),
      await files.path(o.target),
      () {},
    );
    return true;
  }

  Future<String> _recoveryDigest(
    OfflineOperation o,
    void Function(int)? onVerified,
  ) async {
    var verified = 0;
    final clock = Stopwatch()..start();
    onVerified?.call(0);
    final chunks = files.read(o.target, chunkSize: blockSize).map((chunk) {
      verified += chunk.length;
      // Coalesce updates while still showing progress within a large file.
      if (verified >= o.size || clock.elapsedMilliseconds >= 250) {
        onVerified?.call(verified);
        clock.reset();
      }
      return chunk;
    });
    return (await sha256.bind(chunks).first).toString();
  }

  Future<void> recover({
    void Function(OfflineRecoveryProgress)? onProgress,
  }) async {
    if (_running != null || _deleting.isNotEmpty || _recovering)
      throw const OfflineException('busy');
    _recovering = true;
    _retained.clear();
    _uncleared.clear();
    try {
      final operations = store.all();
      var completed = 0;
      void report({int verifiedBytes = 0, int fileBytes = 0}) {
        try {
          onProgress?.call(
            OfflineRecoveryProgress(
              completed: completed,
              total: operations.length,
              verifiedBytes: verifiedBytes,
              fileBytes: fileBytes,
            ),
          );
        } catch (_) {
          // An observer failure must not quarantine an intact offline file.
        }
      }

      report();
      for (final o in operations) {
        try {
          if (o.phase == OfflinePhase.completed ||
              (o.phase == OfflinePhase.quarantined && _legacyDraft(o))) {
            await _recoverCompleted(
              o,
              onVerified: onProgress == null
                  ? null
                  : (bytes) => report(verifiedBytes: bytes, fileBytes: o.size),
            );
          } else if (o.phase == OfflinePhase.quarantined ||
              o.phase == OfflinePhase.missing) {
            // Published content is retained until the user explicitly deletes it.
            // A length check alone cannot establish integrity after quarantine.
            if (o.phase == OfflinePhase.quarantined)
              usage.quarantine(o.replicaId);
          } else if (o.phase == OfflinePhase.cleanupRequired &&
              replicas
                  .replicasForDocument(o.documentId)
                  .any((r) => r.id == o.replicaId)) {
            // Preserve published rows quarantined by the earlier F4A build.
            usage.quarantine(o.replicaId);
            store.quarantine(o);
          } else if (o.phase == OfflinePhase.deleting) {
            final unlock = usage.deleting(o.replicaId);
            try {
              await _clean(o);
              store.finishDelete(o);
            } finally {
              unlock();
            }
          } else if (!o.terminal || o.ownsStage || o.ownsFinal) {
            if (await _recoverExclusivePublication(o)) continue;
            final checkpoint = await _readCheckpoint(o);
            final document = checkpoint == null
                ? null
                : documents.documentById(o.documentId);
            final replica = document == null
                ? null
                : remoteCandidates(
                    o.documentId,
                  ).where((row) => row.id == o.sourceReplicaId).firstOrNull;
            if (checkpoint != null &&
                document != null &&
                replica != null &&
                store.latest(o.documentId)?.id == o.id &&
                checkpoint.binding ==
                    _resumeBinding(document, replica, o.locationId)) {
              final length = await _retainPrefix(o, checkpoint);
              if (length != null) {
                final retained = o.change(
                  phase: OfflinePhase.interrupted,
                  written: checkpoint.written,
                  error: 'interrupted',
                );
                store.save(retained);
                _retained[o.documentId] = _RetainedPrefix(
                  retained,
                  checkpoint,
                  length,
                );
                continue;
              }
            }
            await _clean(o);
            store.save(
              o.change(
                phase: OfflinePhase.interrupted,
                ownsStage: false,
                ownsFinal: false,
              ),
            );
          }
        } catch (error) {
          // An unsuccessful legacy repair must preserve the quarantine and
          // never pass the published file to staging cleanup.
          if (o.phase == OfflinePhase.quarantined) continue;
          await _accountUncleared(o);
          // Keep deletion intent for idempotent removal; all other uncertainty
          // remains non-readable and blocks a new attempt for this document.
          try {
            if (error is OfflineLocationUnavailable ||
                (o.locationId != null && error is FileSystemException)) {
              if (o.phase == OfflinePhase.completed) {
                store.locationUnavailable(o);
              } else {
                // Preserve file ownership and any deletion intent.
                store.save(o.change(error: 'storageUnavailable'));
              }
              continue;
            }
            if (o.phase == OfflinePhase.completed) {
              store.quarantine(o);
              continue;
            }
            store.save(
              o.change(
                phase: o.phase == OfflinePhase.deleting
                    ? OfflinePhase.deleting
                    : OfflinePhase.cleanupRequired,
                error: 'cleanupRequired',
              ),
            );
          } catch (_) {}
        } finally {
          completed++;
          report();
        }
      }
    } finally {
      _recovering = false;
      _notify();
    }
  }

  Future<void> remove(DocumentId id) async {
    if (_recovering || _active == id || !_deleting.add(id))
      throw const OfflineException('busy');
    void Function()? unlock;
    try {
      final o = store.latest(id);
      if (o == null ||
          !o.ownsFinal ||
          ![
            OfflinePhase.completed,
            OfflinePhase.missing,
            OfflinePhase.deleting,
            OfflinePhase.cleanupRequired,
            OfflinePhase.quarantined,
          ].contains(o.phase))
        throw const OfflineException('notOwned');
      unlock = usage.deleting(o.replicaId);
      await files.path(o.target);
      store.beginDelete(o);
      _notify();
      await _clean(o);
      store.finishDelete(o);
      usage.clearQuarantine(o.replicaId);
      _notify();
    } on OfflineLocationUnavailable {
      throw const OfflineException('storageUnavailable');
    } finally {
      unlock?.call();
      _deleting.remove(id);
      _notify();
    }
  }
}

final class _RetainedPrefix {
  const _RetainedPrefix(this.operation, this.checkpoint, this.bytes);
  final OfflineOperation operation;
  final OfflineResumeCheckpoint checkpoint;
  final int bytes;
}
