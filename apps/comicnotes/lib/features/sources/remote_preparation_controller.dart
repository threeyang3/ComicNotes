import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../covers/cover_cache.dart';
import '../documents/document_capabilities.dart';
import '../editorial/editorial_session.dart' show fillComicSourceMetadata;
import 'source_errors.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// One background inspection at a time. Foreground opens bypass that queue;
/// an already running inspection of the same book is shared, not duplicated.
class RemotePreparationController extends ChangeNotifier {
  RemotePreparationController({
    required this.catalog,
    required this.registry,
    required this.importer,
    required this.openRaw,
    this.openRawCancellable,
    this.openReadyForReading,
    this.readMangaTagMetadata,
    this.openPreview,
    this.usage,
    this.covers,
    this.capabilities = DocumentCapabilities.all,
  }) {
    _subscription = registry.changes.listen((_) => schedule());
    schedule();
  }
  final LibraryCatalog catalog;
  final SourceRegistry registry;
  final AddRemotePublication importer;
  final Future<ComicDocument> Function(DocumentId) openRaw;
  final Future<ComicDocument> Function(
    DocumentId, {
    CancellationToken? cancellation,
  })?
  openRawCancellable;
  final Future<ComicDocument> Function(
    DocumentId, {
    CancellationToken? cancellation,
  })?
  openReadyForReading;
  final Future<ComicDocument?> Function(
    DocumentId, {
    CancellationToken? cancellation,
    required bool readMobiByPage,
  })?
  openPreview;
  final Future<ComicInfo?> Function(
    DocumentId, {
    CancellationToken? cancellation,
  })?
  readMangaTagMetadata;
  final CoverCache? covers;
  final DocumentCapabilities capabilities;
  final ReplicaUsage? usage;

  /// Optional catalog resources use the same foreground lease, but never enter
  /// the cloud-file background inspection or metadata scraping queue.
  bool Function(DocumentId)? isCatalogDocument;
  Future<ComicDocument> Function(DocumentId, CancellationToken?)?
  openCatalogDocument;
  late final StreamSubscription<void> _subscription;
  final _inFlight =
      <
        DocumentId,
        ({DocumentReplicaId source, Future<void> ready, Future<void> done})
      >{};
  final _lifetime = CancellationController();
  bool _disposed = false, _running = false;
  bool _windowHidden = false;
  int _foreground = 0;
  int _readers = 0;
  bool get isReading => _foreground > 0;
  Timer? _timer;

  String status(Document document) {
    final unavailable = capabilities.unavailableReason(document.format);
    if (unavailable != null) return unavailable;
    return !document.needsPreparation
        ? trf('{pageCount} 页', {'pageCount': document.pageCount})
        : _inFlight.containsKey(document.id)
        ? tr('正在解析页数与封面…')
        : document.preparationError != null
        ? tr('解析失败 · 点击重试')
        : tr('等待后台解析 · 可直接打开');
  }

  LibraryEntry? _entry(DocumentId id) => catalog.browseDocument(id);
  // Online documents are allocated with this prefix. It also protects a
  // promoted, unprepared entry during asynchronous startup before its optional
  // service callbacks are attached, without a DB lookup for every old book.
  bool _isCatalogDocument(DocumentId id) =>
      id.value.startsWith('opds-') || isCatalogDocument?.call(id) == true;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void schedule() {
    if (_disposed) return;
    _changed();
    if (_windowHidden) return;
    _timer ??= Timer(Duration.zero, () {
      _timer = null;
      unawaited(_drain());
    });
  }

  void setWindowHidden(bool hidden) {
    if (_disposed || hidden == _windowHidden) return;
    _windowHidden = hidden;
    covers?.setWindowHidden(hidden);
    if (hidden) {
      _timer?.cancel();
      _timer = null;
    } else {
      schedule();
    }
  }

  bool get _canPrepareInBackground =>
      !_disposed && !_windowHidden && _foreground == 0;

  bool _needsBackgroundPreparation(LibraryEntry entry) =>
      !_isCatalogDocument(entry.document.id) &&
      entry.document.format != DocumentFormat.remotePages &&
      capabilities.supports(entry.document.format) &&
      entry.document.needsPreparation &&
      entry.document.preparationError == null &&
      entry.replica != null &&
      registry.contains(entry.replica!.sourceId);

  Future<void> _drain() async {
    if (_running || !_canPrepareInBackground) return;
    _running = true;
    try {
      while (_canPrepareInBackground) {
        // Snapshot IDs once per batch instead of materializing the whole
        // library after each book. The next pass includes arrivals during I/O.
        final pending = {
          for (final entry in catalog.browseEntries)
            if (_needsBackgroundPreparation(entry)) entry.document.id,
        };
        if (pending.isEmpty) break;
        for (final id in pending) {
          if (!_canPrepareInBackground) return;
          // A queued entry may have been prepared, removed or disconnected.
          final current = _entry(id);
          if (current == null || !_needsBackgroundPreparation(current)) {
            continue;
          }
          try {
            await _prepare(id);
          } catch (_) {
            /* Persisted error is presented on the library entry. */
          }
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<ComicDocument?> _prepare(
    DocumentId id, {
    CancellationToken? cancellation,
    DocumentReplica? sourceReplica,
    bool forReading = false,
    bool deferCompanion = false,
  }) async {
    cancellation?.throwIfCancelled();
    final format = _entry(id)?.document.format;
    if (format != null) capabilities.requireSupported(format);
    if (_inFlight[id] case final pending?) {
      // Only the initiating operation controls a shared inspection.
      try {
        final joined = deferCompanion ? pending.ready : pending.done;
        await (cancellation?.wait(joined) ?? joined);
        return null;
      } catch (_) {
        cancellation?.throwIfCancelled();
        // A failure on another replica does not invalidate the chosen one.
        if (sourceReplica == null || pending.source == sourceReplica.id) {
          rethrow;
        }
      }
    }
    final entry = _entry(id);
    if (entry == null || !entry.document.needsPreparation) return null;
    final replica = sourceReplica ?? entry.replica;
    if (replica == null) throw const OfflineException('sourceUnavailable');
    final operation = CancellationController();
    final contentReady = Completer<void>();
    contentReady.future.ignore();
    final stopOnCancel = cancellation?.onCancel(operation.cancel);
    final stopOnDispose = _lifetime.token.onCancel(operation.cancel);
    final pending = _inspect(
      entry,
      replica,
      operation.token,
      forDownload: sourceReplica != null,
      forReading: forReading,
      deferCompanion: deferCompanion,
      onContentReady: contentReady.complete,
    );
    // Other callers may join the preparation, but the initiating reader alone
    // owns its open document. Joiners open their own handle after the commit.
    final done = pending.then<void>(
      (_) {
        if (!contentReady.isCompleted) contentReady.complete();
      },
      onError: (Object error, StackTrace stack) {
        if (!contentReady.isCompleted) contentReady.completeError(error, stack);
        Error.throwWithStackTrace(error, stack);
      },
    );
    done.ignore();
    _inFlight[id] = (
      source: replica.id,
      ready: contentReady.future,
      done: done,
    );
    _changed();
    var handedOff = false;
    try {
      final document = await pending;
      if (document == null) return null;
      // The first requested page can still be a remote read. Keep the
      // preparation token connected until that same reader closes.
      handedOff = true;
      return LeasedDocument(document, () {
        stopOnCancel?.call();
        stopOnDispose();
      });
    } finally {
      if (!handedOff) {
        stopOnCancel?.call();
        stopOnDispose();
      }
      _inFlight.remove(id);
      _changed();
    }
  }

  Future<ComicDocument?> _inspect(
    LibraryEntry entry,
    DocumentReplica replica,
    CancellationToken cancellation, {
    required bool forDownload,
    required bool forReading,
    required bool deferCompanion,
    required VoidCallback onContentReady,
  }) async {
    final id = entry.document.id;
    try {
      if (forDownload &&
          catalog.findRemote(replica.sourceId, replica.locator)?.document.id !=
              id) {
        throw const OfflineException('sourceUnavailable');
      }
      final source = registry.require(replica.sourceId);
      final coverCache = covers;
      final coverGeneration = coverCache?.generation;
      final useRegisteredVersion =
          replica.id == entry.replica?.id &&
          (forDownload || entry.document.preparationError == null);
      final sourceEntry = SourceEntry(
        locator: replica.locator,
        name:
            '${entry.document.title ?? entry.publication.title}.${entry.document.format.name}',
        kind: SourceEntryKind.file,
        // A user retry of an unparsed entry accepts the current remote version.
        // There is no established page identity yet; stat-before/after still
        // protects against a file changing during inspection.
        size: useRegisteredVersion ? entry.document.expectedRemoteSize : null,
        revision: useRegisteredVersion
            ? entry.document.expectedRemoteRevision
            : null,
      );
      final Future<void> Function(Document, Uint8List)? onCoverPrepared =
          coverCache == null
          ? null
          : (document, bytes) => coverCache.storePrepared(
              document,
              bytes,
              expectedGeneration: coverGeneration!,
            );
      final prepareReadableBody =
          openReadyForReading != null &&
          (!forDownload || replica.id == entry.replica?.id);
      if (forReading || prepareReadableBody) {
        final prepared = await importer.prepareForReading(
          binding: SourceBinding(registry, source),
          entry: sourceEntry,
          title: entry.publication.title,
          seriesId: entry.series.id,
          cancellation: cancellation,
          onCoverPrepared: onCoverPrepared,
          usage: usage,
          deferCompanion: forReading ? deferCompanion : prepareReadableBody,
        );
        onContentReady();
        if (forReading) return prepared.document;
        // Background remains bounded by its existing single preparation
        // lane. A foreground join already has a verified catalog entry.
        try {
          await prepared.document.loadComicInfo();
        } on SourceException {
          // Optional metadata cannot turn a committed entry into a failure.
        } finally {
          try {
            await prepared.document.close();
          } catch (_) {}
        }
        return null;
      }
      await importer.execute(
        binding: SourceBinding(registry, source),
        entry: sourceEntry,
        title: entry.publication.title,
        seriesId: entry.series.id,
        cancellation: cancellation,
        onCoverPrepared: onCoverPrepared,
      );
      return null;
    } catch (error) {
      if (!_disposed && !cancellation.isCancelled) {
        catalog.setPreparationError(id, sourceMessage(error));
      }
      rethrow;
    }
  }

  Future<void> prepareForDownload(
    DocumentId id,
    DocumentReplica replica,
    CancellationToken cancellation,
  ) async {
    if (_isCatalogDocument(id)) return;
    await _prepare(id, cancellation: cancellation, sourceReplica: replica);
  }

  /// Prepare only the book whose detail cover is being requested. CoverCache
  /// serializes these requests and promotes them ahead of queued thumbnails;
  /// the same inspection is shared with readers, downloads and background work.
  Future<Document?> prepareForCover(
    DocumentId id, {
    bool retryFailed = false,
  }) async {
    if (_disposed) return null;
    if (_isCatalogDocument(id)) return null;
    final entry = _entry(id);
    if (entry == null || !entry.document.needsPreparation) {
      return entry?.document;
    }
    // Opening a detail page is not an explicit retry of a failed source.
    if (!retryFailed && entry.document.preparationError != null) return null;
    _foreground++;
    _changed();
    try {
      await _prepare(id, cancellation: _lifetime.token);
      return _disposed ? null : _entry(id)?.document;
    } finally {
      _foreground--;
      schedule();
    }
  }

  /// Refill a series' derived thumbnails in the cover lane. Failed initial
  /// inspections are explicitly retried, and existing thumbnails can be reused.
  Future<({int ready, int failed})> repairCovers(
    Iterable<DocumentId> documents,
  ) async {
    final cache = covers;
    if (_disposed || cache == null) return (ready: 0, failed: 0);
    var ready = 0;
    var failed = 0;
    for (final id in documents.toSet()) {
      if (_disposed) break;
      if (_isCatalogDocument(id)) {
        // Online covers are declared by the catalog. Do not open comic bodies
        // through the old archive thumbnail lane, even after promotion.
        failed++;
        continue;
      }
      try {
        final entry = _entry(id);
        final explicitRetry = entry?.document.preparationError != null;
        final document = explicitRetry
            ? await prepareForCover(id, retryFailed: true)
            : entry?.document;
        final file = document == null
            ? null
            : await cache.load(document, priority: CoverPriority.foreground);
        if (file == null) {
          failed++;
        } else {
          ready++;
        }
      } catch (_) {
        failed++;
      }
    }
    return (ready: ready, failed: failed);
  }

  Future<({int updated, int unchanged, int missing, int failed})>
  fillMangaTagMetadata(
    Iterable<DocumentId> documents, {
    CancellationToken? cancellation,
    void Function(int completed)? onProgress,
  }) async {
    final read = readMangaTagMetadata;
    final store = catalog;
    if (read == null || store is! SqliteLibraryCatalog) {
      throw StateError(tr('当前资料库无法补齐 MangaTag 资料。'));
    }
    var updated = 0, unchanged = 0, missing = 0, failed = 0;
    for (final id in documents.toSet()) {
      if (_disposed || cancellation?.isCancelled == true) break;
      if (_isCatalogDocument(id)) {
        missing++;
        onProgress?.call(updated + unchanged + missing + failed);
        continue;
      }
      final operation = CancellationController();
      final stop = _lifetime.token.onCancel(operation.cancel);
      final stopExternal = cancellation?.onCancel(operation.cancel);
      final timer = Timer(const Duration(seconds: 35), operation.cancel);
      try {
        final entry = _entry(id);
        if (entry == null) {
          failed++;
          continue;
        }
        if (entry.document.needsPreparation) {
          // New and deferred imports use the same normal preparation flow.
          await _prepare(id, cancellation: operation.token);
        }
        final fingerprint = _entry(id)?.document.fingerprint;
        if (fingerprint == null) {
          failed++;
          continue;
        }
        final info = await read(id, cancellation: operation.token);
        operation.token.throwIfCancelled();
        if (info == null) {
          missing++;
        } else if (fillComicSourceMetadata(store, id, fingerprint, info)) {
          updated++;
        } else {
          unchanged++;
        }
      } catch (_) {
        failed++;
      } finally {
        timer.cancel();
        stopExternal?.call();
        stop();
        onProgress?.call(updated + unchanged + missing + failed);
      }
    }
    return (
      updated: updated,
      unchanged: unchanged,
      missing: missing,
      failed: failed,
    );
  }

  /// Pause new background work for the entire reader lifetime. An in-flight
  /// background request may finish; it cannot prevent a different book opening.
  Future<ComicDocument> open(
    DocumentId id, {
    CancellationToken? cancellation,
    bool readMobiByPage = false,
    bool deferCompanion = false,
  }) async {
    void check() {
      _lifetime.token.throwIfCancelled();
      cancellation?.throwIfCancelled();
    }

    check();
    final entry = _entry(id);
    if (entry != null) capabilities.requireSupported(entry.document.format);
    _foreground++;
    _readers++;
    covers?.setSourceWorkPaused(true);
    _changed();
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _foreground--;
      _readers--;
      covers?.setSourceWorkPaused(_readers > 0);
      schedule();
    }

    ComicDocument? document;
    try {
      if (_isCatalogDocument(id)) {
        final openCatalog = openCatalogDocument;
        if (openCatalog == null) {
          throw SourceException(
            kind: SourceErrorKind.unavailable,
            message: tr('在线书库尚未就绪，请稍后重新打开。'),
            retryable: true,
          );
        }
        final operation = CancellationController();
        final stopLifetime = _lifetime.token.onCancel(operation.cancel);
        final stopCaller = cancellation?.onCancel(operation.cancel);
        try {
          document = await openCatalog(id, operation.token);
          document = LeasedDocument(document, () {
            stopCaller?.call();
            stopLifetime();
          });
        } catch (_) {
          stopCaller?.call();
          stopLifetime();
          rethrow;
        }
      } else {
        document = await openPreview?.call(
          id,
          cancellation: cancellation,
          readMobiByPage: readMobiByPage,
        );
      }
      check();
      if (document == null) {
        final readReady = deferCompanion || readMobiByPage;
        document = await _prepare(
          id,
          cancellation: cancellation,
          forReading: true,
          deferCompanion: readReady,
        );
        check();
        if (document == null) {
          final cancellable = openRawCancellable;
          document = readReady && openReadyForReading != null
              ? await openReadyForReading!(id, cancellation: cancellation)
              : cancellation != null && cancellable != null
              ? await cancellable(id, cancellation: cancellation)
              : await openRaw(id);
        }
      }
      check();
      return LeasedDocument(document, release);
    } catch (_) {
      // Never abandon an opener that may still return an owned document.
      try {
        await document?.close();
      } catch (_) {}
      release();
      rethrow;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifetime.cancel();
    _subscription.cancel();
    covers?.dispose();
    super.dispose();
  }
}
