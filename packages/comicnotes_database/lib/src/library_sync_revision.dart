part of 'sqlite_library_catalog.dart';

/// The account payload sections that can change independently of the catalog.
enum LibrarySyncSection { notes, history, personal, reading }

/// A connection-local checkpoint. Comparing the whole record also detects
/// changes to the schema and tables that have no incremental representation.
typedef LibrarySyncRevision = ({
  Object owner,
  int external,
  int local,
  int schema,
  int notes,
  int history,
  int personal,
  int reading,
  int ignored,
});

extension LibrarySyncRevisionDelta on LibrarySyncRevision {
  /// Null requires a full exchange. An empty set means no exported SQL rows
  /// need rebuilding. Preferences, privacy, website data and files are separate.
  Set<LibrarySyncSection>? changesSince(LibrarySyncRevision? previous) {
    if (previous == null ||
        !identical(owner, previous.owner) ||
        external != previous.external ||
        schema != previous.schema) {
      return null;
    }

    // Each covered write changes one application row and one TEMP row.
    // total_changes() includes cascades, triggers and rolled-back writes;
    // the TEMP counters are transactional, so a rollback leaves a gap.
    final tracked = notes + history + personal + reading + ignored;
    final prior =
        previous.notes +
        previous.history +
        previous.personal +
        previous.reading +
        previous.ignored;
    if (local < previous.local ||
        local - previous.local != 2 * (tracked - prior)) {
      return null;
    }
    return {
      if (notes != previous.notes) LibrarySyncSection.notes,
      if (history != previous.history) LibrarySyncSection.history,
      if (personal != previous.personal) LibrarySyncSection.personal,
      if (reading != previous.reading) LibrarySyncSection.reading,
    };
  }
}

/// Installed lazily on the connection performing account sync. TEMP triggers
/// keep bulk deletes visible, share the caller's savepoints, and disappear on
/// close. A connection writing elsewhere always invalidates the checkpoint.
final class _LibrarySyncTracker {
  _LibrarySyncTracker(this._db);
  final Database _db;
  final _owner = Object();
  // Object identity does not survive an isolate transfer. Bind staged
  // changes to the exact owner connection, including across close/reopen.
  late final mergeOwner = generateUuidV4();
  bool _ready = false;

  // Only list inputs whose entire effect can be reproduced by replacing the
  // named section. In particular, catalog membership and page maps affect the
  // privacy or identity of several sections and must take the full path.
  static const _tables = {
    'notes': [
      'annotations',
      'annotation_tags',
      'annotation_deletions',
      'annotation_sync_state',
      'annotation_sync_conflicts',
      'account_annotation_deletions',
      'catalog_local_annotation_ids',
    ],
    'history': ['reading_progress'],
    'personal': [
      'personal_data_versions',
      'personal_data_local_only',
      'personal_reviews',
      'reading_time_sessions',
      'reading_time_pending_sync',
      'reading_vocabulary',
      'translation_regions',
    ],
    'reading': ['epub_reader_state', 'epub_reader_position_changes'],
    'ignored': [
      // A progress update also advances the series browse cache. The business
      // rows that advance it are accounted for independently.
      'series_browse_revisions',
      'metadata_cache',
      'translation_ocr_cache',
      'translation_machine_cache',
    ],
  };

  void _install() {
    _db.execute('SAVEPOINT install_sync_tracker');
    try {
      _db.execute('''
        CREATE TEMP TABLE IF NOT EXISTS manjian_sync_counts (
          singleton INTEGER PRIMARY KEY CHECK (singleton=1),
          notes INTEGER, history INTEGER, personal INTEGER,
          reading INTEGER, ignored INTEGER
        );
        INSERT OR IGNORE INTO manjian_sync_counts VALUES (1,0,0,0,0,0);
      ''');
      for (final group in _tables.entries) {
        for (final table in group.value) {
          for (final op in const ['INSERT', 'UPDATE', 'DELETE']) {
            // With recursive triggers enabled, REPLACE can fire a DELETE
            // trigger for an implicit removal that total_changes() excludes.
            // Skip DELETE counters in this mode: ordinary deletes then force
            // a safe full exchange and the replacement INSERT is still tracked.
            final condition = op == 'DELETE'
                ? 'WHEN NOT (SELECT recursive_triggers FROM pragma_recursive_triggers)'
                : '';
            _db.execute('''
              CREATE TEMP TRIGGER IF NOT EXISTS manjian_sync_${table}_$op
              AFTER $op ON main.$table $condition
              BEGIN
                UPDATE manjian_sync_counts SET ${group.key}=${group.key}+1;
              END
            ''');
          }
        }
      }
      _db.execute('RELEASE install_sync_tracker');
      _ready = true;
    } catch (_) {
      _db.execute('ROLLBACK TO install_sync_tracker');
      _db.execute('RELEASE install_sync_tracker');
      rethrow;
    }
  }

  LibrarySyncRevision? read() {
    if (!_db.autocommit) return null;
    try {
      if (!_ready) _install();
      final row = _db.select('''
        SELECT data_version, total_changes() AS writes, schema_version, counts.*
        FROM pragma_data_version, pragma_schema_version,
             temp.manjian_sync_counts AS counts
      ''').firstOrNull;
      if (row == null) return null;
      return (
        owner: _owner,
        external: row['data_version'] as int,
        local: row['writes'] as int,
        schema: row['schema_version'] as int,
        notes: row['notes'] as int,
        history: row['history'] as int,
        personal: row['personal'] as int,
        reading: row['reading'] as int,
        ignored: row['ignored'] as int,
      );
    } on SqliteException {
      // A query-only connection or an unavailable TEMP store must not make
      // an otherwise readable library unsynchronizable.
      return null;
    }
  }
}
