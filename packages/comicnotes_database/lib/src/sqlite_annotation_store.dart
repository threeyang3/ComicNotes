import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';

class SqliteAnnotationStore implements AnnotationStore {
  SqliteAnnotationStore(Database database) : _database = database {
    migrateComicNotesDatabase(_database);
  }

  final Database _database;

  @override
  List<Annotation> forPublication(Object publicationId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
      WHERE publication_id = ? ORDER BY page_index, created_at, id''',
      [publicationId.toString()],
    );
    return rows.map(_decode).toList();
  }

  @override
  List<Annotation> forDocument(Object documentId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
      WHERE document_id = ? ORDER BY page_index, created_at, id''',
      [documentId.toString()],
    );
    return rows.map(_decode).toList();
  }

  @override
  List<Annotation> forPage(Object documentId, Object pageId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
      WHERE document_id = ? AND page_id = ? ORDER BY created_at, id''',
      [asDocumentId(documentId).value, asPageId(pageId).value],
    );
    return rows.map(_decode).toList();
  }

  @override
  void save(Annotation annotation) {
    final region = annotation.region;
    _database.execute(
      '''INSERT INTO annotations (
      id, document_id, page_id, publication_id, page_index, kind, body,
      region_left, region_top, region_right, region_bottom, style_json,
      coordinate_space_version, tags_json, created_at, updated_at
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id,
      page_id=excluded.page_id, publication_id=excluded.publication_id,
      page_index=excluded.page_index, kind=excluded.kind, body=excluded.body,
      region_left=excluded.region_left, region_top=excluded.region_top,
      region_right=excluded.region_right, region_bottom=excluded.region_bottom,
      style_json=excluded.style_json, coordinate_space_version=excluded.coordinate_space_version,
      tags_json=excluded.tags_json, updated_at=excluded.updated_at''',
      [
        annotation.id.value,
        annotation.documentId?.value,
        annotation.pageId?.value,
        annotation.publicationId?.value,
        annotation.pageIndex,
        annotation.kind.name,
        annotation.body,
        region?.left,
        region?.top,
        region?.right,
        region?.bottom,
        jsonEncode(annotation.style.toJson()),
        annotation.coordinateSpaceVersion,
        jsonEncode(annotation.tags),
        annotation.createdAt.toUtc().toIso8601String(),
        annotation.updatedAt.toUtc().toIso8601String(),
      ],
    );
    _database.execute('DELETE FROM annotation_tags WHERE annotation_id = ?', [
      annotation.id.value,
    ]);
    for (final tag in annotation.tags) {
      _database.execute(
        'INSERT INTO annotation_tags (annotation_id, tag) VALUES (?, ?)',
        [annotation.id.value, tag],
      );
    }
  }

  @override
  void delete(Object annotationId) {
    _database.execute('DELETE FROM annotations WHERE id = ?', [
      annotationId.toString(),
    ]);
  }

  Annotation _decode(Row row) => Annotation.fromJson({
    'id': row['id'],
    'documentId': row['document_id'],
    'pageId': row['page_id'],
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
    'style': jsonDecode(row['style_json'] as String),
    'coordinateSpaceVersion': row['coordinate_space_version'],
    'tags': jsonDecode(row['tags_json'] as String),
    'createdAt': row['created_at'],
    'updatedAt': row['updated_at'],
  });
}
