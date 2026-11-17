import 'package:sqlite3/sqlite3.dart';

/// IDs that the legacy synchronization contract must neither publish nor
/// overwrite. Querying the empty resource table has no network side effects.
final class CatalogLocalScope {
  CatalogLocalScope(Database db)
    : documents = {
        for (final row in db.select(
          'SELECT document_id FROM catalog_resources',
        ))
          row['document_id'] as String,
      },
      publications = {
        for (final row in db.select('''
          SELECT o.id FROM catalog_local_objects o WHERE o.kind='publication'
          AND NOT EXISTS (
            SELECT 1 FROM publication_documents pd
            WHERE pd.publication_id=o.id AND NOT EXISTS (
              SELECT 1 FROM catalog_resources r WHERE r.document_id=pd.document_id
            )
          )'''))
          row['id'] as String,
      },
      series = {
        for (final row in db.select('''
          SELECT o.id FROM catalog_local_objects o WHERE o.kind='series'
          AND NOT EXISTS (
            SELECT 1 FROM publications p JOIN publication_documents pd
              ON pd.publication_id=p.id
            WHERE p.series_id=o.id AND NOT EXISTS (
              SELECT 1 FROM catalog_resources r WHERE r.document_id=pd.document_id
            )
          )'''))
          row['id'] as String,
      };

  final Set<String> documents;
  final Set<String> publications;
  final Set<String> series;

  bool excludes(String table, Map<String, Object?> row) =>
      documents.contains(
        table == 'documents' ? row['id'] : row['document_id'],
      ) ||
      publications.contains(
        table == 'publications' ? row['id'] : row['publication_id'],
      ) ||
      series.contains(table == 'series' ? row['id'] : row['series_id']);
}
