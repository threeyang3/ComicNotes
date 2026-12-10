import '../discovery/comic_discovery.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicDocument;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'source_errors.dart';
import '../library/import_title.dart';
import '../folders/folder_settings.dart';
import '../reader/reader_preferences_store.dart';
import 'remote_import_titles.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class BrowseSourceInfo {
  const BrowseSourceInfo(
    this.id,
    this.name,
    this.root,
    this.status, {
    this.providerId,
    this.providerLabel,
    this.accountName,
    this.accountId,
    this.authProfileId,
    this.disconnected = false,
    this.connectionNeedsAttention = false,
    this.requiresReauthorization = false,
  });
  final SourceId id;
  final String name, status;
  final String? providerId,
      providerLabel,
      accountName,
      accountId,
      authProfileId;
  final bool disconnected, connectionNeedsAttention, requiresReauthorization;
  final SourceLocator root;
}

class DirectoryCrumb {
  const DirectoryCrumb(this.name, this.locator, {this.providerPath});
  final String name;
  final SourceLocator locator;
  final String? providerPath;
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
  SourceId? _selected;
  SourceId? get selected => _selected;
  List<DirectoryCrumb> path = const [];
  List<SourceEntry> entries = const [];
  DirectoryState state = DirectoryState.idle;
  String? error;
  bool _directoryNeedsAuthorization = false;
  bool get directoryNeedsAuthorization => _directoryNeedsAuthorization;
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
  final _fileFolders = <SourceLocator, FolderLocation>{};
  final _collectedTitles = <SourceLocator, ImportTitle>{};

  /// The browser view supplies its app's store; a settings-only picker may omit it.
  ReaderPreferencesStore? folderPreferences;

  FolderLocation? _folderLocation(List<DirectoryCrumb> trail) {
    final source = sources.where((row) => row.id == selected).firstOrNull;
    final provider = source?.providerId;
    final account = source?.accountId;
    if (trail.isEmpty || provider == null || account == null) return null;
    return FolderLocation.remote(
      provider: provider,
      accountId: account,
      locator: trail.last.locator.value,
      ancestorLocators: trail
          .take(trail.length - 1)
          .map((part) => part.locator.value),
      displayPath: trail.map((part) => part.name).join(' / '),
      sourceScope: provider == 'webdav' || provider == 'nutstore'
          ? source?.authProfileId ?? 'source:${source!.id.value}'
          : '',
    );
  }

  FolderLocation? get currentFolder =>
      quarkSearchQuery == null ? _folderLocation(path) : null;

  FolderLocation? folderForFile(SourceEntry file) =>
      _fileFolders[file.locator] ??
      (quarkSearchQuery == null &&
              entries.any((item) => item.locator == file.locator)
          ? currentFolder
          : null);

  void _rememberFolders(
    ReaderPreferencesStore? preferences,
    Map<String, FolderLocation> folders,
  ) {
    if (preferences == null || folders.isEmpty) return;
    try {
      preferences.rememberDocumentFolders(folders);
    } on FileSystemException {
      // The comic is already committed. A preference write must not turn a
      // successful import into a failed item which users retry or duplicate.
      error = tr('漫画已加入书库，但本机文件夹设置未能保存。请检查可用空间后重试。');
    }
  }

  /// Backfills books imported before folder settings existed. Directory
  /// listings prove their parent; neither display names nor opaque ID prefixes
  /// are used to infer a hierarchy. Summary lookup avoids loading page tables.
  void rememberExistingFolderSettings(ReaderPreferencesStore preferences) {
    final source = selected;
    final folder = currentFolder;
    if (source == null || folder == null) return;
    // The listing establishes parent identity even without a folder preset.
    // Moving a book out of a configured directory must clear its old inheritance.
    final locations = <String, FolderLocation>{};
    for (final file in entries.where(
      (item) => item.kind == SourceEntryKind.file,
    )) {
      final entry = catalog is SqliteLibraryCatalog
          ? (catalog as SqliteLibraryCatalog).findRemoteSummary(
              source,
              file.locator,
            )
          : catalog.findRemote(source, file.locator);
      if (entry != null) locations[entry.document.id.value] = folder;
    }
    _rememberFolders(preferences, locations);
  }

  Iterable<String> _directoryNames(List<DirectoryCrumb> trail) sync* {
    // The first crumb is the configured source's display alias.
    for (final crumb in trail.skip(1).toList().reversed) {
      final providerNames = providerDirectoryNames(
        crumb.providerPath,
        entryName: crumb.name,
      );
      if (providerNames.isNotEmpty) {
        yield* providerNames;
        return;
      }
      yield crumb.name;
    }
  }

  ImportTitle importTitle(SourceEntry file) =>
      _collectedTitles[file.locator] ??
      remoteImportTitle(
        file,
        quarkSearchQuery == null ? _directoryNames(path) : const [],
      );

  /// Lists a folder tree for review before registering any books.
  Future<List<(SourceEntry, ImportTitle)>?> collectFolder(
    DirectoryCrumb folder,
  ) async {
    final binding = _binding;
    if (binding == null || adding) return null;
    final request = _generation;
    final operation = _adding = CancellationController();
    final folderEntry = entries
        .where((entry) => entry.locator == folder.locator)
        .firstOrNull;
    final initialTrail = path.lastOrNull?.locator == folder.locator
        ? List<DirectoryCrumb>.of(path)
        : [
            ...path,
            DirectoryCrumb(
              folder.name,
              folder.locator,
              providerPath: folder.providerPath ?? folderEntry?.path,
            ),
          ];
    final pending = Queue<List<DirectoryCrumb>>()..add(initialTrail);
    final directories = {folder.locator};
    final files = <SourceLocator>{};
    final books = <(SourceEntry, ImportTitle)>[];
    scanningFolder = true;
    batchCompleted = 0;
    batchTotal = 0;
    error = null;
    try {
      while (pending.isNotEmpty) {
        final trail = pending.removeFirst();
        final current = trail.last;
        final location = _folderLocation(trail);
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
              pending.add([
                ...trail,
                DirectoryCrumb(
                  child.name,
                  child.locator,
                  providerPath: child.path,
                ),
              ]);
            }
          } else if (child.kind == SourceEntryKind.file &&
              remoteDocumentFormat(child.name) != null &&
              files.add(child.locator)) {
            final hint = remoteImportTitle(child, _directoryNames(trail));
            books.add((child, hint));
            _collectedTitles[child.locator] = hint;
            if (location != null) _fileFolders[child.locator] = location;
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
    ReaderPreferencesStore? preferences,
  }) async {
    final binding = _binding;
    if (binding == null || adding || files.isEmpty) return const [];
    final operation = _adding = CancellationController();
    final results = <BatchImportItem>[];
    final folders = <String, FolderLocation>{};
    var target = seriesId;
    batchCompleted = 0;
    batchTotal = files.length;
    error = null;
    try {
      for (final file in List<SourceEntry>.of(files)) {
        if (operation.token.isCancelled || !_alive) break;
        final folder = folderForFile(file);
        importingName = file.name;
        _notify();
        try {
          binding.check(operation.token);
          final prior = catalog.findRemote(binding.source.id, file.locator);
          if (prior != null) {
            if (folder != null) {
              folders[prior.document.id.value] = folder;
            }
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
          final automatic = importTitle(file);
          final hint = hints[file.locator] ?? automatic;
          final title = hint.withEdition(null).publication;
          final manualTitle = title != automatic.withEdition(null).publication;
          final result =
              await (deferredImport ? importer.register : importer.execute)(
                binding: binding,
                entry: file,
                title: manualTitle ? hint.publication : title,
                originalTitle: ImportTitle.fileStem(file.name),
                volumeNumber: hint.number,
                edition: hint.edition,
                manualTitle: manualTitle,
                seriesId: target,
                newSeriesTitle: newSeriesTitle,
                cancellation: operation.token,
              );
          onRegistered?.call();
          if (folder != null) {
            folders[result.entry.document.id.value] = folder;
          }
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
      _rememberFolders(preferences, folders);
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
    final id = _selected;
    final binding = _binding;
    if (id == null) {
      _notify();
    } else {
      // Account replacement can revoke and register within one synchronous
      // turn. Reconcile once the registry has settled.
      scheduleMicrotask(() => _recoverBrowsingBinding(id, binding));
    }
  }

  void _recoverBrowsingBinding(SourceId id, SourceBinding? previous) {
    if (_selected != id || !identical(_binding, previous)) return;
    if (previous != null) {
      try {
        previous.check();
        _notify();
        return;
      } on SourceException {
        // Check whether the same source can be resumed with a new binding.
      }
    }
    final source = sources.where((source) => source.id == id).firstOrNull;
    if (source != null &&
        (source.providerId == 'baidu' || source.providerId == '115') &&
        !source.disconnected &&
        path.isNotEmpty &&
        path.first.locator == source.root) {
      if (available(id)) {
        final replacement = registry.require(id);
        if (!identical(replacement, previous?.source)) {
          _bind(replacement);
          path = [DirectoryCrumb(source.name, source.root), ...path.skip(1)];
          unawaited(refresh());
          return;
        }
      } else if (source.requiresReauthorization) {
        if (previous != null) _releaseDirectory();
        error = tr('需要重新授权，请打开账号管理。');
        _directoryNeedsAuthorization = true;
        state = DirectoryState.error;
        _notify();
        return;
      }
    }
    leave();
    error = tr('来源已断开或会话已更新，请重新进入。');
    state = DirectoryState.error;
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
    _selected = source.id;
    _bind(registry.require(source.id));
    path = [DirectoryCrumb(source.name, source.root)];
    await refresh();
  }

  void _bind(StorageSource runtime) {
    _removeSessionListener?.call();
    _removeSessionListener = null;
    _binding = SourceBinding(registry, runtime);
    if (runtime is SessionBoundSource) {
      _removeSessionListener = (runtime as SessionBoundSource)
          .session
          .cancellation
          .onCancel(_changed);
    }
  }

  Future<void> enter(SourceEntry entry) async {
    if (_binding == null || entry.kind != SourceEntryKind.directory) return;
    quarkSearchQuery = null;
    path = [
      ...path,
      DirectoryCrumb(entry.name, entry.locator, providerPath: entry.path),
    ];
    await refresh();
  }

  Future<void> goTo(int index) async {
    if (_binding == null) return;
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
    _fileFolders.clear();
    _collectedTitles.clear();
    entries = const [];
    state = DirectoryState.loading;
    error = null;
    _directoryNeedsAuthorization = false;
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
      final location = currentFolder;
      if (query == null && location != null) {
        for (final file in result.where(
          (item) => item.kind == SourceEntryKind.file,
        )) {
          _fileFolders[file.locator] = location;
        }
      }
      state = result.isEmpty ? DirectoryState.empty : DirectoryState.ready;
      if (folderPreferences case final preferences?) {
        rememberExistingFolderSettings(preferences);
      }
    } catch (e) {
      if (!_alive || request != _generation) return;
      error = sourceMessage(e);
      _directoryNeedsAuthorization = switch (e) {
        SourceException(kind: SourceErrorKind.unauthorized) ||
        AccountException(
          problem: AccountProblem.needsReauth || AccountProblem.repairRequired,
        ) => true,
        _ => false,
      };
      state = DirectoryState.error;
    }
    if (request == _generation) _listing = null;
    _notify();
  }

  LibraryEntry? existing(SourceEntry entry) =>
      selected == null ? null : catalog.findRemote(selected!, entry.locator);

  Future<({LibraryEntry entry, Future<ComicDocument> Function() load})>
  temporaryReading(
    SourceBinding binding,
    SourceEntry file, {
    required CancellationToken cancellation,
  }) async {
    final session = AddRemotePublication(
      catalog: MemoryLibraryCatalog(),
      inspector: importer.inspector,
      validateFirstPage: importer.validateFirstPage,
      cacheBlockSize: importer.cacheBlockSize,
      cacheMaxBytes: importer.cacheMaxBytes,
    );
    final title = ImportTitle.fileStem(file.name);
    final registered = await session.register(
      binding: binding,
      entry: file,
      title: title,
      newSeriesTitle: title,
      cancellation: cancellation,
    );
    return (
      entry: registered.entry,
      load: () async => (await session.prepareForReading(
        binding: binding,
        entry: file,
        title: title,
        newSeriesTitle: title,
        cancellation: cancellation,
        deferCompanion: true,
      )).document,
    );
  }

  Future<RemoteImportResult?> add(
    SourceEntry entry, {
    required String title,
    SeriesId? seriesId,
    String? newSeriesTitle,
    ReaderPreferencesStore? preferences,
  }) async {
    final binding = _binding;
    if (binding == null || adding) return null;
    final request = _generation;
    final folder = folderForFile(entry);
    final operation = _adding = CancellationController();
    error = null;
    _notify();
    try {
      final hint = importTitle(entry);
      final automaticTitle = hint.withEdition(null).publication;
      final manualTitle = title != automaticTitle && title != hint.publication;
      final result =
          await (deferredImport ? importer.register : importer.execute)(
            binding: binding,
            entry: entry,
            title: manualTitle ? title : automaticTitle,
            originalTitle: ImportTitle.fileStem(entry.name),
            volumeNumber: manualTitle
                ? ImportTitle.parse(title).number
                : hint.number,
            edition: hint.edition,
            manualTitle: manualTitle,
            seriesId: seriesId,
            newSeriesTitle: newSeriesTitle,
            cancellation: operation.token,
          );
      onRegistered?.call();
      if (folder != null) {
        _rememberFolders(preferences, {result.entry.document.id.value: folder});
      }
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

  void _releaseDirectory() {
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
    entries = const [];
  }

  void leave({bool notify = false}) {
    _releaseDirectory();
    _selected = null;
    _fileFolders.clear();
    _collectedTitles.clear();
    path = const [];
    quarkSearchQuery = null;
    state = DirectoryState.idle;
    error = null;
    _directoryNeedsAuthorization = false;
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
