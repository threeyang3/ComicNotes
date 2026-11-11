import 'package:sqlite3/sqlite3.dart';

import 'schema_v31.dart' as legacy;

const comicNotesSchemaVersion = 32;

/// Historical migrations remain unchanged in schema_v31.dart. Each completed
/// stage is a valid schema; a v32 failure leaves a recoverable v31 database.
void migrateComicNotesDatabase(Database database) {
  var version =
      database.select('PRAGMA user_version').single['user_version'] as int;
  if (version > comicNotesSchemaVersion) {
    throw StateError('Database schema $version is newer than this application');
  }
  if (version == comicNotesSchemaVersion) return;
  if (version < legacy.comicNotesSchemaVersion) {
    legacy.migrateComicNotesDatabase(database);
    version =
        database.select('PRAGMA user_version').single['user_version'] as int;
  }
  if (version != 31)
    throw StateError('Unexpected companion migration baseline');
  database.execute('BEGIN IMMEDIATE');
  try {
    database.execute('''CREATE TABLE document_companion_publications (
      operation_id TEXT PRIMARY KEY,
      document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
      source_id TEXT NOT NULL,
      locator TEXT NOT NULL,
      comic_path TEXT NOT NULL,
      source_stamp TEXT NOT NULL,
      file_sha256 TEXT NOT NULL,
      library_revision TEXT NOT NULL,
      library_fields TEXT NOT NULL,
      filename TEXT NOT NULL,
      revision TEXT NOT NULL,
      parents TEXT NOT NULL,
      payload TEXT NOT NULL,
      state TEXT NOT NULL CHECK(state IN ('prepared','publishing','verified','failed','conflict')),
      error TEXT,
      updated_at TEXT NOT NULL
    )''');
    database.execute(
      '''CREATE INDEX document_companion_publications_recent
      ON document_companion_publications(document_id,source_id,locator,updated_at)''',
    );
    database.execute('''CREATE INDEX documents_companion_identity
      ON documents(format,fingerprint,page_count)''');
    database.execute('''CREATE TABLE document_companion_identities (
      document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
      fingerprint TEXT NOT NULL,
      identity_json TEXT NOT NULL,
      verified_at TEXT NOT NULL,
      PRIMARY KEY(document_id,fingerprint)
    )''');
    database.execute('PRAGMA user_version = 32');
    database.execute('COMMIT');
  } catch (_) {
    database.execute('ROLLBACK');
    rethrow;
  } finally {
    database.execute('PRAGMA foreign_keys = ON');
  }
}
