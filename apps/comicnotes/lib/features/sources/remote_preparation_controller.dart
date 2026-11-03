import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import '../covers/cover_cache.dart';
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
    this.covers,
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
  final CoverCache? covers;
  late final StreamSubscription<void> _subscription;
  final Map<DocumentId, Future<void>> _inFlight = {};
  final _lifetime = CancellationController();
  bool _disposed = false, _running = false;
  int _foreground = 0;
  bool get isReading => _foreground > 0;
  Timer? _timer;

  String status(Document document) => !document.needsPreparation
      ? '${document.pageCount} 页'
      : _inFlight.containsKey(document.id)
      ? '正在解析页数与封面…'
      : document.preparationError != null
      ? '解析失败 · 点击重试'
      : '等待后台解析 · 可直接打开';

  LibraryEntry? _entry(DocumentId id) =>
      catalog.entries.where((e) => e.document.id == id).firstOrNull;
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void schedule() {
    if (_disposed) return;
    _changed();
    _timer ??= Timer(Duration.zero, () {
      _timer = null;
      unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    if (_disposed || _running || _foreground > 0) return;
    _running = true;
    try {
      while (!_disposed && _foreground == 0) {
        final pending = catalog.entries
            .where(
              (e) =>
                  e.document.needsPreparation &&
                  e.document.preparationError == null &&
                  e.replica != null &&
                  registry.contains(e.replica!.sourceId),
            )
            .firstOrNull;
        if (pending == null) break;
        try {
          await _prepare(pending.document.id);
          if (_foreground == 0 && !_disposed) {
            final prepared = _entry(pending.document.id);
            if (prepared != null && !prepared.document.needsPreparation) {
              await covers?.load(prepared.document);
            }
          }
        } catch (_) {
          /* Persisted error is presented on the library entry. */
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _prepare(
    DocumentId id, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (_inFlight[id] case final pending?) {
      // Only the initiating operation controls a shared inspection.
      await (cancellation?.wait(pending) ?? pending);
      return;
    }
    if (_entry(id)?.document.needsPreparation != true) return;
    final operation = CancellationController();
    final stopOnCancel = cancellation?.onCancel(operation.cancel);
    final stopOnDispose = _lifetime.token.onCancel(operation.cancel);
    final pending = _inspect(id, operation.token);
    _inFlight[id] = pending;
    _changed();
    try {
      await pending;
    } finally {
      stopOnCancel?.call();
      stopOnDispose();
      _inFlight.remove(id);
      _changed();
    }
  }

  Future<void> _inspect(DocumentId id, CancellationToken cancellation) async {
    final entry = _entry(id);
    if (entry == null || !entry.document.needsPreparation) return;
    try {
      final replica = entry.replica!;
      final source = registry.require(replica.sourceId);
      await importer.execute(
        binding: SourceBinding(registry, source),
        entry: SourceEntry(
          locator: replica.locator,
          name:
              '${entry.document.title ?? entry.publication.title}.${entry.document.format.name}',
          kind: SourceEntryKind.file,
          // A user retry of an unparsed entry accepts the current remote version.
          // There is no established page identity yet; stat-before/after still
          // protects against a file changing during inspection.
          size: entry.document.preparationError == null
              ? entry.document.expectedRemoteSize
              : null,
          revision: entry.document.preparationError == null
              ? entry.document.expectedRemoteRevision
              : null,
        ),
        title: entry.publication.title,
        seriesId: entry.series.id,
        cancellation: cancellation,
      );
    } catch (error) {
      if (!_disposed && !cancellation.isCancelled) {
        catalog.setPreparationError(id, sourceMessage(error));
      }
      rethrow;
    }
  }

  /// Pause new background work for the entire reader lifetime. An in-flight
  /// background request may finish; it cannot prevent a different book opening.
  Future<ComicDocument> open(
    DocumentId id, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _foreground++;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _foreground--;
      schedule();
    }

    ComicDocument? document;
    try {
      await _prepare(id, cancellation: cancellation);
      cancellation?.throwIfCancelled();
      final cancellable = openRawCancellable;
      document = cancellation != null && cancellable != null
          ? await cancellable(id, cancellation: cancellation)
          : await openRaw(id);
      cancellation?.throwIfCancelled();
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
