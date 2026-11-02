import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('migrates schema version 1 to documents and replicas', () {
    final db = sqlite3.openInMemory();
    db.execute('''CREATE TABLE series (
      id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT, cover_uri TEXT, description TEXT
    )''');
    db.execute('''CREATE TABLE publications (
      id TEXT PRIMARY KEY, series_id TEXT NOT NULL, title TEXT NOT NULL, format TEXT NOT NULL,
      page_count INTEGER NOT NULL, imported_at TEXT NOT NULL, file_path TEXT
    )''');
    db.execute('''CREATE TABLE reading_progress (
      publication_id TEXT PRIMARY KEY, page_index INTEGER NOT NULL, updated_at TEXT NOT NULL
    )''');
    db.execute('''CREATE TABLE annotations (
      id TEXT PRIMARY KEY, publication_id TEXT NOT NULL, page_index INTEGER NOT NULL,
      kind TEXT NOT NULL, body TEXT NOT NULL, region_left REAL, region_top REAL,
      region_right REAL, region_bottom REAL, tags_json TEXT NOT NULL,
      created_at TEXT NOT NULL, updated_at TEXT NOT NULL
    )''');
    db.execute("INSERT INTO series VALUES ('s', 'Series', NULL, NULL, NULL)");
    db.execute(
      "INSERT INTO publications VALUES ('p', 's', 'Vol 1', 'cbz', 10, '2026-01-01T00:00:00Z', '/library/vol.cbz')",
    );
    db.execute(
      "INSERT INTO reading_progress VALUES ('p', 4, '2026-01-02T00:00:00Z')",
    );
    db.execute(
      "INSERT INTO annotations VALUES ('a', 'p', 4, 'pageNote', 'note', NULL, NULL, NULL, NULL, '[]', '2026-01-02T00:00:00Z', '2026-01-02T00:00:00Z')",
    );
    db.execute('PRAGMA user_version = 1');

    migrateComicNotesDatabase(db);

    expect(db.select('PRAGMA user_version').single['user_version'], 11);
    expect(db.select('SELECT id, format, page_count FROM documents').single, {
      'id': 'p',
      'format': 'cbz',
      'page_count': 10,
    });
    expect(
      db.select('SELECT location FROM document_replicas').single['location'],
      '/library/vol.cbz',
    );
    expect(
      db.select('SELECT document_id, page_index FROM reading_progress').single,
      {'document_id': 'p', 'page_index': 4},
    );
    expect(db.select('SELECT document_id, page_id FROM annotations').single, {
      'document_id': 'p',
      'page_id': 'legacy-4',
    });
    migrateComicNotesDatabase(db);
    expect(db.select('SELECT COUNT(*) AS n FROM documents').single['n'], 1);
    db.dispose();
  });

  test('initializes a new database at the current schema version', () {
    final db = sqlite3.openInMemory();

    migrateComicNotesDatabase(db);

    expect(db.select('PRAGMA user_version').single['user_version'], 11);
    expect(
      db.select("SELECT name FROM sqlite_master WHERE name = 'documents'"),
      hasLength(1),
    );
    db.dispose();
  });

  test('runs every migration from a real schema v2 database', () {
    final db = sqlite3.openInMemory();
    migrateComicNotesDatabase(db);
    db.execute('ALTER TABLE document_pages DROP COLUMN locator_json');
    db.execute('DROP TABLE unresolved_annotation_anchors');
    db.execute(
      '''INSERT INTO series
      (id, title, created_at, updated_at) VALUES ('s', 'Series', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p', 's', 'volume', 'Volume', 0)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d', 'cbz', 'Volume', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p', 'd')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('legacy', 'p', 2, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    // Reconstruct the historical schema, including absence of the v5/v6 tables.
    db.execute('DROP TABLE source_accounts');
    db.execute('DROP TABLE offline_operations');
    for (final table in [
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    db.execute('PRAGMA user_version = 2');

    migrateComicNotesDatabase(db);

    expect(db.select('PRAGMA user_version').single['user_version'], 11);
    expect(
      db.select('PRAGMA table_info(document_pages)').map((row) => row['name']),
      contains('locator_json'),
    );
    expect(
      db
          .select(
            "SELECT document_id, page_id FROM annotations WHERE id = 'legacy'",
          )
          .single,
      {'document_id': 'd', 'page_id': 'legacy-2'},
    );
    expect(db.select('SELECT id FROM unresolved_annotation_anchors'), isEmpty);
    db.dispose();
  });

  test('binds unique legacy annotation anchors and parks ambiguous ones', () {
    final db = sqlite3.openInMemory();
    migrateComicNotesDatabase(db);
    db.execute('DROP TABLE unresolved_annotation_anchors');
    db.execute('DROP TABLE source_accounts');
    db.execute('DROP TABLE offline_operations');
    for (final table in [
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    db.execute('PRAGMA user_version = 3');
    db.execute(
      '''INSERT INTO series
      (id, title, created_at, updated_at) VALUES ('s', 'Series', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p', 's', 'volume', 'Volume', 0)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d1', 'cbz', 'Volume', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p', 'd1')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('unique', 'p', 2, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publications
      (id, series_id, type, title, sort_order)
      VALUES ('p2', 's', 'volume', 'Volume 2', 1)''');
    db.execute('''INSERT INTO documents
      (id, format, title, page_count, created_at, updated_at)
      VALUES ('d2', 'cbz', 'Volume 2', 3, 'now', 'now')''');
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p2', 'd2')''');
    db.execute(
      '''INSERT INTO annotations
      (id, publication_id, page_index, kind, body, style_json, tags_json,
       created_at, updated_at)
      VALUES ('ambiguous', 'p2', 1, 'pageNote', 'note', '{}', '[]', 'now', 'now')''',
    );
    db.execute('''INSERT INTO publication_documents
      (publication_id, document_id) VALUES ('p2', 'd1')''');

    migrateComicNotesDatabase(db);

    expect(db.select('PRAGMA user_version').single['user_version'], 11);
    expect(
      db
          .select(
            "SELECT document_id, page_id FROM annotations WHERE id = 'unique'",
          )
          .single,
      {'document_id': 'd1', 'page_id': 'legacy-2'},
    );
    expect(
      db.select('SELECT id FROM annotations WHERE id = \'ambiguous\''),
      isEmpty,
    );
    expect(
      db.select('SELECT id FROM unresolved_annotation_anchors'),
      hasLength(1),
    );
    db.dispose();
  });
}
