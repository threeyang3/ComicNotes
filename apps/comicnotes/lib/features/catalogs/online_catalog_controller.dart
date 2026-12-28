import 'dart:async';
import 'dart:collection';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show CbzDocument, EpubComicDocument;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import '../sources/source_errors.dart';
import 'online_catalog_service.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'cloud_catalog_preview.dart';

enum OnlineCatalogView { browse, favorites, recent }

/// Owns one visible browsing session. Neither construction nor saved views
/// access a server; navigation and search are explicit, cancelable operations.
class OnlineCatalogController extends ChangeNotifier {
  OnlineCatalogController(
    this.service, {
    this.isSeriesVisible,
    this.connectionScope,
  }) {
    _localChanges = service.catalog.organizationChanges.listen((_) {
      if (_disposed || _reading) return;
      // A sync may add a disconnected catalog while this pane is open. Read
      // the local state only. A merge must not start browsing any new server.
      final current = connection;
      if (current != null) {
        connection = service.store.connectionById(current.id);
        if (!service.store.isConnected(current.id)) {
          _resetBrowse();
        }
      }
      connection ??= connections.firstOrNull;
      if (view != OnlineCatalogView.browse) {
        _readSaved(keepVisible: _saved.length);
      }
      _changed();
    });
  }
  late final StreamSubscription<void> _localChanges;
  final String? connectionScope;
  final OnlineCatalogService service;
  final bool Function(SeriesId)? isSeriesVisible;
  CatalogVisibility get visibility => service.store.visibility(isSeriesVisible);
  CatalogBrowserSession? _session;
  CatalogPageAccumulator _pages = CatalogPageAccumulator();
  final _history = <Uri>[];
  final _cloudParents =
      <
        ({
          CatalogFeed feed,
          CatalogPageAccumulator pages,
          CatalogEntry? series,
          String filter,
        })
      >[];
  final _previews = <Uri, CatalogFeed>{};
  CatalogEntry? series;
  bool get cloud =>
      connection?.id == OnlineCatalogService.builtinCloudConnectionId;
  CatalogFeed? previewOf(CatalogEntry series) =>
      _previews[series.navigationUri];
  void _cachePreview(Uri uri, CatalogFeed feed) {
    _previews.remove(uri);
    if (_previews.length >= 24) _previews.remove(_previews.keys.first);
    _previews[uri] = feed;
  }

  List<CatalogEntry> get allEntries => _pages.entries;
  void openStandalone(CatalogEntry title, List<CatalogEntry> volumes) {
    if (!cloud || series != null || loading || feed == null) return;
    final local = CatalogFeed(
      uri: feed!.uri,
      title: title.title,
      entries: volumes,
    );
    _rememberParent(title);
    _clearCovers(keepImages: true);
    _pages = CatalogPageAccumulator()..add(local);
    feed = local;
    filter = '';
    _changed();
  }

  void _rememberParent(CatalogEntry entry) {
    _cloudParents.add((
      feed: feed!,
      pages: _pages,
      series: series,
      filter: filter,
    ));
    if (_cloudParents.length > 8) _cloudParents.removeAt(0);
    series = entry;
  }

  CancellationController? _request;
  int _epoch = 0;
  bool _disposed = false;
  bool _reading = false;
  bool loading = false;
  String? error;
  CatalogFeed? feed;
  CatalogConnection? connection;
  OnlineCatalogView view = OnlineCatalogView.browse;
  String filter = '';
  final _saved = <CatalogSavedEntry>[];
  bool moreSaved = false;
  List<CatalogConnection> get connections => service.store.connections
      .where((c) => connectionScope == null || c.id == connectionScope)
      .toList();
  List<CatalogSavedEntry> get saved => List.unmodifiable(_saved);
  List<CatalogEntry> get entries => _pages.entries
      .where(
        (entry) =>
            filter.isEmpty ||
            '${entry.title} ${entry.authors.join(' ')}'.toLowerCase().contains(
              filter.toLowerCase(),
            ),
      )
      .toList();
  Uri? get nextUri => _pages.nextUri;
  bool get canGoBack => _history.isNotEmpty || _cloudParents.isNotEmpty;
  bool get serverSearchAvailable => feed?.searchUri != null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  int coverGeneration = 0;
  int _begin({bool clearCovers = true}) {
    _request?.cancel();
    _request = CancellationController();
    if (clearCovers) _clearCovers();
    error = null;
    loading = true;
    return ++_epoch;
  }

  bool _current(int epoch) => !_disposed && epoch == _epoch;

  void _resetBrowse() {
    ++_epoch;
    _request?.cancel();
    _session?.dispose();
    _session = null;
    _clearCovers();
    _history.clear();
    _cloudParents.clear();
    _previews.clear();
    series = null;
    _pages = CatalogPageAccumulator();
    feed = null;
    error = null;
    loading = false;
    filter = '';
  }

  Future<void> select(CatalogConnection selected) async {
    _resetBrowse();
    connection = selected;
    view = OnlineCatalogView.browse;
    if (!service.store.isConnected(selected.id)) {
      _changed();
      return;
    }
    try {
      _session = service.browser(selected);
    } catch (problem) {
      loading = false;
      error = sourceMessage(problem);
      _changed();
      return;
    }
    await navigate(selected.uri, push: false);
  }

  Future<void> navigate(
    Uri uri, {
    bool push = true,
    bool popHistory = false,
    CatalogEntry? intoSeries,
    bool revalidate = false,
  }) async {
    final session = _session;
    if (session == null) return;
    final previous = feed?.uri;
    final epoch = _begin(clearCovers: !cloud);
    _changed();
    try {
      final preview = cloud && push && !revalidate ? _openPreview(uri) : null;
      final result =
          await (preview ??
              session.client.browse(
                uri: uri,
                cancellation: _request!.token,
                revalidate: cloud && revalidate,
              ));
      if (!_current(epoch)) return;
      final pages = CatalogPageAccumulator()..add(result);
      if (cloud) {
        _clearCovers(keepImages: !revalidate);
        if (revalidate) _previews.clear();
        if (uri.path == '/v1/opds/browse') _cachePreview(uri, result);
      }
      if (cloud && intoSeries != null && feed != null) {
        _rememberParent(intoSeries);
      } else if (push && previous != null && previous != uri) {
        _history.add(previous);
        if (_history.length > 24) _history.removeAt(0);
      }
      if (popHistory && _history.isNotEmpty) _history.removeLast();
      _pages = pages;
      feed = result;
      filter = '';
    } catch (problem) {
      if (_current(epoch)) error = sourceMessage(problem);
    } finally {
      if (_current(epoch)) {
        loading = false;
        _changed();
      }
    }
  }

  Future<void> back() async {
    if (_cloudParents.isNotEmpty) {
      ++_epoch;
      _request?.cancel();
      _clearCovers(keepImages: true);
      final parent = _cloudParents.removeLast();
      feed = parent.feed;
      _pages = parent.pages;
      series = parent.series;
      filter = parent.filter;
      error = null;
      loading = false;
      _changed();
      return;
    }
    if (!loading && _history.isNotEmpty) {
      await navigate(_history.last, push: false, popHistory: true);
    }
  }

  Future<void> loadMore() async {
    if (view != OnlineCatalogView.browse) {
      showSaved(view, append: true);
      return;
    }
    final next = nextUri;
    final session = _session;
    if (loading || next == null || session == null) return;
    final epoch = _begin(clearCovers: false);
    _changed();
    try {
      final result = await session.client.browse(
        uri: next,
        cancellation: _request!.token,
      );
      if (_current(epoch)) _pages.add(result);
    } catch (problem) {
      if (_current(epoch)) error = sourceMessage(problem);
    } finally {
      if (_current(epoch)) {
        loading = false;
        _changed();
      }
    }
  }

  Future<void> search(String query) async {
    final current = feed;
    final session = _session;
    if (current == null ||
        cloud ||
        session == null ||
        !serverSearchAvailable ||
        query.trim().isEmpty) {
      filter = query.trim();
      _changed();
      return;
    }
    final epoch = _begin();
    _changed();
    try {
      final result = await session.client.search(
        current,
        query.trim(),
        cancellation: _request!.token,
      );
      if (!_current(epoch)) return;
      _history.add(current.uri);
      if (_history.length > 24) _history.removeAt(0);
      _pages = CatalogPageAccumulator()..add(result);
      feed = result;
      filter = '';
    } catch (problem) {
      if (_current(epoch)) error = sourceMessage(problem);
    } finally {
      if (_current(epoch)) {
        loading = false;
        _changed();
      }
    }
  }

  void showSaved(OnlineCatalogView selected, {bool append = false}) {
    _resetBrowse();
    view = selected;
    _readSaved(append: append);
    _changed();
  }

  void _readSaved({bool append = false, int keepVisible = 0}) {
    if (!append) _saved.clear();
    const pageSize = 80;
    final scope = visibility;
    do {
      final records = service.store.savedEntries(
        connectionId: connectionScope,
        visibility: scope,
        favoritesOnly: view == OnlineCatalogView.favorites,
        recentOnly: view == OnlineCatalogView.recent,
        limit: pageSize + 1,
        offset: _saved.length,
      );
      _saved.addAll(records.take(pageSize));
      moreSaved = records.length > pageSize;
    } while (moreSaved && _saved.length < keepVisible);
  }

  Future<void> refresh() async {
    if (series != null && series!.navigationUri == null) {
      await back();
    }
    if (view != OnlineCatalogView.browse) {
      showSaved(view);
      return;
    }
    if ((_session == null || feed == null) && connection != null) {
      await select(connection!);
      return;
    }
    if (feed != null) await navigate(feed!.uri, push: false, revalidate: true);
  }

  void setReading(bool reading) {
    _reading = reading;
    if (reading) {
      ++_epoch;
      _request?.cancel();
      loading = false;
      _clearCovers(keepImages: cloud);
    } else {
      // The tree may have rebuilt with network reads paused while the
      // reader was above this route. Reattach the visible artwork.
      coverGeneration++;
      _changed();
    }
  }

  Future<CatalogEntry> details(
    CatalogEntry entry, {
    CancellationToken? cancellation,
  }) async {
    final session = _session;
    if (session == null) return entry;
    final epoch = _epoch;
    final result = await session.client.details(
      entry,
      cancellation: cancellation ?? _request?.token,
    );
    if (!_current(epoch)) {
      throw CatalogException(
        kind: CatalogErrorKind.cancelled,
        message: tr('已离开原目录。'),
      );
    }
    return result;
  }

  final _coverCache = <String, Uint8List?>{};
  final _coverTasks = <String, _CoverTask>{};
  final _coverQueue = Queue<_CoverTask>();
  int _coverBytes = 0, _coverActive = 0;

  CatalogCoverRequest requestCover(CatalogEntry entry) {
    final uri = entry.thumbnailUri ?? entry.imageUri;
    final session = _session;
    if ((uri == null && !cloud) || session == null || _disposed || _reading) {
      return CatalogCoverRequest(Future.value(null), () {});
    }
    final key = cloud && (entry.navigationUri != null || uri == null)
        ? 'cloud:${entry.id}:${entry.navigationUri ?? uri ?? entry.sourceUri}'
        : uri.toString();
    if (_coverCache.containsKey(key)) {
      return CatalogCoverRequest(Future.value(_coverCache[key]), () {});
    }
    var task = _coverTasks[key];
    // A row can return before its cancelled transfer has finished unwinding.
    // Never attach the new visible waiter to that already-cancelled task.
    if (task?.cancel.token.isCancelled == true) {
      _coverTasks.remove(key);
      task = null;
    }
    if (task == null) {
      if (_coverTasks.length >= 32) {
        return CatalogCoverRequest(Future.value(null), () {});
      }
      task = _CoverTask(key, entry, session);
      _coverTasks[key] = task;
      _coverQueue.add(task);
    }
    task.waiters++;
    final retained = task;
    _drainCovers();
    var released = false;
    return CatalogCoverRequest(task.result.future, () {
      if (released) return;
      released = true;
      retained.waiters--;
      if (retained.waiters == 0 && identical(_coverTasks[key], retained)) {
        retained.cancel.cancel();
        if (_coverQueue.remove(retained)) {
          if (!retained.result.isCompleted) retained.result.complete(null);
          _coverTasks.remove(retained.key);
        }
      }
    });
  }

  void _drainCovers() {
    while (!_disposed &&
        !_reading &&
        _coverActive < 2 &&
        _coverQueue.isNotEmpty) {
      final task = _coverQueue.removeFirst();
      _coverActive++;
      unawaited(
        _readCover(task).whenComplete(() {
          _coverActive--;
          _drainCovers();
        }),
      );
    }
  }

  Future<void> _readCover(_CoverTask task) async {
    Uint8List? bytes;
    try {
      bytes = cloud
          ? await _cloudArtwork(task)
          : await task.thumbnail(task.entry);
    } catch (_) {
      /* A failed cover retains its deterministic text fallback. */
    }
    if (identical(_coverTasks[task.key], task)) {
      _coverTasks.remove(task.key);
      if (!_disposed &&
          !task.cancel.token.isCancelled &&
          (!cloud || bytes != null)) {
        _cacheCover(task.key, bytes);
      }
    }
    if (!task.result.isCompleted) task.result.complete(bytes);
  }

  void _cacheCover(String key, Uint8List? bytes) {
    if (_coverCache.containsKey(key)) return;
    _coverCache[key] = bytes;
    _coverBytes += bytes?.length ?? 0;
    while (_coverCache.length > 32 || _coverBytes > 4 * 1024 * 1024) {
      _coverBytes -= _coverCache.remove(_coverCache.keys.first)?.length ?? 0;
    }
  }

  void _clearCovers({bool keepImages = false}) {
    coverGeneration++;
    for (final task in _coverTasks.values) {
      task.cancel.cancel();
      if (!task.result.isCompleted) task.result.complete(null);
    }
    _coverTasks.clear();
    _coverQueue.clear();
    if (!keepImages) {
      _coverCache.clear();
      _coverBytes = 0;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_localChanges.cancel());
    ++_epoch;
    _request?.cancel();
    _clearCovers();
    _session?.dispose();
    super.dispose();
  }
}

class CatalogCoverRequest {
  CatalogCoverRequest(this.future, this.dispose);
  final Future<Uint8List?> future;
  final void Function() dispose;
}

class _CoverTask {
  _CoverTask(this.key, this.entry, this.session);
  final String key;
  final CatalogEntry entry;
  final CatalogBrowserSession session;
  final cancel = CancellationController();
  final result = Completer<Uint8List?>();
  Future<CatalogFeed>? preview;
  int waiters = 0;
}
