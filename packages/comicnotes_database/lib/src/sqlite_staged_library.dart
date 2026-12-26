part of 'sqlite_library_catalog.dart';

/// A detached account import. Only the account catalog, its journals
/// and progress cross the isolate boundary. The live connection retains its
/// own writer, device-local files, accounts, triggers and update listeners.
final class StagedLibrary {
  StagedLibrary._(
    this._rows,
    this._triggers,
    this._counters, {
    LibraryMergeSource? source,
    Map<String, List<int>> deleted = const {},
  }) : _source = source,
       _deleted = deleted;

  final LibraryMergeSource? _source;
  final Map<String, List<int>> _deleted;
  bool get isMerge => _source != null;
  bool get hasChanges => !isMerge || _rows.isNotEmpty || _deleted.isNotEmpty;

  // Foreign-key order. Keep explicit columns so a future local-only field
  // cannot silently enter this transfer.
  static const _columns = {
    'series':
        'id,title,sort_title,original_title,author,description,publication_status,created_at,updated_at,cover_uri',
    'publications':
        'id,series_id,type,title,sort_order,number,release_date,cover_uri',
    'documents': 'id,format,title,page_count,fingerprint,created_at,updated_at',
    'publication_documents': 'publication_id,document_id,sort_order',
    'library_synced_documents': 'document_id',
    'library_synced_aliases': 'peer_document_id,document_id',
    'library_remote_replicas':
        'document_id,provider,account_id,file_id,size,revision',
    'library_remote_relocations':
        'id,document_id,account_id,account_key,previous_file_id,file_id,format,fingerprint,page_count,updated_at_us,size,revision',
    'document_editions': 'document_id,label,manual',
    'shelves': 'id,title,sort_order,created_at',
    'shelf_series': 'shelf_id,series_id,sort_order',
    'shelf_documents': 'shelf_id,document_id',
    'shelf_exclusions': 'shelf_id,document_id',
    'want_to_read_series': 'series_id',
    'series_aliases': 'series_id,alias',
    'series_related_links': 'series_id,id,url,label,position',
    'series_remarks': 'series_id,body',
    'publication_remarks': 'publication_id,body',
    'library_organization_sync': 'singleton,materialized,revisions',
    'library_remarks_sync': 'singleton,materialized,revisions',
    'reading_progress': 'document_id,page_id,page_index,updated_at,completed',
  };
  final Map<String, _StagedRows> _rows;
  final String _triggers, _counters;

  // An empty browse view can still contain a deletion, an organization
  // journal or a catalog-only book. Such libraries need the regular merge.
  static final _emptyTables = [
    ..._columns.keys,
    'catalog_resources',
    'catalog_local_objects',
    'library_deleted_documents',
    'library_import_locations',
    'library_baidu_uploads',
    'document_replicas',
    'document_pages',
    'series_metadata',
    'series_field_locks',
    'series_wikipedia_publication',
  ];
  static final _emptySql =
      'SELECT 1 WHERE ' +
      _emptyTables
          .map((table) => 'NOT EXISTS (SELECT 1 FROM main.$table)')
          .join(' AND ');

  // Unknown triggers may silently rewrite rows within the import. In addition
  // to the initial name check, compare the persistent definitions to the
  // worker's freshly migrated schema just before inserting.
  static String _triggersFor(Database db, String schema) => jsonEncode(
    db
        .select(
          "SELECT name,sql FROM $schema.sqlite_master WHERE type='trigger' ORDER BY name",
        )
        .rows,
  );

  static final _counterTriggers = {
    for (final tables in _LibrarySyncTracker._tables.values)
      for (final table in tables)
        for (final op in ['INSERT', 'UPDATE', 'DELETE'])
          'manjian_sync_${table}_$op',
  };

  static bool _eligible(Database db, {bool existing = false}) =>
      (existing || db.select(_emptySql).isNotEmpty) &&
      db.select('''
        SELECT 1 FROM main.sqlite_master WHERE type='trigger' AND
          name NOT GLOB 'series_browse_*' AND name NOT GLOB 'shelf_browse_*'
        LIMIT 1
      ''').isEmpty &&
      db
          .select("SELECT name FROM sqlite_temp_master WHERE type='trigger'")
          .every((row) => _counterTriggers.contains(row[0]));

  static bool canApply(SqliteLibraryCatalog catalog) =>
      catalog._database.autocommit && _eligible(catalog._database);

  /// Capture a worker's merged in-memory catalog before closing it.
  factory StagedLibrary.capture(
    SqliteLibraryCatalog staged, {
    StagedOrganizationJournals? journals,
  }) {
    // Obtain the expected counter definitions from the same tracker used by
    // the live catalog. A TEMP trigger with a matching name can have other SQL.
    staged.librarySyncRevision;
    final db = staged._database;
    return staged.commitOrganizationChanges(
      () => StagedLibrary._(
        {
          for (final entry in _columns.entries)
            entry.key: _StagedRows(
              db.select(
                'SELECT ${entry.value} FROM main.${entry.key} ORDER BY rowid',
              ),
            ),
          ..._journalRows(db, journals),
        },
        _triggersFor(db, 'main'),
        _triggersFor(db, 'temp'),
      ),
      notify: false,
    );
  }

  bool _matches(Database db) {
    if (!_eligible(db, existing: isMerge) ||
        _triggersFor(db, 'main') != _triggers)
      return false;
    final counters = _triggersFor(db, 'temp');
    if (counters != '[]' && counters != _counters) return false;

    return true;
  }

  // Split large tables into groups so the background writer can cancel
  // without waiting for the entire import. All groups share one transaction.
  Iterable<void Function(Database)> get _groups sync* {
    if (isMerge) {
      yield* _mergeGroups(_rows, _deleted);
      return;
    }
    for (final entry in _columns.entries) {
      final into = 'main.${entry.key}(${entry.value})';
      for (final group in _rows[entry.key]!.batches) {
        yield (db) => _insertBatches(db, into, group, (row) => row);
      }
    }
  }

  /// The check and every batch share one transaction on the owning connection.
  /// Refuse an enclosing transaction so notifications only follow a real commit.
  bool apply(
    SqliteLibraryCatalog target, {
    void Function(int totalChanges)? onInserted,
  }) {
    final db = target._database;
    if (isMerge || !db.autocommit) return false;
    final applied = target.commitOrganizationChanges(() {
      if (!_matches(db)) return false;
      for (final insert in _groups) {
        insert(db);
      }
      onInserted?.call(db.select('SELECT total_changes()').single[0] as int);
      target.organizationDidChange();
      return true;
    }, notify: false);
    if (applied && _rows['reading_progress']!.isNotEmpty) {
      SqliteLibraryCatalog._notifyAfterCommit(
        () => target.onLocalProgressChanged?.call(),
      );
    }
    return applied;
  }
}

/// Transferring a mutable row graph into the commit isolate would copy
/// every list on the owner isolate. Dart shares immutable strings. Pack large
/// tables in the planning worker, then unpack only one batch at a time in the
/// writer. Never re-encode the large, single-row journal or coerce SQLite
/// blobs / non-finite values through JSON.
final class _StagedRows {
  _StagedRows.journal(String materialized, String revisions)
    : _raw = [
        [1, materialized, revisions],
      ],
      _encoded = null;

  _StagedRows(ResultSet result) {
    final rows = result.rows;
    if (rows.length <= 8 * _importBatchSize ||
        rows.any(
          (row) => row.any(
            (cell) => cell is List<int> || cell is double && !cell.isFinite,
          ),
        )) {
      _raw = rows;
      _encoded = null;
    } else {
      _raw = null;
      _encoded = [for (final batch in _slices(rows)) jsonEncode(batch)];
    }
  }
  late final List<List<Object?>>? _raw;
  late final List<String>? _encoded;
  bool get isNotEmpty => _raw?.isNotEmpty ?? true;

  Iterable<List<List<Object?>>> get batches sync* {
    if (_raw case final rows?) {
      yield* _slices(rows);
    } else {
      for (final json in _encoded!) {
        yield (jsonDecode(json) as List).cast<List<Object?>>();
      }
    }
  }
}

Map<String, _StagedRows> _journalRows(
  Database db,
  StagedOrganizationJournals? journals,
) => {
  if (journals != null)
    for (final entry in journals.rowsFor(db).entries)
      entry.key: _StagedRows.journal(
        entry.value.materialized,
        entry.value.revisions,
      ),
};
