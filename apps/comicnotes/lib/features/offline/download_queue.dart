import 'dart:async';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicDocumentFingerprintMismatch;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import 'download_queue_store.dart';

export 'download_queue_store.dart' show DownloadQueueItem, DownloadQueueState;

enum DownloadEnqueueResult {
  added,
  alreadyLocal,
  alreadyQueued,
  needsSource,
  missingDocument,
}

/// Holds download intent. OfflineCoordinator owns transfer, validation and
/// publication, and remains the authority on the file and its local replica.
class DownloadQueue extends ChangeNotifier {
  DownloadQueue({
    required this.store,
    required this.offline,
    required this.readingActivity,
    required this.isReading,
    required this.inspect,
    this.accountActivity,
    this.accountsRestoring,
    this.sourceNeedsReauthorization,
  }) {
    readingActivity.addListener(_activityChanged);
    accountActivity?.addListener(_activityChanged);
    _sourceChanges = offline.registry.changes.listen((_) => _sourceChanged());
    _offlineChanges = offline.changes.listen((_) => _offlineChanged());
  }

  final DownloadQueueStore store;
  final OfflineCoordinator offline;
  final Listenable readingActivity;
  final bool Function() isReading;
  final Future<void> Function(DocumentId, DocumentReplica, CancellationToken)
  inspect;
  final Listenable? accountActivity;
  final bool Function()? accountsRestoring;
  final bool Function(SourceId)? sourceNeedsReauthorization;
  late final StreamSubscription<void> _sourceChanges, _offlineChanges;
  final _items = <DocumentId, DownloadQueueItem>{};
  final _removing = <DocumentId>{};
  _DownloadAttempt? _attempt;
  bool _running = false, _scheduled = false, _draining = false;
  bool _disposed = false;
  String? _problem;

  bool get running => _running;
  String? get problem => _problem;
  bool get blockedByReading => running && isReading() && _hasWaiting;
  bool get blockedByAccounts =>
      running &&
      accountsRestoring?.call() == true &&
      _items.values.any(
        (item) =>
            item.state == DownloadQueueState.waiting &&
            item.sourceId != null &&
            !offline.registry.contains(item.sourceId!),
      );

  bool get _hasWaiting =>
      _items.values.any((item) => item.state == DownloadQueueState.waiting);

  List<DownloadQueueItem> get items =>
      _items.values.toList()..sort((a, b) => a.position.compareTo(b.position));

  DownloadQueueItem? itemFor(DocumentId id) => _items[id];
  bool isRemoving(DocumentId id) => _removing.contains(id);
  DownloadQueueItem? get active {
    final item = _items[_attempt?.id];
    return item?.state == DownloadQueueState.active ? item : null;
  }

  bool _hasLocal(DocumentId id) => offline.replicas
      .replicasForDocument(id)
      .any(
        (replica) =>
            replica.kind != DocumentReplicaKind.remote &&
            replica.availability == DocumentAvailability.available,
      );

  bool _published(OfflineStatus? status) =>
      status != null &&
      status.phase == OfflinePhase.completed &&
      status.ownsFinal &&
      offline.replicas
          .replicasForDocument(status.documentId)
          .any(
            (replica) =>
                replica.id == status.replicaId &&
                replica.kind == DocumentReplicaKind.managedLocal &&
                replica.availability == DocumentAvailability.available,
          );

  String? _protectedArtifact(OfflineStatus? status) => switch (status?.phase) {
    OfflinePhase.cleanupRequired || OfflinePhase.deleting => 'cleanupRequired',
    OfflinePhase.quarantined => 'quarantined',
    _ => null,
  };

  DocumentReplica? _candidate(DocumentId id, DocumentReplicaId? requested) {
    final candidates = offline.remoteCandidates(id);
    return requested == null
        ? (candidates.length == 1 ? candidates.single : null)
        : candidates.where((r) => r.id == requested).firstOrNull;
  }

  String _sourceProblem(DocumentId id, DocumentReplicaId? requested) =>
      requested == null && offline.remoteCandidates(id).length > 1
      ? 'chooseSource'
      : 'sourceUnavailable';

  String _unavailableSourceReason(SourceId id) =>
      !offline.registry.contains(id) &&
          sourceNeedsReauthorization?.call(id) == true
      ? 'authRequired'
      : 'sourceUnavailable';

  void _storageFailed() {
    _running = false;
    _problem = 'queueStorage';
    notifyListeners();
  }

  bool _persist(
    List<DownloadQueueItem> changed, {
    List<DocumentId> remove = const [],
  }) {
    if (_disposed) return false;
    try {
      store.save(changed, remove: remove);
    } catch (_) {
      _storageFailed();
      return false;
    }
    for (final id in remove) {
      _items.remove(id);
    }
    for (final item in changed) {
      _items[item.documentId] = item;
    }
    notifyListeners();
    return true;
  }

  /// Called after the coordinator has reconciled filesystem operations.
  /// Dispatch always starts disabled, even after a clean shutdown.
  void recover() {
    if (_disposed || _attempt != null) return;
    _running = false;
    _problem = null;
    List<DownloadQueueItem> saved;
    try {
      saved = store.load();
    } catch (_) {
      _storageFailed();
      return;
    }
    _items
      ..clear()
      ..addEntries(saved.map((item) => MapEntry(item.documentId, item)));
    final reconciled = <DownloadQueueItem>[];
    for (final item in saved.where((item) => !item.finished)) {
      final id = item.documentId;
      final status = offline.status(id);
      final artifact = _protectedArtifact(status);
      if (_published(status)) {
        reconciled.add(
          item.change(DownloadQueueState.completed, operationId: status!.id),
        );
      } else if (artifact != null) {
        reconciled.add(
          item.change(
            DownloadQueueState.needsAttention,
            reason: artifact,
            operationId: status?.id,
          ),
        );
      } else if (_hasLocal(id)) {
        reconciled.add(
          item.change(DownloadQueueState.completed, reason: 'alreadyLocal'),
        );
      } else if (item.state == DownloadQueueState.active) {
        if (item.reason == 'cancelRequested') {
          reconciled.add(
            item.change(
              DownloadQueueState.cancelled,
              operationId: item.operationId,
            ),
          );
        } else if (status != null &&
            status.id == item.operationId &&
            status.phase == OfflinePhase.failed) {
          reconciled.add(
            item.change(
              DownloadQueueState.needsAttention,
              reason: status.error ?? 'ioOrValidation',
              operationId: status.id,
            ),
          );
        } else {
          reconciled.add(
            item.change(
              DownloadQueueState.waiting,
              reason: 'interrupted',
              operationId: item.operationId,
            ),
          );
        }
      }
    }
    if (reconciled.isEmpty) {
      notifyListeners();
    } else {
      _persist(reconciled);
    }
  }

  DownloadEnqueueResult enqueue(
    DocumentId id, {
    DocumentReplicaId? sourceReplica,
  }) {
    if (offline.documents.documentById(id) == null) {
      return DownloadEnqueueResult.missingDocument;
    }
    if (_hasLocal(id)) return DownloadEnqueueResult.alreadyLocal;
    if (_items[id]?.finished == false) {
      return DownloadEnqueueResult.alreadyQueued;
    }
    final source = _candidate(id, sourceReplica);
    final item = DownloadQueueItem(
      documentId: id,
      position: items.isEmpty ? 0 : items.last.position + 1,
      sourceReplicaId: source?.id ?? sourceReplica,
      sourceId: source?.sourceId,
      state: source == null
          ? DownloadQueueState.needsAttention
          : DownloadQueueState.waiting,
      reason: source == null ? _sourceProblem(id, sourceReplica) : null,
    );
    if (!_persist([item])) throw const OfflineException('queueStorage');
    _schedule();
    return source == null
        ? DownloadEnqueueResult.needsSource
        : DownloadEnqueueResult.added;
  }

  void start() {
    if (_disposed || _running) return;
    if (_problem == 'queueStorage') {
      recover();
      if (_problem == 'queueStorage') return;
    }
    _problem = null;
    _running = true;
    _activityChanged();
  }

  void stop() {
    if (!_running) return;
    _running = false;
    notifyListeners();
  }

  void move(DocumentId id, int offset) {
    if (_removing.contains(id)) return;
    if (offset != -1 && offset != 1) return;
    final waiting = items
        .where((item) => item.state == DownloadQueueState.waiting)
        .toList();
    final from = waiting.indexWhere((item) => item.documentId == id);
    final to = from + offset;
    if (from == -1 || to < 0 || to >= waiting.length) return;
    final a = waiting[from], b = waiting[to];
    _persist([
      a.change(
        a.state,
        reason: a.reason,
        operationId: a.operationId,
        position: b.position,
      ),
      b.change(
        b.state,
        reason: b.reason,
        operationId: b.operationId,
        position: a.position,
      ),
    ]);
  }

  Future<void> remove(DocumentId id) async {
    if (_disposed) return;
    final item = _items[id];
    if (item == null || !item.canRemove || !_removing.add(id)) return;
    notifyListeners();
    try {
      final operation = offline.store.latest(id);
      if (operation?.ownsStage == true && !operation!.ownsFinal) {
        await offline.discardPartial(id);
      }
      _persist([], remove: [id]);
    } catch (error) {
      _persist([
        item.change(
          DownloadQueueState.needsAttention,
          reason: _errorCode(error),
          operationId: item.operationId,
        ),
      ]);
    } finally {
      _removing.remove(id);
      if (!_disposed) notifyListeners();
      _schedule();
    }
  }

  void cancelCurrent() {
    final attempt = _attempt;
    final item = active;
    if (attempt == null ||
        item?.state != DownloadQueueState.active ||
        attempt.cancelledByUser) {
      return;
    }
    attempt.cancelledByUser = true;
    _persist([
      item!.change(
        DownloadQueueState.active,
        reason: 'cancelRequested',
        operationId: item.operationId,
      ),
    ]);
    try {
      attempt.cancel();
    } catch (_) {
      _storageFailed();
    }
  }

  void retry(DocumentId id, {DocumentReplicaId? sourceReplica}) {
    if (_removing.contains(id)) return;
    final item = _items[id];
    if (item == null || !item.canRetry) return;
    final status = offline.status(id);
    final artifact = _protectedArtifact(status);
    if (artifact != null) {
      _persist([
        item.change(
          DownloadQueueState.needsAttention,
          reason: artifact,
          operationId: status?.id,
        ),
      ]);
      return;
    }
    if (_hasLocal(id)) {
      _persist([
        item.change(DownloadQueueState.completed, reason: 'alreadyLocal'),
      ]);
      return;
    }
    final source = _candidate(id, sourceReplica ?? item.sourceReplicaId);
    if (source == null ||
        (sourceReplica == null &&
            item.sourceId != null &&
            source.sourceId != item.sourceId)) {
      _persist([
        item.change(
          DownloadQueueState.needsAttention,
          reason: _sourceProblem(id, sourceReplica ?? item.sourceReplicaId),
        ),
      ]);
      return;
    }
    _persist([item.change(DownloadQueueState.waiting, source: source)]);
    _schedule();
  }

  /// Display estimate using only queue/account state. Transfer progress also
  /// rebuilds hidden panels, so this must not load document page indexes or scan
  /// replicas. The explicit retry validates current files and sources again.
  int get recoverableCount => _items.values.where(_canRetryNetwork).length;

  bool _canRetryNetwork(DownloadQueueItem item) =>
      !_disposed &&
      !_removing.contains(item.documentId) &&
      accountsRestoring?.call() != true &&
      item.state == DownloadQueueState.needsAttention &&
      const {
        'timeout',
        'offline',
        'sourceRevoked',
        'sourceUnavailable',
        'unauthorized',
        'authRequired',
      }.contains(item.reason) &&
      item.sourceReplicaId != null &&
      item.sourceId != null &&
      offline.registry.contains(item.sourceId!) &&
      sourceNeedsReauthorization?.call(item.sourceId!) != true;

  DocumentReplica? _recoverableSource(DownloadQueueItem item) {
    if (!_canRetryNetwork(item) ||
        offline.documents.documentById(item.documentId) == null ||
        _hasLocal(item.documentId) ||
        _protectedArtifact(offline.status(item.documentId)) != null) {
      return null;
    }
    final source = _candidate(item.documentId, item.sourceReplicaId);
    return source?.sourceId == item.sourceId ? source : null;
  }

  /// Explicitly requeues recoverable network failures in one durable write.
  /// The caller decides whether to start a stopped queue. Eligibility is checked
  /// again here because an account may have disconnected since the UI built.
  int retryRecoverable() {
    final changed = <DownloadQueueItem>[
      for (final item in items)
        if (_recoverableSource(item) case final source?)
          item.change(DownloadQueueState.waiting, source: source),
    ];
    if (changed.isEmpty || !_persist(changed)) return 0;
    _schedule();
    return changed.length;
  }

  void clearFinished() => _persist(
    [],
    remove: [
      for (final item in _items.values)
        if (item.finished) item.documentId,
    ],
  );

  void _activityChanged() {
    if (_disposed) return;
    notifyListeners();
    _schedule();
  }

  void _sourceChanged() {
    final attempt = _attempt;
    if (attempt != null && !attempt.sourceRevoked) {
      try {
        attempt.binding.check();
      } catch (_) {
        attempt.sourceRevoked = true;
        try {
          attempt.cancel();
        } catch (_) {
          _storageFailed();
        }
      }
    }
    _activityChanged();
  }

  void _offlineChanged() {
    final attempt = _attempt;
    final item = active;
    if (attempt != null &&
        attempt.transferring &&
        item != null &&
        item.operationId == null) {
      try {
        final status = offline.status(attempt.id);
        if (status != null &&
            (status.id != attempt.previousOperationId || !status.terminal)) {
          _persist([
            item.change(
              DownloadQueueState.active,
              reason: item.reason,
              operationId: status.id,
            ),
          ]);
        }
      } catch (_) {
        _storageFailed();
      }
    }
    _activityChanged();
  }

  void _schedule() {
    if (_disposed || !_running || _scheduled || _draining) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    if (_disposed || _draining) return;
    _draining = true;
    try {
      while (!_disposed && _running && !isReading() && offline.active == null) {
        final next = _next();
        if (next == null || !_running) return;
        await _execute(next.item, next.source);
      }
    } catch (_) {
      _draining = false;
      if (!_disposed) _storageFailed();
    } finally {
      _draining = false;
    }
  }

  ({DownloadQueueItem item, DocumentReplica source})? _next() {
    final slowSources = {
      for (final item in _items.values)
        if (item.state == DownloadQueueState.needsAttention &&
            item.reason == 'timeout')
          item.sourceId,
    };
    for (final item in items) {
      if (!_running || isReading()) return null;
      if (_removing.contains(item.documentId)) continue;
      if (item.state != DownloadQueueState.waiting) continue;
      final id = item.documentId;
      if (offline.documents.documentById(id) == null) {
        _persist([
          item.change(
            DownloadQueueState.needsAttention,
            reason: 'missingDocument',
          ),
        ]);
        continue;
      }
      final status = offline.status(id);
      final artifact = _protectedArtifact(status);
      if (artifact != null) {
        _persist([
          item.change(
            DownloadQueueState.needsAttention,
            reason: artifact,
            operationId: status?.id,
          ),
        ]);
        continue;
      }
      if (_hasLocal(id)) {
        final published = _published(status);
        _persist([
          item.change(
            DownloadQueueState.completed,
            reason: published ? null : 'alreadyLocal',
            operationId: published ? status!.id : null,
          ),
        ]);
        continue;
      }
      final selected = item.sourceReplicaId;
      final source = selected == null ? null : _candidate(id, selected);
      if (source == null || source.sourceId != item.sourceId) {
        _persist([
          item.change(
            DownloadQueueState.needsAttention,
            reason: 'sourceUnavailable',
          ),
        ]);
        continue;
      }
      if (!offline.registry.contains(source.sourceId)) {
        final reason = accountsRestoring?.call() == true
            ? 'sourceRestoring'
            : _unavailableSourceReason(source.sourceId);
        if (item.reason != reason) {
          _persist([item.change(DownloadQueueState.waiting, reason: reason)]);
        }
        continue;
      }
      if (slowSources.contains(source.sourceId)) continue;
      return (item: item, source: source);
    }
    return null;
  }

  Future<void> _execute(DownloadQueueItem item, DocumentReplica source) async {
    final id = item.documentId;
    final binding = SourceBinding(
      offline.registry,
      offline.registry.require(source.sourceId),
    );
    final attempt = _attempt = _DownloadAttempt(
      id,
      binding,
      offline.status(id)?.id,
      ({bool retainCheckpoint = false}) =>
          offline.cancel(id, retainCheckpoint: retainCheckpoint),
    );
    if (!_persist([item.change(DownloadQueueState.active)])) {
      _attempt = null;
      return;
    }
    final provider = binding.source;
    final unregister = provider is SessionBoundSource
        ? (provider as SessionBoundSource).session.cancellation.onCancel(() {
            attempt.sourceRevoked = true;
            try {
              attempt.cancel();
            } catch (_) {
              _storageFailed();
            }
          })
        : null;
    try {
      binding.check(attempt.cancellation.token);
      final wholeFileDownload = provider is DownloadStorageSource;
      if (!wholeFileDownload && !provider.capabilities.randomAccess) {
        throw const OfflineException('unsupported');
      }
      final document = offline.documents.documentById(id)!;
      if (!(wholeFileDownload && document.needsPreparation) &&
          (document.needsPreparation ||
              document.fingerprint == null ||
              document.pages.length != document.pageCount)) {
        await inspect(id, source, attempt.cancellation.token);
      }
      binding.check(attempt.cancellation.token);
      final selected = _candidate(id, source.id);
      if (selected == null ||
          selected.sourceId != source.sourceId ||
          selected.locator != source.locator) {
        throw const OfflineException('sourceUnavailable');
      }
      if (isReading()) {
        _persist([item.change(DownloadQueueState.waiting)]);
        return;
      }
      attempt.transferring = true;
      final result = await offline.download(id, sourceReplica: source.id);
      if (_disposed) return;
      _finish(result.phase, result.error, result.id);
    } catch (error) {
      if (_disposed) return;
      _finish(null, _errorCode(error), active?.operationId);
    } finally {
      unregister?.call();
      _attempt = null;
      if (!_disposed) notifyListeners();
    }
  }

  void _finish(OfflinePhase? phase, String? error, String? operationId) {
    final item = active!;
    final attempt = _attempt!;
    final status = offline.status(item.documentId);
    var state = DownloadQueueState.needsAttention;
    final artifact = _protectedArtifact(status);
    String? reason;
    if (phase == OfflinePhase.completed &&
        status?.id == operationId &&
        _published(status)) {
      state = DownloadQueueState.completed;
    } else if (artifact != null) {
      reason = artifact;
    } else if (attempt.cancelledByUser) {
      state = DownloadQueueState.cancelled;
    } else if (attempt.sourceRevoked ||
        phase == OfflinePhase.cancelled ||
        error == 'cancelled') {
      reason = _unavailableSourceReason(attempt.binding.source.id);
    } else if (error == 'alreadyLocal' && _hasLocal(item.documentId)) {
      state = DownloadQueueState.completed;
      reason = 'alreadyLocal';
    } else {
      reason = error ?? 'ioOrValidation';
    }
    if (const {'offline', 'diskFull', 'permissionDenied'}.contains(error)) {
      _running = false;
      _problem = error;
    }
    _persist([item.change(state, reason: reason, operationId: operationId)]);
  }

  static String _errorCode(Object error) => switch (error) {
    OfflineException(:final code) => code,
    RemoteImportException(:final code) => code,
    ComicDocumentFingerprintMismatch() => 'versionChanged',
    SourceException(:final kind) => kind.name,
    FileSystemException(osError: OSError(errorCode: 28)) => 'diskFull',
    FileSystemException(osError: OSError(errorCode: 1 || 13)) =>
      'permissionDenied',
    _ => 'ioOrValidation',
  };

  @override
  void dispose() {
    _disposed = true;
    _running = false;
    readingActivity.removeListener(_activityChanged);
    accountActivity?.removeListener(_activityChanged);
    unawaited(_sourceChanges.cancel());
    unawaited(_offlineChanges.cancel());
    try {
      _attempt?.cancel(retainCheckpoint: true);
    } catch (_) {
      // The coordinator still cancels in finally and reconciles its owned
      // artifacts. There is no live panel after disposal to report this error.
      _problem = 'queueStorage';
    }
    super.dispose();
  }
}

class _DownloadAttempt {
  _DownloadAttempt(
    this.id,
    this.binding,
    this.previousOperationId,
    this.cancelDownload,
  );

  final DocumentId id;
  final SourceBinding binding;
  final String? previousOperationId;
  final void Function({bool retainCheckpoint}) cancelDownload;
  final cancellation = CancellationController();
  bool transferring = false, cancelledByUser = false, sourceRevoked = false;

  void cancel({bool retainCheckpoint = false}) {
    cancellation.cancel();
    if (transferring) cancelDownload(retainCheckpoint: retainCheckpoint);
  }
}
