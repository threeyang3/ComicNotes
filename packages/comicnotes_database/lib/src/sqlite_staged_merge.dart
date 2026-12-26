part of 'sqlite_library_catalog.dart';

/// A versioned snapshot request for a populated, file-backed catalog. Only
/// the path and version cross isolates. No live connection or callback does.
final class LibraryMergeSource {
  LibraryMergeSource._(this._path, this._writer, this._owner, this._version);

  final String _path, _writer, _owner;
  final LibrarySyncRevision _version;

  static LibraryMergeSource? forCatalog(
    SqliteLibraryCatalog target,
    String writer,
  ) {
    final path = target.librarySyncFile;
    final db = target._database;
    if (path == null ||
        !db.autocommit ||
        db.select('SELECT 1 FROM documents LIMIT 1 OFFSET 255').isEmpty ||
        !StagedLibrary._eligible(db, existing: true)) {
      return null;
    }
    final version = target.librarySyncRevision;
    if (version == null || _currentWriter(db) != writer) return null;
    return LibraryMergeSource._(
      path,
      writer,
      target._syncTracker.mergeOwner,
      version,
    );
  }

  bool matches(SqliteLibraryCatalog target, String writer) {
    final now = target.librarySyncRevision;
    return now != null &&
        writer == _writer &&
        target._syncTracker.mergeOwner == _owner &&
        target.librarySyncFile == _path &&
        _currentWriter(target._database) == writer &&
        now.schema == _version.schema &&
        now.external == _version.external &&
        now.local == _version.local;
  }

  /// Copy only the relations needed by the catalog merge, never the entire
  /// database (page maps, images, notes, caches and credentials can be huge).
  /// Preserve rowids for diffing. Release the source read transaction before
  /// any reconciliation or compression, even with a rollback journal.
  ({T result, StagedLibrary changes})? prepare<T>(
    T Function(SqliteLibraryCatalog) merge, {
    StagedOrganizationJournals? journals,
  }) {
    final db = sqlite3.open(':memory:', uri: true);
    SqliteLibraryCatalog? catalog;
    try {
      db.execute('PRAGMA temp_store=MEMORY');
      catalog = SqliteLibraryCatalog(db);
      final triggers = StagedLibrary._triggersFor(db, 'main');
      // Browse stamps only belong on the real database. Updating them in
      // the workspace for every row copied would dominate large restores.
      for (final row in db.select(
        "SELECT name FROM sqlite_master WHERE type='trigger'",
      )) {
        db.execute('DROP TRIGGER "${row[0]}"');
      }
      final uri = Uri.file(_path).replace(queryParameters: {'mode': 'ro'});
      db.execute('ATTACH DATABASE ? AS original', [uri.toString()]);
      db.execute('BEGIN');
      if (db.select('PRAGMA original.user_version').single[0] !=
              comicNotesSchemaVersion ||
          db.select('PRAGMA original.schema_version').single[0] !=
              _version.schema ||
          db
                  .select(
                    'SELECT writer_id FROM original.personal_data_state WHERE singleton=1',
                  )
                  .singleOrNull?[0] !=
              _writer ||
          StagedLibrary._triggersFor(db, 'original') != triggers) {
        db.execute('ROLLBACK');
        return null;
      }
      for (final entry in _mergeColumns.entries) {
        final columns = _withRowId(entry.value);
        db.execute(
          'INSERT INTO main.${entry.key}($columns) SELECT $columns FROM original.${entry.key}',
        );
      }
      db.execute('''
        CREATE TEMP TABLE source_accounts AS
          SELECT id,provider,account_id FROM original.source_accounts;
        CREATE TEMP TABLE catalog_resources AS
          SELECT document_id FROM original.catalog_resources;
        CREATE UNIQUE INDEX temp.catalog_documents ON catalog_resources(document_id);
        INSERT INTO main.catalog_local_objects SELECT kind,id FROM original.catalog_local_objects;
        COMMIT;
        DETACH DATABASE original;
      ''');
      // All writes here use rowid tables, explicit filtered deletes and
      // INSERT/UPDATE (never REPLACE). Check the count too, so a future
      // write invisible to the SQLite update hook cannot silently disappear.
      final tracker = _ChangedRows();
      final before = _writes(db);
      final listener = db.updatesSync.listen(tracker.track);
      final T result;
      try {
        result = merge(catalog);
      } finally {
        unawaited(listener.cancel());
      }
      if (_writes(db) - before != tracker.count || tracker.unknown) {
        throw StateError('Untracked account catalog write');
      }
      catalog.librarySyncRevision;
      return (
        result: result,
        changes: StagedLibrary._(
          {...tracker.rows(db), ..._journalRows(db, journals)},
          triggers,
          StagedLibrary._triggersFor(db, 'temp'),
          source: this,
          deleted: {
            for (final e in tracker.deleted.entries) e.key: e.value.toList(),
          },
        ),
      );
    } finally {
      if (catalog == null) {
        db.dispose();
      } else {
        catalog.close();
      }
    }
  }
}

int _writes(Database db) =>
    db.select('SELECT total_changes()').single[0] as int;

const _mergeColumns = {
  ...StagedLibrary._columns,
  'series_metadata': 'series_id,data,updated_at',
  'series_field_locks': 'series_id,field',
  'series_wikipedia_publication': 'series_id,data',
  'library_deleted_documents': 'document_id',
  'document_read_overrides': 'document_id,is_read',
  'library_baidu_uploads': 'document_id,account_key,fsid',
  'library_import_locations': 'document_id,location',
  'document_replicas':
      'id,document_id,source_id,location,kind,availability,fingerprint,cached_at,updated_at',
};

// The singleton INTEGER PRIMARY KEY of a journal already aliases rowid.
String _withRowId(String columns) =>
    columns.startsWith('singleton,') ? columns : 'rowid,$columns';

final class _ChangedRows {
  final dirty = <String, Set<int>>{}, deleted = <String, Set<int>>{};
  int count = 0;
  bool unknown = false;

  void track(SqliteUpdate event) {
    count++;
    final table = event.tableName;
    if (!_mergeColumns.containsKey(table)) unknown = true;
    if (event.kind == SqliteUpdateKind.delete) {
      (deleted[table] ??= {}).add(event.rowId);
      dirty[table]?.remove(event.rowId);
    } else {
      (dirty[table] ??= {}).add(event.rowId);
    }
  }

  Map<String, _StagedRows> rows(Database db) => {
    for (final entry in dirty.entries)
      if (entry.value.isNotEmpty)
        entry.key: _StagedRows(
          db.select(
            'SELECT ${_withRowId(_mergeColumns[entry.key]!)} FROM main.${entry.key} '
            'WHERE rowid IN (SELECT value FROM json_each(?)) ORDER BY rowid',
            [jsonEncode(entry.value.toList())],
          ),
        ),
  };
}

// Remove children before parents, then upsert parents first. A delete and
// insert can reuse a rowid. Never use REPLACE: it would cascade to local data.
Iterable<void Function(Database)> _mergeGroups(
  Map<String, _StagedRows> rows,
  Map<String, List<int>> deleted,
) sync* {
  for (final table in _mergeColumns.keys.toList().reversed) {
    final ids = deleted[table];
    if (ids == null) continue;
    for (final batch in _slices(ids)) {
      yield (db) => db.execute(
        'DELETE FROM main.$table WHERE rowid IN (SELECT value FROM json_each(?))',
        [jsonEncode(batch)],
      );
    }
  }
  for (final entry in _mergeColumns.entries) {
    final table = entry.key;
    final changed = rows[table];
    if (changed == null) continue;
    final into = 'main.$table(${_withRowId(entry.value)})';
    final fields = entry.value
        .split(',')
        .map((name) => '$name=excluded.$name')
        .join(',');
    for (final batch in changed.batches) {
      yield (db) {
        _insertBatches(
          db,
          into,
          batch,
          (row) => row,
          suffix: ' ON CONFLICT(rowid) DO UPDATE SET $fields',
        );
        // Chapter payloads are intentionally absent from the in-memory copy.
        // Catalog deletions clear only the newly retired documents' caches.
        if (table == 'library_deleted_documents') {
          final ids = jsonEncode([for (final row in batch) row.last]);
          for (final cache in [
            'document_chapter_cache',
            'document_shared_chapters',
          ]) {
            db.execute(
              'DELETE FROM main.$cache WHERE document_id IN (SELECT value FROM json_each(?))',
              [ids],
            );
          }
        }
      };
    }
  }
}

Iterable<List<T>> _slices<T>(List<T> rows) sync* {
  const size = 8 * _importBatchSize;
  for (var i = 0; i < rows.length; i += size) {
    yield rows.sublist(i, (i + size).clamp(0, rows.length));
  }
}
