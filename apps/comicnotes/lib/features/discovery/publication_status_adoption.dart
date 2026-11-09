import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'serialization_status.dart';

/// Both providers use the same precedence, so refresh order cannot change the
/// result: manual choice, confirmed article evidence, then Bangumi evidence.
bool adoptPublicationStatus(Database db, String seriesId) {
  if (db.select(
    "SELECT 1 FROM series_field_locks WHERE series_id=? AND field='publication_status'",
    [seriesId],
  ).isNotEmpty) {
    return false;
  }
  Map<String, dynamic>? data(String table) {
    final row = db.select('SELECT data FROM $table WHERE series_id=?', [
      seriesId,
    ]).firstOrNull;
    return row == null
        ? null
        : jsonDecode(row['data'] as String) as Map<String, dynamic>;
  }

  final wiki = data('series_wikipedia_publication');
  final articleStatus = wiki?['pageId'] == null
      ? PublicationStatus.unknown
      : SerializationEvidence.fromJson(wiki?['serialization'])?.status ??
            PublicationStatus.unknown;
  final status = articleStatus != PublicationStatus.unknown
      ? articleStatus
      : PublicationStatus.fromName(
          data('series_metadata')?['publicationStatus'],
        );
  db.execute(
    'UPDATE series SET publication_status=? WHERE id=? AND publication_status!=?',
    [status.name, seriesId, status.name],
  );
  return db.updatedRows > 0;
}
