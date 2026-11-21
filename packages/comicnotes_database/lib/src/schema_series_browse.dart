import 'package:sqlite3/sqlite3.dart';

/// Revision rows change in the same transaction as the data they describe.
/// SQLite listeners can match a row ID without querying from an update hook.
void createSeriesBrowseRevisions(Database database) {
  database.execute('''
    CREATE TABLE IF NOT EXISTS series_browse_revisions (
      series_id TEXT NOT NULL UNIQUE REFERENCES series(id) ON DELETE CASCADE,
      revision INTEGER NOT NULL DEFAULT 0
    )
  ''');
  database.execute('''
    INSERT OR IGNORE INTO series_browse_revisions(series_id) SELECT id FROM series
  ''');
  database.execute('''
    CREATE TRIGGER IF NOT EXISTS series_browse_insert_series AFTER INSERT ON series
    BEGIN
      INSERT OR IGNORE INTO series_browse_revisions(series_id) VALUES (NEW.id);
    END
  ''');
  _track(database, 'series', (row) => 'SELECT $row.id', includeInsert: false);
  _track(database, 'publications', (row) => 'SELECT $row.series_id');
  _track(
    database,
    'publication_documents',
    (row) => 'SELECT series_id FROM publications WHERE id=$row.publication_id',
  );
  // Keep these inputs aligned with the series summary and its storage view.
  for (final table in [
    'documents',
    'document_editions',
    'document_editorial_state',
    'document_replicas',
    'reading_progress',
    'document_read_overrides',
    'library_synced_documents',
    'library_baidu_uploads',
    'library_import_locations',
    'library_remote_replicas',
    'offline_operations',
  ]) {
    final column = table == 'documents' ? 'id' : 'document_id';
    _track(
      database,
      table,
      (row) =>
          '''
        SELECT p.series_id FROM publication_documents pd
        JOIN publications p ON p.id=pd.publication_id
        WHERE pd.document_id=$row.$column
      ''',
      updateColumns: table == 'offline_operations'
          ? ['document_id', 'phase', 'owns_final']
          : const [],
    );
  }
}

/// Track committed menu changes, including imports and cascading deletes.
void createShelfBrowseRevision(Database database) {
  database.execute('''
    CREATE TABLE IF NOT EXISTS shelf_browse_revision (
      singleton INTEGER PRIMARY KEY CHECK(singleton=1),
      revision INTEGER NOT NULL
    )
  ''');
  database.execute('INSERT OR IGNORE INTO shelf_browse_revision VALUES (1,0)');
  for (final table in ['shelves', 'shelf_series']) {
    for (final operation in ['INSERT', 'DELETE', 'UPDATE']) {
      database.execute('''
        CREATE TRIGGER IF NOT EXISTS shelf_browse_${operation.toLowerCase()}_$table
        AFTER $operation ON $table
        BEGIN
          UPDATE shelf_browse_revision SET revision=revision+1 WHERE singleton=1;
        END
      ''');
    }
  }
}

void _track(
  Database database,
  String table,
  String Function(String row) affectedSeries, {
  bool includeInsert = true,
  List<String> updateColumns = const [],
}) {
  for (final operation in [if (includeInsert) 'INSERT', 'DELETE', 'UPDATE']) {
    final selector = [
      if (operation != 'INSERT') affectedSeries('OLD'),
      if (operation != 'DELETE') affectedSeries('NEW'),
    ].join(' UNION ');
    final guard = operation == 'UPDATE' && updateColumns.isNotEmpty
        ? 'WHEN ${updateColumns.map((column) => 'OLD.$column IS NOT NEW.$column').join(' OR ')}'
        : '';
    database.execute('''
      CREATE TRIGGER IF NOT EXISTS series_browse_${operation.toLowerCase()}_$table
      AFTER $operation ON $table $guard
      BEGIN
        UPDATE series_browse_revisions SET revision=revision+1
        WHERE series_id IN ($selector);
      END
    ''');
  }
}
