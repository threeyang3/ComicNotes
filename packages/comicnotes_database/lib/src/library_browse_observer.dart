import 'dart:async';

import 'package:sqlite3/sqlite3.dart';

/// An optional observer for a live collection view. Creating a catalog does
/// not install these hooks; the view owns and disposes the observer.
class LibraryBrowseObserver {
  LibraryBrowseObserver(
    this._database,
    this._onChanged, {
    int? seriesRowId,
    int? seriesStamp,
    int? shelfStamp,
  }) : _seriesRowId = seriesRowId,
       _seriesStamp = seriesStamp,
       _shelfStamp = shelfStamp {
    _updates = _database.updatesSync.listen(_updated);
    _commits = _database.commits.listen((_) => _scheduleNotification());
    _rollbacks = _database.rollbacks.listen((_) => _scheduleNotification());
    if ((seriesRowId != null || shelfStamp != null) && transactionActive) {
      requestNotificationAfterTransaction();
    }
  }

  final Database _database;
  final void Function() _onChanged;
  final int? _seriesRowId;
  int? _seriesStamp, _shelfStamp;
  bool _seriesPending = false, _shelvesPending = false;
  bool _wakeAfterTransaction = false;
  late final StreamSubscription<SqliteUpdate> _updates;
  late final StreamSubscription<void> _commits, _rollbacks;
  bool _pending = false, _scheduled = false, _disposed = false;

  int entriesRevision = 0, metadataRevision = 0, wantToReadRevision = 0;
  int? get shelvesRevision => _shelfStamp;
  bool get transactionActive => !_database.autocommit;
  bool observesDatabase(Database database) => identical(_database, database);

  /// A snapshot can be waiting on a transaction whose writes were unrelated
  /// to browsing, or began before this observer was attached. Its completion
  /// must still wake that snapshot without changing any data revision.
  /// SQLite emits commit hooks for writes. A caller holding a purely read-only
  /// transaction across event-loop turns must explicitly re-read on completion.
  void requestNotificationAfterTransaction() {
    if (_disposed) return;
    _wakeAfterTransaction = true;
    _pending = true;
    _scheduleNotification();
  }

  // Keep this aligned with SqliteLibraryCatalog._readEntries(loadPages:false).
  // The reader's page map, notes, scan progress and HTTP caches are unrelated.
  static const _entryTables = {
    'series',
    'publications',
    'publication_documents',
    'documents',
    'document_editions',
    'document_editorial_state',
    'document_replicas',
    'reading_progress',
    'document_read_overrides',
    'library_synced_documents',
    // Matching a peer to a hidden book can change annotation visibility
    // without adding or updating any of the book's own rows.
    'library_synced_aliases',
    'library_baidu_uploads',
    'library_import_locations',
  };

  void _updated(SqliteUpdate update) {
    if (_disposed) return;
    if (_shelfStamp != null && update.tableName == 'shelf_browse_revision') {
      _shelvesPending = true;
    } else if (_seriesRowId case final seriesRowId?) {
      if (update.tableName != 'series_browse_revisions' ||
          update.rowId != seriesRowId) {
        return;
      }
      _seriesPending = true;
    } else if (_entryTables.contains(update.tableName)) {
      entriesRevision++;
    } else if (update.tableName == 'series_metadata') {
      metadataRevision++;
    } else if (update.tableName == 'want_to_read_series') {
      wantToReadRevision++;
    } else {
      return;
    }
    // A native update hook must never query or mutate its database. Revisions
    // are cheap even during a large merge; notify once after the write batch.
    _pending = true;
    _scheduleNotification();
  }

  void _scheduleNotification() {
    if (_disposed || !_pending || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_disposed || !_pending || transactionActive) return;
      _pending = false;
      final wake = _wakeAfterTransaction;
      _wakeAfterTransaction = false;
      final previousShelfStamp = _shelfStamp;
      if (_shelfStamp != null && (_shelvesPending || wake)) {
        _shelvesPending = false;
        _shelfStamp =
            _database
                    .select(
                      'SELECT revision FROM shelf_browse_revision WHERE singleton=1',
                    )
                    .single['revision']
                as int;
      }
      final previousSeriesStamp = _seriesStamp;
      if (_seriesRowId case final rowId? when _seriesPending || wake) {
        _seriesPending = false;
        final row = _database.select(
          'SELECT revision FROM series_browse_revisions WHERE rowid=?',
          [rowId],
        ).firstOrNull;
        _seriesStamp = row?['revision'] as int?;
        if (_seriesStamp != previousSeriesStamp) entriesRevision++;
      }
      if (_seriesRowId != null &&
          _seriesStamp == previousSeriesStamp &&
          _shelfStamp == previousShelfStamp &&
          !wake) {
        return;
      }
      _onChanged();
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_updates.cancel());
    unawaited(_commits.cancel());
    unawaited(_rollbacks.cancel());
  }
}
