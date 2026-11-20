import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';

final class SqliteDocumentStore
    implements
        DocumentStore,
        DocumentReplicaStore,
        BatchDocumentReplicaQueries {
  SqliteDocumentStore(Database database) : _database = database {
    migrateComicNotesDatabase(_database);
    _database.execute('PRAGMA foreign_keys = ON');
  }

  final Database _database;

  bool usesDatabase(Database database) => identical(_database, database);

  @override
  Document? documentById(DocumentId documentId) {
    final rows = _database.select(
      'SELECT * FROM documents WHERE id = ? LIMIT 1',
      [documentId.value],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final pages = _pagesForDocument(documentId.value);
    return Document(
      id: documentId,
      format: DocumentFormat.values.byName(row['format'] as String),
      title: row['title'] as String?,
      originalFilename: row['original_filename'] as String?,
      pageCount: row['page_count'] as int,
      preparationError: row['preparation_error'] as String?,
      expectedRemoteSize: row['expected_remote_size'] as int?,
      expectedRemoteRevision: row['expected_remote_revision'] as String?,
      fingerprint: row['fingerprint'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
      pages: pages,
    );
  }

  @override
  List<DocumentReplica> replicasForDocument(DocumentId documentId) => [
    for (final row in _database.select(
      '''SELECT * FROM document_replicas
         WHERE document_id = ? ORDER BY updated_at DESC, id''',
      [documentId.value],
    ))
      _replicaFromRow(row),
  ];

  @override
  Map<DocumentId, List<DocumentReplica>> replicasForDocuments(
    Set<DocumentId> documentIds,
  ) {
    if (documentIds.isEmpty) return {};
    final result = <DocumentId, List<DocumentReplica>>{};
    for (final row in _database.select(
      '''SELECT * FROM document_replicas
        WHERE document_id IN (SELECT value FROM json_each(?))
        ORDER BY updated_at DESC, id''',
      [
        jsonEncode([for (final id in documentIds) id.value]),
      ],
    )) {
      final replica = _replicaFromRow(row);
      result.putIfAbsent(replica.documentId, () => []).add(replica);
    }
    return result;
  }

  @override
  void saveReplica(DocumentReplica replica) {
    _database.execute(
      '''INSERT INTO document_replicas
         (id, document_id, source_id, location, kind, availability,
          fingerprint, cached_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           document_id=excluded.document_id,
           source_id=excluded.source_id,
           location=excluded.location,
           kind=excluded.kind,
           availability=excluded.availability,
           fingerprint=excluded.fingerprint,
           cached_at=excluded.cached_at,
           updated_at=excluded.updated_at''',
      [
        replica.id.value,
        replica.documentId.value,
        replica.sourceId.value,
        replica.location,
        replica.kind.name,
        replica.availability.name,
        replica.fingerprint,
        replica.cachedAt?.toUtc().toIso8601String(),
        replica.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  @override
  void removeReplica(DocumentReplicaId replicaId) {
    _database.execute('DELETE FROM document_replicas WHERE id = ?', [
      replicaId.value,
    ]);
  }

  DocumentReplica _replicaFromRow(Row row) => DocumentReplica(
    id: DocumentReplicaId(row['id'] as String),
    documentId: DocumentId(row['document_id'] as String),
    sourceId: SourceId(row['source_id'] as String),
    locator: SourceLocator(row['location'] as String),
    kind: DocumentReplicaKind.values.byName(row['kind'] as String),
    availability: DocumentAvailability.values.byName(
      row['availability'] as String,
    ),
    fingerprint: row['fingerprint'] as String?,
    cachedAt: _dateOrNull(row['cached_at'] as String?),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );

  List<DocumentPage> _pagesForDocument(String documentId) => [
    for (final row in _database.select(
      '''SELECT * FROM document_pages WHERE document_id = ?
         AND locator_json IS NOT NULL ORDER BY page_index''',
      [documentId],
    ))
      DocumentPage(
        id: PageId(row['page_id'] as String),
        pageIndex: row['page_index'] as int,
        sourceName: row['source_name'] as String,
        fingerprint: row['fingerprint'] as String?,
        locator: SourcePageLocator.fromJson(
          Map<String, Object?>.from(
            jsonDecode(row['locator_json'] as String) as Map,
          ),
        ),
      ),
  ];

  static DateTime? _dateOrNull(String? value) =>
      value == null ? null : DateTime.tryParse(value);
}
