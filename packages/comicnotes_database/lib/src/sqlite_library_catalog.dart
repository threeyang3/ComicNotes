import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';

class SqliteLibraryCatalog implements LibraryCatalog {
  SqliteLibraryCatalog(Database database) : _database = database {
    _database.execute('PRAGMA foreign_keys = ON');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS series (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        author TEXT,
        cover_uri TEXT,
        description TEXT
      )
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS publications (
        id TEXT PRIMARY KEY,
        series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
        title TEXT NOT NULL,
        format TEXT NOT NULL,
        page_count INTEGER NOT NULL CHECK(page_count > 0),
        imported_at TEXT NOT NULL,
        file_path TEXT
      )
    ''');
    _database.execute('''
      CREATE TABLE IF NOT EXISTS reading_progress (
        publication_id TEXT PRIMARY KEY REFERENCES publications(id) ON DELETE CASCADE,
        page_index INTEGER NOT NULL CHECK(page_index >= 0),
        updated_at TEXT NOT NULL
      )
    ''');
  }

  final Database _database;

  @override
  List<LibraryEntry> get entries {
    final rows = _database.select('''
      SELECT s.id AS series_id, s.title AS series_title, s.author,
             s.cover_uri, s.description, p.id AS publication_id,
             p.title AS publication_title, p.format, p.page_count,
             p.imported_at, p.file_path, rp.page_index, rp.updated_at
      FROM publications p
      JOIN series s ON s.id = p.series_id
      LEFT JOIN reading_progress rp ON rp.publication_id = p.id
      ORDER BY COALESCE(rp.updated_at, p.imported_at) DESC, p.title COLLATE NOCASE
    ''');
    return [
      for (final row in rows)
        LibraryEntry(
          series: Series(
            id: EntityId(row['series_id'] as String),
            title: row['series_title'] as String,
            author: row['author'] as String?,
            coverUri: _uriOrNull(row['cover_uri'] as String?),
            description: row['description'] as String?,
          ),
          publication: Publication(
            id: EntityId(row['publication_id'] as String),
            seriesId: EntityId(row['series_id'] as String),
            title: row['publication_title'] as String,
            format: DocumentFormat.values.byName(row['format'] as String),
            pageCount: row['page_count'] as int,
            importedAt: DateTime.parse(row['imported_at'] as String),
            filePath: row['file_path'] as String?,
          ),
          progress: row['page_index'] == null
              ? null
              : ReadingProgress(
                  publicationId: EntityId(row['publication_id'] as String),
                  pageIndex: row['page_index'] as int,
                  updatedAt: DateTime.parse(row['updated_at'] as String),
                ),
        ),
    ];
  }

  @override
  void add(LibraryEntry entry) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      _database.execute(
        '''INSERT INTO series (id, title, author, cover_uri, description)
           VALUES (?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET title=excluded.title, author=excluded.author,
             cover_uri=excluded.cover_uri, description=excluded.description''',
        [
          entry.series.id.value,
          entry.series.title,
          entry.series.author,
          entry.series.coverUri?.toString(),
          entry.series.description,
        ],
      );
      _database.execute(
        '''INSERT INTO publications
             (id, series_id, title, format, page_count, imported_at, file_path)
           VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(id) DO UPDATE SET series_id=excluded.series_id,
             title=excluded.title, format=excluded.format,
             page_count=excluded.page_count, file_path=excluded.file_path''',
        [
          entry.publication.id.value,
          entry.publication.seriesId.value,
          entry.publication.title,
          entry.publication.format.name,
          entry.publication.pageCount,
          entry.publication.importedAt.toUtc().toIso8601String(),
          entry.publication.filePath,
        ],
      );
      if (entry.progress case final progress?) updateProgress(progress);
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void updateProgress(ReadingProgress progress) {
    _database.execute(
      '''INSERT INTO reading_progress (publication_id, page_index, updated_at)
         VALUES (?, ?, ?)
         ON CONFLICT(publication_id) DO UPDATE SET
           page_index=excluded.page_index, updated_at=excluded.updated_at''',
      [
        progress.publicationId.value,
        progress.pageIndex,
        progress.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  void close() => _database.dispose();

  static Uri? _uriOrNull(String? value) =>
      value == null ? null : Uri.tryParse(value);
}
