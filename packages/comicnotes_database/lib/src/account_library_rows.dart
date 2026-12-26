part of 'sqlite_library_catalog.dart';

/// Detached account projection. Do not fetch paths, credentials, replicas,
/// editorial data or page maps just to discard them during serialization.
final class AccountLibraryRows {
  static const _columns = '''
      s.id AS series_id, s.title AS series_title, s.author,
      s.created_at AS series_created, s.updated_at AS series_updated,
      p.id AS publication_id, p.title AS publication_title,
      p.type, p.number, p.sort_order, p.release_date,
      d.id, d.format, d.title, d.page_count, d.fingerprint,
      d.created_at, d.updated_at, de.label, de.manual
  ''';
  AccountLibraryRows._(Database db, {bool keysOnly = false})
    : _books = db.select(
        '''
        SELECT ${keysOnly ? 's.id AS series_id,p.id AS publication_id,d.id' : _columns}
        FROM documents d
        JOIN publication_documents pd ON d.id=pd.document_id
        JOIN publications p ON p.id=pd.publication_id
        JOIN series s ON s.id=p.series_id
        LEFT JOIN document_editions de ON de.document_id=d.id
        WHERE NOT EXISTS (
          SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id
        )
      ''',
      ),
      _series = db.select('''
        SELECT id FROM series WHERE id NOT IN (${CatalogLocalScope.seriesIdsSql})
      '''),
      _empty = db.select('''
        SELECT id,series_id FROM publications p
        WHERE NOT EXISTS (
          SELECT 1 FROM publication_documents WHERE publication_id=p.id
        ) AND NOT EXISTS (
          SELECT 1 FROM catalog_local_objects o
          WHERE o.kind='publication' AND o.id=p.id
        )
      ''');

  /// The connection belongs exclusively to the worker. The caller compares
  /// the main connection's change counters before publishing these rows.
  static AccountLibraryRows? readFile(String path, String writer) {
    final db = sqlite3.open(path, mode: OpenMode.readOnly);
    try {
      db.execute('BEGIN');
      // A restored or replaced file at the same path can belong to a
      // different library. Check inside the same read transaction.
      final current = db.select(
        'SELECT writer_id FROM personal_data_state WHERE singleton=1',
      );
      if (current.singleOrNull?[0] != writer) return null;
      final rows = AccountLibraryRows._(db);
      db.execute('COMMIT');
      return rows;
    } finally {
      db.dispose();
    }
  }

  final ResultSet _books, _series, _empty;
  Iterable<String> get series => _series.map((row) => row[0] as String);
  Iterable<(String, String)> get unbound =>
      _empty.map((row) => (row[0] as String, row[1] as String));

  /// Read only membership after applying the book and organization writes.
  /// A document linked to a private series is excluded through all its links.
  static ({Set<String> documents, Set<String> series, Set<String> publications})
  _membership(Database db, Set<SeriesId> hidden, Set<String> removed) {
    final rows = AccountLibraryRows._(db, keysOnly: true);
    final privateIds = hidden.map((e) => e.value).toSet();
    final blocked = {
      ...removed,
      if (privateIds.isNotEmpty)
        for (final row in rows._books)
          if (privateIds.contains(row['series_id'])) row['id'] as String,
    };
    final docs = <String>{}, pubs = <String>{};
    for (final row in rows._books) {
      final id = row['id'] as String;
      if (blocked.contains(id)) continue;
      docs.add(id);
      pubs.add(row['publication_id'] as String);
    }
    for (final (id, series) in rows.unbound) {
      if (!privateIds.contains(series)) pubs.add(id);
    }
    return (
      documents: docs,
      series: rows.series.toSet()..removeAll(privateIds),
      publications: pubs,
    );
  }

  Iterable<LibraryEntry> get books sync* {
    final series = <String, Series>{};
    for (final row in _books) {
      final key = row['series_id'] as String;
      final work = series.putIfAbsent(
        key,
        () => Series(
          id: SeriesId(key),
          title: row['series_title'] as String,
          author: row['author'] as String?,
          createdAt: DateTime.parse(row['series_created'] as String),
          updatedAt: DateTime.parse(row['series_updated'] as String),
        ),
      );
      yield LibraryEntry(
        series: work,
        publication: Publication(
          id: PublicationId(row['publication_id'] as String),
          seriesId: work.id,
          title: row['publication_title'] as String,
          type: PublicationType.values.byName(row['type'] as String),
          number: row['number'] as int?,
          sortOrder: row['sort_order'] as int,
          releaseDate: SqliteLibraryCatalog._dateOrNull(
            row['release_date'] as String?,
          ),
        ),
        document: Document(
          id: DocumentId(row['id'] as String),
          format: DocumentFormat.values.byName(row['format'] as String),
          title: row['title'] as String?,
          pageCount: row['page_count'] as int,
          fingerprint: row['fingerprint'] as String?,
          createdAt: DateTime.parse(row['created_at'] as String),
          updatedAt: DateTime.parse(row['updated_at'] as String),
        ),
        edition: row['label'] as String?,
        editionIsManual: row['manual'] == 1,
      );
    }
  }
}
