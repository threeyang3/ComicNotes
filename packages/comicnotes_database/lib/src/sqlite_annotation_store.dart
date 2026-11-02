import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';

class SqliteAnnotationStore implements AnnotationStore {
  SqliteAnnotationStore(Database database) : _database = database {
    migrateComicNotesDatabase(_database);
    // Early migrations retained tags_json without populating its query index.
    // Repair only missing relations, including partially indexed annotations.
    _database.execute(
      '''INSERT OR IGNORE INTO annotation_tags (annotation_id, tag)
      SELECT a.id, trim(j.value) FROM annotations a, json_each(a.tags_json) j
      WHERE j.type = 'text' AND trim(j.value) <> '' AND NOT EXISTS (
        SELECT 1 FROM annotation_tags t
        WHERE t.annotation_id = a.id AND t.tag = trim(j.value)
      )''',
    );
  }

  final Database _database;

  @override
  List<Annotation> query(AnnotationQuery query) {
    final parameters = <Object?>[];
    final where = _where(query, parameters);
    final order = switch (query.sort) {
      AnnotationSort.updatedAt => '${_timestamp('a.updated_at')} DESC, a.id',
      AnnotationSort.createdAt => '${_timestamp('a.created_at')} DESC, a.id',
      AnnotationSort.readingOrder => _readingOrder(query, parameters),
    };
    final rows = _database.select(
      'SELECT a.* FROM annotations a WHERE $where ORDER BY $order LIMIT ? OFFSET ?',
      [...parameters, query.limit, query.offset],
    );
    return rows.map(_decode).toList();
  }

  @override
  int count(AnnotationQuery query) {
    final parameters = <Object?>[];
    final where = _where(query, parameters);
    return _database
            .select(
              'SELECT COUNT(*) AS count FROM annotations a WHERE $where',
              parameters,
            )
            .single['count']
        as int;
  }

  String _where(AnnotationQuery query, List<Object?> parameters) {
    final conditions = <String>[];
    void inValues(String column, Iterable<Object> values) {
      final list = values.toList();
      if (list.isEmpty) {
        conditions.add('0');
      } else {
        conditions.add(
          '$column IN (${List.filled(list.length, '?').join(',')})',
        );
        parameters.addAll(list);
      }
    }

    if (query.documentIds case final ids?) {
      inValues('a.document_id', ids.map((id) => id.value));
    }
    if (query.annotationIds case final ids?) {
      inValues('a.id', ids.map((id) => id.value));
    }
    if (query.pageId case final page?) {
      conditions.add('a.page_id = ?');
      parameters.add(page.value);
    }
    if (query.kinds.isNotEmpty) {
      inValues('a.kind', query.kinds.map((kind) => kind.name));
    }
    if (query.tags.isNotEmpty) {
      if (query.tagMatch == AnnotationTagMatch.all) {
        for (final tag in query.tags) {
          conditions.add(
            'EXISTS (SELECT 1 FROM annotation_tags t '
            'WHERE t.annotation_id = a.id AND t.tag = ?)',
          );
          parameters.add(tag);
        }
      } else {
        conditions.add(
          'EXISTS (SELECT 1 FROM annotation_tags t '
          'WHERE t.annotation_id = a.id AND t.tag IN '
          '(${List.filled(query.tags.length, '?').join(',')}))',
        );
        parameters.addAll(query.tags);
      }
    }
    if (query.text.isNotEmpty) {
      final text = <String>[
        'instr(lower(a.body), ?) > 0',
        'EXISTS (SELECT 1 FROM annotation_tags t WHERE t.annotation_id = a.id '
            'AND instr(lower(t.tag), ?) > 0)',
      ];
      parameters.addAll([query.text, query.text]);
      if (query.sourceMatchDocumentIds.isNotEmpty) {
        text.add(
          'a.document_id IN '
          '(${List.filled(query.sourceMatchDocumentIds.length, '?').join(',')})',
        );
        parameters.addAll(query.sourceMatchDocumentIds.map((id) => id.value));
      }
      conditions.add('(${text.join(' OR ')})');
    }
    return conditions.isEmpty ? '1' : conditions.join(' AND ');
  }

  String _readingOrder(AnnotationQuery query, List<Object?> parameters) {
    final rank = query.documentOrder.isEmpty
        ? ''
        : 'CASE a.document_id ${[for (var index = 0; index < query.documentOrder.length; index++) 'WHEN ? THEN $index'].join(' ')} ELSE ${query.documentOrder.length} END, ';
    parameters.addAll(query.documentOrder.map((id) => id.value));
    return '${rank}a.document_id, COALESCE(a.page_index, 9007199254740992), '
        'COALESCE(a.region_top, 0), COALESCE(a.region_left, 0), '
        '${_timestamp('a.created_at')}, a.id';
  }

  // DateTime emits either three or six fractional digits. Normalize precision
  // before lexical comparison so .000Z sorts before .000001Z.
  String _timestamp(String column) =>
      "(substr($column, 1, 23) || CASE WHEN length($column) = 24 "
      "THEN '000' ELSE substr($column, 24, 3) END)";

  @override
  List<String> recentTags({int limit = 24}) {
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    return _database
        .select(
          '''SELECT t.tag FROM annotation_tags t
      JOIN annotations a ON a.id = t.annotation_id
      GROUP BY t.tag ORDER BY MAX(${_timestamp('a.updated_at')}) DESC, t.tag LIMIT ?''',
          [limit],
        )
        .map((row) => row['tag'] as String)
        .toList();
  }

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
    saveAll([annotation]);
  }

  @override
  void saveAll(Iterable<Annotation> annotations) {
    final notes = annotations.toList();
    _database.execute('SAVEPOINT annotation_batch');
    try {
      for (final note in notes) {
        _save(note);
      }
      _database.execute('RELEASE SAVEPOINT annotation_batch');
    } catch (_) {
      _database.execute('ROLLBACK TO SAVEPOINT annotation_batch');
      _database.execute('RELEASE SAVEPOINT annotation_batch');
      rethrow;
    }
  }

  void _save(Annotation annotation) {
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
        annotation.documentId.value,
        annotation.pageId.value,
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
