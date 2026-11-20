import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';

import 'library_storage.dart';

/// Owns the data queried by an open series detail page. UI-only notifications
/// can redraw controls without rereading these projections.
final class SeriesDetailSnapshot extends ChangeNotifier {
  SeriesDetailSnapshot(this._catalog, this._initial, this._offline) {
    if (_catalog case final SqliteLibraryCatalog catalog) {
      _observer = catalog.observeSeriesChanges(
        _initial.series.id,
        notifyListeners,
      );
    }
  }

  final LibraryCatalog _catalog;
  final SeriesSummary _initial;
  final OfflineCoordinator? _offline;
  LibraryBrowseObserver? _observer;
  SeriesSummary? _summary;
  LibraryStorage? _storage;
  int? _revision;

  ({SeriesSummary summary, LibraryStorage storage}) read() {
    final observer = _observer;
    if (observer?.transactionActive == true) {
      observer!.requestNotificationAfterTransaction();
      return (
        summary: _summary ?? _initial,
        storage: _storage ?? LibraryStorage(_initial.documents),
      );
    }
    final revision = observer?.entriesRevision;
    if (_summary == null || revision == null || _revision != revision) {
      _summary = _readSummary();
      _storage = null;
      _revision = revision;
    }
    final summary = _summary!;
    final offline = _offline;
    final canCacheStorage =
        observer != null &&
        (offline == null ||
            (offline.store is SqliteOfflineStore &&
                offline.replicas is SqliteDocumentStore &&
                _usesCatalogDatabase(observer, offline)));
    final cached = _storage;
    if (canCacheStorage && cached != null) {
      return (summary: summary, storage: cached);
    }
    final storage = LibraryStorage(summary.documents, offline: offline);
    if (_catalog case final SqliteLibraryCatalog catalog) {
      storage.remote.addAll(
        catalog.documentsWithRemoteReferences(
          storage.imported.difference(storage.remote),
        ),
      );
    }
    _storage = storage;
    return (summary: summary, storage: storage);
  }

  bool _usesCatalogDatabase(
    LibraryBrowseObserver observer,
    OfflineCoordinator offline,
  ) {
    final database = (offline.store as SqliteOfflineStore).db;
    return observer.observesDatabase(database) &&
        (offline.replicas as SqliteDocumentStore).usesDatabase(database);
  }

  SeriesSummary _readSummary() {
    final id = _initial.series.id;
    final catalog = _catalog;
    final summaries = catalog is SqliteLibraryCatalog
        ? summarizeSeries(catalog.summariesForSeries(id))
        : catalog.seriesSummaries;
    return summaries.where((series) => series.series.id == id).firstOrNull ??
        SeriesSummary(
          series: catalog.findSeries(id) ?? _initial.series,
          publications: const [],
          documents: const [],
        );
  }

  @override
  void dispose() {
    _observer?.dispose();
    super.dispose();
  }
}
