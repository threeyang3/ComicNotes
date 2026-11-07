import '../discovery/comic_discovery.dart';
import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'source_errors.dart';
import '../library/import_title.dart';

class BrowseSourceInfo {
  const BrowseSourceInfo(
    this.id,
    this.name,
    this.root,
    this.status, {
    this.providerLabel,
  });
  final SourceId id;
  final String name, status;
  final String? providerLabel;
  final SourceLocator root;
}

class DirectoryCrumb {
  const DirectoryCrumb(this.name, this.locator);
  final String name;
  final SourceLocator locator;
}

enum DirectoryState { idle, loading, empty, ready, error }

class BatchImportItem {
  const BatchImportItem(this.file, {this.result, this.error});
  final SourceEntry file;
  final RemoteImportResult? result;
  final String? error;
}

class SourcesController extends ChangeNotifier {
  SourcesController({
    required this.registry,
    required this.catalog,
    required this.importer,
    required this.describeSources,
    this.accountChanges,
    this.discovery,
    this.isRestoring,
    this.onRegistered,
    this.deferredImport = false,
  }) {
    _subscription = registry.changes.listen((_) => _changed());
    accountChanges?.addListener(_changed);
  }
  final ComicDiscovery? discovery;
  final SourceRegistry registry;
  final LibraryCatalog catalog;
  final AddRemotePublication importer;
  final VoidCallback? onRegistered;
  final bool deferredImport;
  final List<BrowseSourceInfo> Function() describeSources;
  final Listenable? accountChanges;
  final bool Function()? isRestoring;
  bool get restoring => isRestoring?.call() ?? false;
  late final StreamSubscription<void> _subscription;
  List<BrowseSourceInfo> get sources => describeSources();
  SourceBinding? _binding;
  SourceBinding? get browsingBinding => _binding;
  SourceId? get selected => _binding?.source.id;
  List<DirectoryCrumb> path = const [];
  List<SourceEntry> entries = const [];
  DirectoryState state = DirectoryState.idle;
  String? error;
  String? quarkSearchQuery;
  bool get canSearchQuark => _binding?.source is QuarkStorageSource;
  int _generation = 0;
  bool _alive = true;
  CancellationController? _listing;
  CancellationController? _adding;
  void Function()? _removeSessionListener;
  bool get adding => _adding != null;
  bool scanningFolder = false;
  int batchCompleted = 0, batchTotal = 0;
  String? importingName;

  ImportTitle importTitle(SourceEntry file) =>
      path.length > 1 && quarkSearchQuery == null
      ? ImportTitle.forScan(file.name, path.last.name)
      : ImportTitle.parse(file.name);

  /// Lists a folder tree for review before registering any books.
  Future<List<(SourceEntry, ImportTitle)>?> collectFolder(
    DirectoryCrumb folder,
  ) async {
    final binding = _binding;
    if (binding == null || adding) return null;
    final request = _generation;
    final operation = _adding = CancellationController();
    final pending = Queue<DirectoryCrumb>()..add(folder);
    final directories = {folder.locator};
    final files = <SourceLocator>{};
    final books = <(SourceEntry, ImportTitle)>[];
    scanningFolder = true;
    batchCompleted = 0;
    batchTotal = 0;
    error = null;
    try {
      while (pending.isNotEmpty) {
        final current = pending.removeFirst();
        importingName = current.name;
        _notify();
        final children = await const BrowseDirectory().execute(
          binding,
          current.locator,
          cancellation: operation.token,
        );
        for (final child in children) {
          if (child.kind == SourceEntryKind.directory) {
            if (directories.add(child.locator)) {
              pending.add(DirectoryCrumb(child.name, child.locator));
            }
          } else if (child.kind == SourceEntryKind.file &&
              remoteDocumentFormat(child.name) != null &&
              files.add(child.locator)) {
            books.add((child, ImportTitle.forScan(child.name, current.name)));
          }
        }
      }
      return request == _generation ? books : null;
    } catch (e) {
      if (_alive && request == _generation && !operation.token.isCancelled) {
        error = sourceMessage(e);
      }
      return null;
    } finally {
      if (identical(_adding, operation)) {
        _adding = null;
        scanningFolder = false;
        importingName = null;
      }
      _notify();
    }
  }

  Future<List<BatchImportItem>> addBatch(
    List<SourceEntry> files, {
    SeriesId? seriesId,
    String? newSeriesTitle,
    Map<SourceLocator, ImportTitle> hints = const {},
  }) async {
    final binding = _binding;
    if (binding == null || adding || files.isEmpty) return const [];
    final operation = _adding = CancellationController();
    final results = <BatchImportItem>[];
    var target = seriesId;
    batchCompleted = 0;
    batchTotal = files.length;
    error = null;
    try {
      for (final file in List<SourceEntry>.of(files)) {
        if (operation.token.isCancelled || !_alive) break;
        importingName = file.name;
        _notify();
        try {
          binding.check(operation.token);
          final prior = catalog.findRemote(binding.source.id, file.locator);
          if (prior != null) {
            results.add(
              BatchImportItem(
                file,
                result: RemoteImportResult(prior, created: false),
              ),
            );
            batchCompleted = results.length;
            _notify();
            continue;
          }
          final hint = hints[file.locator] ?? importTitle(file);
          final result =
              await (deferredImport ? importer.register : importer.execute)(
                binding: binding,
                entry: file,
                title: hint.publication,
                originalTitle: ImportTitle.fileStem(file.name),
                volumeNumber: hint.number,
                seriesId: target,
                newSeriesTitle: newSeriesTitle,
                cancellation: operation.token,
              );
          onRegistered?.call();
          // Existing books retain their own series. Only a newly created book
          // establishes the shared target for the remainder of this batch.
          if (result.created) target ??= result.entry.series.id;
          results.add(BatchImportItem(file, result: result));
        } catch (e) {
          if (operation.token.isCancelled) break;
          results.add(BatchImportItem(file, error: sourceMessage(e)));
        }
        if (!identical(_adding, operation)) break;
        batchCompleted = results.length;
        _notify();
      }
    } finally {
      if (identical(_adding, operation)) {
        _adding = null;
        importingName = null;
        batchTotal = 0;
      }
      _notify();
    }
    return results;
  }

  bool available(SourceId id) => registry.contains(id);
  void _notify() {
    if (_alive) notifyListeners();
  }

  void _changed() {
    if (_binding != null) {
      try {
        _binding!.check();
      } catch (_) {
        leave();
        error = '来源已断开或会话已更新，请重新进入。';
        state = DirectoryState.error;
      }
    }
    _notify();
  }

  Future<void> select(BrowseSourceInfo source) async {
    leave();
    if (!available(source.id)) {
      error = source.status;
      state = DirectoryState.error;
      _notify();
      return;
    }
    _binding = SourceBinding(registry, registry.require(source.id));
    final runtime = _binding!.source;
    if (runtime is SessionBoundSource) {
      _removeSessionListener = (runtime as SessionBoundSource)
          .session
          .cancellation
          .onCancel(_changed);
    }
    path = [DirectoryCrumb(source.name, source.root)];
    await refresh();
  }

  Future<void> enter(SourceEntry entry) async {
    if (entry.kind != SourceEntryKind.directory) return;
    quarkSearchQuery = null;
    path = [...path, DirectoryCrumb(entry.name, entry.locator)];
    await refresh();
  }

  Future<void> goTo(int index) async {
    quarkSearchQuery = null;
    path = path.take(index + 1).toList();
    await refresh();
  }

  Future<void> searchQuark(String query) async {
    if (!canSearchQuark || adding) return;
    final value = query.trim();
    if (value.isEmpty && quarkSearchQuery == null) return;
    quarkSearchQuery = value.isEmpty ? null : value;
    await refresh();
  }

  Future<void> refresh() async {
    final binding = _binding;
    if (binding == null || path.isEmpty) return;
    _listing?.cancel();
    _adding?.cancel();
    final request = ++_generation;
    final operation = _listing = CancellationController();
    entries = const [];
    state = DirectoryState.loading;
    error = null;
    _notify();
    try {
      final source = binding.source;
      final query = quarkSearchQuery;
      final result = query != null && source is QuarkStorageSource
          ? (await source.search(
              query,
              cancellation: operation.token,
            )).where((file) => file.kind == SourceEntryKind.file).toList()
          : await const BrowseDirectory().execute(
              binding,
              path.last.locator,
              cancellation: operation.token,
            );
      if (!_alive || request != _generation) return;
      entries = result;
      state = result.isEmpty ? DirectoryState.empty : DirectoryState.ready;
    } catch (e) {
      if (!_alive || request != _generation) return;
      error = sourceMessage(e);
      state = DirectoryState.error;
    }
    if (request == _generation) _listing = null;
    _notify();
  }

  LibraryEntry? existing(SourceEntry entry) =>
      selected == null ? null : catalog.findRemote(selected!, entry.locator);

  Future<RemoteImportResult?> add(
    SourceEntry entry, {
    required String title,
    SeriesId? seriesId,
    String? newSeriesTitle,
  }) async {
    final binding = _binding;
    if (binding == null || adding) return null;
    final request = _generation;
    final operation = _adding = CancellationController();
    error = null;
    _notify();
    try {
      final result =
          await (deferredImport ? importer.register : importer.execute)(
            binding: binding,
            entry: entry,
            title: title,
            originalTitle: ImportTitle.fileStem(entry.name),
            volumeNumber: ImportTitle.parse(title).number,
            seriesId: seriesId,
            newSeriesTitle: newSeriesTitle,
            cancellation: operation.token,
          );
      onRegistered?.call();
      // A committed result is returned even after departure. The view separately
      // checks its own navigation generation; it must not imply a rollback.
      return result;
    } catch (e) {
      if (_alive && request == _generation) error = sourceMessage(e);
      return null;
    } finally {
      if (identical(_adding, operation)) _adding = null;
      _notify();
    }
  }

  void cancelAdd() {
    _adding?.cancel();
  }

  void leave({bool notify = false}) {
    ++_generation;
    _listing?.cancel();
    _listing = null;
    _adding?.cancel();
    _adding = null;
    scanningFolder = false;
    importingName = null;
    batchTotal = 0;
    _removeSessionListener?.call();
    _removeSessionListener = null;
    _binding = null;
    path = const [];
    quarkSearchQuery = null;
    entries = const [];
    state = DirectoryState.idle;
    error = null;
    if (notify) _notify();
  }

  @override
  void dispose() {
    _alive = false;
    leave();
    _subscription.cancel();
    accountChanges?.removeListener(_changed);
    discovery?.dispose();
    super.dispose();
  }
}
