import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../covers/cover_cache.dart';
import '../documents/document_capabilities.dart';
import 'source_errors.dart';

/// One background inspection at a time. Foreground opens bypass that queue;
/// an already running inspection of the same book is shared, not duplicated.
class RemotePreparationController extends ChangeNotifier {
  RemotePreparationController({
    required this.catalog,
    required this.registry,
    required this.importer,
    required this.openRaw,
    this.openRawCancellable,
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
  final Future<ComicDocument?> Function(
    DocumentId, {
    CancellationToken? cancellation,
    required bool readMobiByPage,
  })?
  openPreview;
  final CoverCache? covers;
  final DocumentCapabilities capabilities;
  final ReplicaUsage? usage;
  late final StreamSubscription<void> _subscription;
  final Map<DocumentId, ({DocumentReplicaId source, Future<void> done})>
  _inFlight = {};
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
        ? '${document.pageCount} 页'
        : _inFlight.containsKey(document.id)
        ? '正在解析页数与封面…'
        : document.preparationError != null
        ? '解析失败 · 点击重试'
        : '等待后台解析 · 可直接打开';
  }

  LibraryEntry? _entry(DocumentId id) => catalog.browseDocument(id);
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
  }) async {
    cancellation?.throwIfCancelled();
    final format = _entry(id)?.document.format;
    if (format != null) capabilities.requireSupported(format);
    if (_inFlight[id] case final pending?) {
      // Only the initiating operation controls a shared inspection.
      try {
        await (cancellation?.wait(pending.done) ?? pending.done);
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
    final stopOnCancel = cancellation?.onCancel(operation.cancel);
    final stopOnDispose = _lifetime.token.onCancel(operation.cancel);
    final pending = _inspect(
      entry,
      replica,
      operation.token,
      forDownload: sourceReplica != null,
      forReading: forReading,
    );
    // Other callers may join the preparation, but the initiating reader alone
    // owns its open document. Joiners open their own handle after the commit.
    final done = pending.then<void>((_) {});
    done.ignore();
    _inFlight[id] = (source: replica.id, done: done);
    _changed();
    try {
      return await pending;
    } finally {
      stopOnCancel?.call();
      stopOnDispose();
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
      if (forReading) {
        final prepared = await importer.prepareForReading(
          binding: SourceBinding(registry, source),
          entry: sourceEntry,
          title: entry.publication.title,
          seriesId: entry.series.id,
          cancellation: cancellation,
          onCoverPrepared: onCoverPrepared,
          usage: usage,
        );
        return prepared.document;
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
    await _prepare(id, cancellation: cancellation, sourceReplica: replica);
  }

  /// Prepare only the book whose detail cover is being requested. CoverCache
  /// serializes these requests and promotes them ahead of queued thumbnails;
  /// the same inspection is shared with readers, downloads and background work.
  Future<Document?> prepareForCover(DocumentId id) async {
    if (_disposed) return null;
    final entry = _entry(id);
    if (entry == null || !entry.document.needsPreparation) {
      return entry?.document;
    }
    // Opening a detail page is not an explicit retry of a failed source.
    if (entry.document.preparationError != null) return null;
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

  /// Pause new background work for the entire reader lifetime. An in-flight
  /// background request may finish; it cannot prevent a different book opening.
  Future<ComicDocument> open(
    DocumentId id, {
    CancellationToken? cancellation,
    bool readMobiByPage = false,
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
      document = await openPreview?.call(
        id,
        cancellation: cancellation,
        readMobiByPage: readMobiByPage,
      );
      check();
      if (document == null) {
        document = await _prepare(
          id,
          cancellation: cancellation,
          forReading: true,
        );
        check();
        if (document == null) {
          final cancellable = openRawCancellable;
          document = cancellation != null && cancellable != null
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
