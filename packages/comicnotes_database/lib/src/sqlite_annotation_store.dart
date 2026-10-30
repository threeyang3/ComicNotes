import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:sqlite3/sqlite3.dart';

class SqliteAnnotationStore implements AnnotationStore {
  SqliteAnnotationStore(Database database) : _database = database {
    _database.execute('''
      CREATE TABLE IF NOT EXISTS annotations (
        id TEXT PRIMARY KEY,
        publication_id TEXT NOT NULL,
        page_index INTEGER NOT NULL CHECK(page_index >= 0),
        kind TEXT NOT NULL,
        body TEXT NOT NULL,
        region_left REAL,
        region_top REAL,
        region_right REAL,
        region_bottom REAL,
        tags_json TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK ((kind = 'region') = (region_left IS NOT NULL))
      )
    ''');
  }

  final Database _database;

  @override
  List<Annotation> forPublication(String publicationId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
         WHERE publication_id = ?
         ORDER BY page_index, created_at, id''',
      [publicationId],
    );
    return rows.map(_decode).toList();
  }

  @override
  void save(Annotation annotation) {
    final region = annotation.region;
    _database.execute(
      '''INSERT INTO annotations (
           id, publication_id, page_index, kind, body,
           region_left, region_top, region_right, region_bottom,
           tags_json, created_at, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           publication_id=excluded.publication_id,
           page_index=excluded.page_index,
           kind=excluded.kind,
           body=excluded.body,
           region_left=excluded.region_left,
           region_top=excluded.region_top,
           region_right=excluded.region_right,
           region_bottom=excluded.region_bottom,
           tags_json=excluded.tags_json,
           updated_at=excluded.updated_at''',
      [
        annotation.id,
        annotation.publicationId,
        annotation.pageIndex,
        annotation.kind.name,
        annotation.body,
        region?.left,
        region?.top,
        region?.right,
        region?.bottom,
        jsonEncode(annotation.tags),
        annotation.createdAt.toUtc().toIso8601String(),
        annotation.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  @override
  void delete(String annotationId) {
    _database.execute('DELETE FROM annotations WHERE id = ?', [annotationId]);
  }

  Annotation _decode(Row row) => Annotation.fromJson({
    'id': row['id'],
    'publicationId': row['publication_id'],
    'pageIndex': row['page_index'],
    'kind': row['kind'],
    'body': row['body'],
    'region': row['region_left'] == null
        ? null
        : {
            'left': row['region_left'],
            'top': row['region_top'],
            'right': row['region_right'],
            'bottom': row['region_bottom'],
          },
    'tags': jsonDecode(row['tags_json'] as String),
    'createdAt': row['created_at'],
    'updatedAt': row['updated_at'],
  });
}
