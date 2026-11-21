import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;

import '../discovery/discovery_store.dart';

typedef MediaLibrarySnapshotData = ({
  List<SeriesSummary> series,
  Set<SeriesId> wantToRead,
  Object metadataRevision,
});

/// Short-lived data for the media destination. It owns no files, background
/// work, or global cache; the caller releases it when leaving the destination.
class MediaLibrarySnapshot {
  MediaLibrarySnapshot({
    required this.catalog,
    required this.metadataStore,
    required void Function() onChanged,
  }) {
    _observer = catalog is SqliteLibraryCatalog
        ? (catalog as SqliteLibraryCatalog).observeBrowseChanges(onChanged)
        : null;
    if (metadataStore case final store?) {
      _metadataObserver = _observer?.observesDatabase(store.db) == true
          ? _observer
          : LibraryBrowseObserver(store.db, onChanged);
    }
  }

  final LibraryCatalog catalog;
  final DiscoveryStore? metadataStore;
  LibraryBrowseObserver? _observer, _metadataObserver;
  List<LibraryEntry>? _entries;
  List<SeriesSummary> _series = const [];
  Set<String> _seriesIds = const {};
  Set<SeriesId> _wantToRead = const {};
  final _metadata = <String, Map<String, dynamic>?>{};
  int? _entriesRevision, _metadataRevision, _wantToReadRevision;
  int _snapshotRevision = 0;

  Map<String, dynamic>? metadataFor(String id) => _metadata[id];

  MediaLibrarySnapshotData read() {
    final observer = _observer;
    final catalogBlocked = observer?.transactionActive == true;
    final metadataBlocked = _metadataObserver?.transactionActive == true;
    // A view may be rebuilt while another operation has an explicit
    // transaction open. Keep the last committed view until its completion.
    if (!catalogBlocked && !metadataBlocked) {
      final sqlite = catalog is SqliteLibraryCatalog;
      var seriesChanged = false;
      if (!sqlite || _entriesRevision != observer!.entriesRevision) {
        final entries = catalog.browseEntries;
        if (!listEquals(_entries, entries)) {
          seriesChanged = true;
          _entries = entries;
          _series = List.unmodifiable(summarizeSeries(entries));
          _seriesIds = {for (final summary in _series) summary.series.id.value};
        }
        _entriesRevision = observer?.entriesRevision;
      }
      final metadataRevision = _metadataObserver?.metadataRevision ?? 0;
      var metadataChanged = _metadataRevision != metadataRevision;
      if (metadataChanged || seriesChanged) {
        if (metadataChanged) _metadata.clear();
        _metadata.removeWhere((id, _) => !_seriesIds.contains(id));
        final missing = _seriesIds.where((id) => !_metadata.containsKey(id));
        if (missing.isNotEmpty) {
          final ids = missing.toList(growable: false);
          final loaded = metadataStore?.metadataForSeries(ids) ?? const {};
          for (final id in ids) {
            _metadata[id] = _mediaMetadata(loaded[id]);
          }
          metadataChanged = true;
        }
      }
      _metadataRevision = metadataRevision;
      if (metadataChanged) _snapshotRevision++;

      if (!sqlite || _wantToReadRevision != observer!.wantToReadRevision) {
        final wanted = catalog.wantToReadSeriesIds;
        if (!setEquals(_wantToRead, wanted)) {
          _wantToRead = Set.unmodifiable(wanted);
        }
        _wantToReadRevision = observer?.wantToReadRevision;
      }
    } else {
      if (catalogBlocked) observer!.requestNotificationAfterTransaction();
      if (metadataBlocked && !identical(observer, _metadataObserver)) {
        _metadataObserver!.requestNotificationAfterTransaction();
      }
    }
    return (
      series: _series,
      wantToRead: _wantToRead,
      metadataRevision: (this, _snapshotRevision),
    );
  }

  void dispose() {
    if (!identical(_observer, _metadataObserver)) _metadataObserver?.dispose();
    _observer?.dispose();
    _observer = null;
    _metadataObserver = null;
    _entries = null;
    _series = const [];
    _seriesIds = const {};
    _wantToRead = const {};
    _metadata.clear();
  }
}

// The batch reader remains general purpose. This view keeps only its six
// inputs, so long synopses, infoboxes and source payloads are not retained.
Map<String, dynamic>? _mediaMetadata(Map<String, dynamic>? value) =>
    value == null
    ? null
    : Map.unmodifiable({
        if (value['id'] case final int id) 'id': id,
        if (value['score'] case final num score) 'score': score,
        for (final key in ['releaseDate', 'publisher'])
          if (value[key] case final String text) key: text,
        for (final key in ['tags', 'aliases'])
          if (value[key] case final List values)
            key: List<String>.unmodifiable(values.whereType<String>()),
      });
