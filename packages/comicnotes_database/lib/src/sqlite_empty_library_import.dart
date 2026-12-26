part of 'sqlite_library_catalog.dart';

// Most imported rows have at most ten columns. Wider rows are capped below.
const _importBatchSize = 96;

// SQLite stores text as UTF-8. Do not assume distinct Dart strings produce
// distinct keys when they contain a NUL or an unpaired surrogate.
final _unsafeImportId = RegExp(r'[\u0000\uD800-\uDFFF]', unicode: true);

/// Called inside mergeLibraryEntries' savepoint, without remote references.
/// Prove that *every* row would take the new-document branch before inserting
/// anything. Otherwise the normal merge must see the entire original batch.
bool _insertIntoEmptyLibrary(Database db, List<LibraryEntry> incoming) {
  if (db.select('''
    SELECT 1 WHERE NOT EXISTS (SELECT 1 FROM series)
      AND NOT EXISTS (SELECT 1 FROM publications)
      AND NOT EXISTS (SELECT 1 FROM documents)
      AND NOT EXISTS (SELECT 1 FROM publication_documents)
      AND NOT EXISTS (SELECT 1 FROM catalog_resources)
      AND NOT EXISTS (SELECT 1 FROM catalog_local_objects)
      AND NOT EXISTS (SELECT 1 FROM library_deleted_documents)
      AND NOT EXISTS (SELECT 1 FROM library_synced_aliases)
      AND NOT EXISTS (SELECT 1 FROM library_synced_documents)
      AND NOT EXISTS (SELECT 1 FROM library_remote_replicas)
      AND NOT EXISTS (SELECT 1 FROM library_remote_relocations)
      AND NOT EXISTS (SELECT 1 FROM library_import_locations)
      AND NOT EXISTS (SELECT 1 FROM library_baidu_uploads)
      AND NOT EXISTS (SELECT 1 FROM document_editions)
  ''').isEmpty) {
    return false;
  }

  final entries = List<LibraryEntry>.of(incoming, growable: false);
  final series = <String, Series>{};
  final publications = <String>{};
  final documents = <String>{};
  final versions = <(DocumentFormat, String, int)>{};
  final editions = <LibraryEntry>[];
  for (final entry in entries) {
    final s = entry.series;
    final p = entry.publication;
    final d = entry.document;
    if (entry.baiduUpload != null ||
        entry.originLocations.isNotEmpty ||
        d.pageCount < 0 ||
        p.seriesId != s.id ||
        _unsafeImportId.hasMatch(s.id.value) ||
        _unsafeImportId.hasMatch(p.id.value) ||
        _unsafeImportId.hasMatch(d.id.value) ||
        !publications.add(p.id.value) ||
        !documents.add(d.id.value)) {
      return false;
    }
    // With equal creation times the first record wins, just as it does in
    // _insertSyncedEntry. Other collisions need the legacy mirror IDs.
    final first = series[s.id.value] ??= s;
    if (!first.createdAt.isAtSameMomentAs(s.createdAt)) return false;
    if (SqliteLibraryCatalog._canMatchDocument(d) &&
        !versions.add((d.format, d.fingerprint!, d.pageCount))) {
      return false;
    }
    if (entry.edition != null || entry.editionIsManual) editions.add(entry);
  }

  // Keep insertion order within each table, including series browse rowids.
  // Only materialize metadata, never the sender's file access or cover paths.
  _insertBatches(
    db,
    'series(id,title,sort_title,original_title,author,description,publication_status,created_at,updated_at)',
    series.values.toList(growable: false),
    (s) => [
      s.id.value,
      s.title,
      s.sortTitle,
      s.originalTitle,
      s.author,
      s.description,
      s.publicationStatus.name,
      s.createdAt.toUtc().toIso8601String(),
      s.updatedAt.toUtc().toIso8601String(),
    ],
  );
  _insertBatches(
    db,
    'publications(id,series_id,type,title,sort_order,number,release_date)',
    entries,
    (entry) {
      final p = entry.publication;
      return [
        p.id.value,
        p.seriesId.value,
        p.type.name,
        p.title,
        p.sortOrder,
        p.number,
        p.releaseDate?.toUtc().toIso8601String(),
      ];
    },
  );
  _insertBatches(
    db,
    'documents(id,format,title,page_count,fingerprint,created_at,updated_at)',
    entries,
    (entry) {
      final d = entry.document;
      return [
        d.id.value,
        d.format.name,
        d.title ?? entry.publication.title,
        d.pageCount,
        d.fingerprint,
        d.createdAt.toUtc().toIso8601String(),
        d.updatedAt.toUtc().toIso8601String(),
      ];
    },
  );
  _insertBatches(
    db,
    'publication_documents(publication_id,document_id,sort_order)',
    entries,
    (e) => [e.publication.id.value, e.document.id.value, 0],
  );
  _insertBatches(
    db,
    'library_synced_documents(document_id)',
    entries,
    (e) => [e.document.id.value],
  );
  _insertBatches(
    db,
    'document_editions(document_id,label,manual)',
    editions,
    (e) => [
      e.document.id.value,
      normalizeDocumentEdition(e.edition),
      e.editionIsManual ? 1 : 0,
    ],
  );
  return true;
}

/// Prepare once for all full batches, plus one smaller statement for the tail.
void _insertBatches<T>(
  Database db,
  String target,
  List<T> rows,
  List<Object?> Function(T) values, {
  String suffix = '',
}) {
  if (rows.isEmpty) return;
  final width = values(rows.first).length;
  // Some SQLite builds still use the historical limit of 999 parameters.
  final limit = 999 ~/ width;
  final size = limit < _importBatchSize ? limit : _importBatchSize;
  final tuple = '(${List.filled(width, '?').join(',')})';
  var index = 0;
  void write(int size, int batches) {
    if (batches == 0) return;
    final statement = db.prepare(
      'INSERT INTO $target VALUES ${List.filled(size, tuple).join(',')}$suffix',
    );
    try {
      for (var batch = 0; batch < batches; batch++) {
        statement.execute([
          for (var i = 0; i < size; i++) ...values(rows[index++]),
        ]);
      }
    } finally {
      statement.dispose();
    }
  }

  write(size, rows.length ~/ size);
  final tail = rows.length % size;
  if (tail != 0) write(tail, 1);
}
