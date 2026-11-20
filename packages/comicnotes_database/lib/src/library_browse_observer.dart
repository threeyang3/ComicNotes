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
  }) : _seriesRowId = seriesRowId,
       _seriesStamp = seriesStamp {
    _updates = _database.updatesSync.listen(_updated);
    _commits = _database.commits.listen((_) => _scheduleNotification());
    _rollbacks = _database.rollbacks.listen((_) => _scheduleNotification());
  }

  final Database _database;
  final void Function() _onChanged;
  final int? _seriesRowId;
  int? _seriesStamp;
  bool _wakeAfterTransaction = false;
  late final StreamSubscription<SqliteUpdate> _updates;
  late final StreamSubscription<void> _commits, _rollbacks;
  bool _pending = false, _scheduled = false, _disposed = false;

  int entriesRevision = 0, metadataRevision = 0, wantToReadRevision = 0;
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
    'library_baidu_uploads',
    'library_import_locations',
  };

  void _updated(SqliteUpdate update) {
    if (_disposed) return;
    if (_seriesRowId case final seriesRowId?) {
      if (update.tableName != 'series_browse_revisions' ||
          update.rowId != seriesRowId) {
        return;
      }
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
      if (_seriesRowId case final rowId?) {
        final row = _database.select(
          'SELECT revision FROM series_browse_revisions WHERE rowid=?',
          [rowId],
        ).firstOrNull;
        final stamp = row?['revision'] as int?;
        if (stamp == _seriesStamp && !wake) return;
        if (stamp != _seriesStamp) entriesRevision++;
        _seriesStamp = stamp;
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
