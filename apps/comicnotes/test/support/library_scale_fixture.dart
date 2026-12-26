import 'package:sqlite3/sqlite3.dart';

// Keep the fixture and the production browse query in SQLite. Importing files,
// parsing archives and rendering covers are outside these measurements.
void seedScaleLibrary(Database db) {
  db.execute('''
    WITH RECURSIVE works(i) AS (
      VALUES(0) UNION ALL SELECT i + 1 FROM works WHERE i < 999
    )
    INSERT INTO series (id, title, author, created_at, updated_at)
    SELECT printf('%03d', i), printf('星海 Atlas %03d', i), '作者 ' || (i % 50),
           '2025-01-01T00:00:00Z', '2025-01-01T00:00:00Z' FROM works;

    WITH RECURSIVE volumes(v) AS (
      VALUES(1) UNION ALL SELECT v + 1 FROM volumes WHERE v < 10
    )
    INSERT INTO publications (id, series_id, type, title, number, sort_order)
    SELECT printf('%s-%02d', id, v), id, 'volume', '第 ' || v || ' 卷', v, v
      FROM series CROSS JOIN volumes;

    INSERT INTO documents (id, format, original_filename, page_count, created_at, updated_at)
    SELECT id, 'cbz', id || '.cbz', 120,
           datetime('2025-01-01', (series_id * 10 + number) || ' minutes') || 'Z',
           '2025-02-01T00:00:00Z' FROM publications;
    INSERT INTO publication_documents (publication_id, document_id)
    SELECT id, id FROM publications;

    -- Even-numbered works have two completed volumes and one in progress.
    INSERT INTO reading_progress (document_id, page_index, completed, updated_at)
    SELECT id, CASE WHEN number < 3 THEN 119 ELSE 42 END, number < 3,
           datetime('2025-03-01', ((999 - series_id) * 10 + number) || ' minutes') || 'Z'
      FROM publications WHERE series_id % 2 = 0 AND number <= 3;

    INSERT INTO shelves (id, title, created_at)
    VALUES ('pick', '选集', '2025-01-01T00:00:00Z');
    INSERT INTO shelf_series (shelf_id, series_id)
    SELECT 'pick', id FROM series WHERE id % 10 = 0;
  ''');
}
