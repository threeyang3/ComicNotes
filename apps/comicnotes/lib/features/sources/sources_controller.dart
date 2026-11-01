import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'source_errors.dart';

class BrowseSourceInfo {
  const BrowseSourceInfo(this.id, this.name, this.root, this.status);
  final SourceId id;
  final String name, status;
  final SourceLocator root;
}

class DirectoryCrumb {
  const DirectoryCrumb(this.name, this.locator);
  final String name;
  final SourceLocator locator;
}

enum DirectoryState { idle, loading, empty, ready, error }

class SourcesController extends ChangeNotifier {
  SourcesController({
    required this.registry,
    required this.catalog,
    required this.importer,
    required this.describeSources,
    this.accountChanges,
    this.isRestoring,
  }) {
    _subscription = registry.changes.listen((_) => _changed());
    accountChanges?.addListener(_changed);
  }
  final SourceRegistry registry;
  final LibraryCatalog catalog;
  final AddRemotePublication importer;
  final List<BrowseSourceInfo> Function() describeSources;
  final Listenable? accountChanges;
  final bool Function()? isRestoring;
  bool get restoring => isRestoring?.call() ?? false;
  late final StreamSubscription<void> _subscription;
  List<BrowseSourceInfo> get sources => describeSources();
  SourceBinding? _binding;
  SourceId? get selected => _binding?.source.id;
  List<DirectoryCrumb> path = const [];
  List<SourceEntry> entries = const [];
  DirectoryState state = DirectoryState.idle;
  String? error;
  int _generation = 0;
  bool _alive = true;
  CancellationController? _listing;
  CancellationController? _adding;
  void Function()? _removeSessionListener;
  bool get adding => _adding != null;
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
    path = [...path, DirectoryCrumb(entry.name, entry.locator)];
    await refresh();
  }

  Future<void> goTo(int index) async {
    path = path.take(index + 1).toList();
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
      final result = await const BrowseDirectory().execute(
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
      final result = await importer.execute(
        binding: binding,
        entry: entry,
        title: title,
        seriesId: seriesId,
        newSeriesTitle: newSeriesTitle,
        cancellation: operation.token,
      );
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

  void leave() {
    ++_generation;
    _listing?.cancel();
    _listing = null;
    _adding?.cancel();
    _adding = null;
    _removeSessionListener?.call();
    _removeSessionListener = null;
    _binding = null;
    path = const [];
    entries = const [];
    state = DirectoryState.idle;
  }

  @override
  void dispose() {
    _alive = false;
    leave();
    _subscription.cancel();
    accountChanges?.removeListener(_changed);
    super.dispose();
  }
}
