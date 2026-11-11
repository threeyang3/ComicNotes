import 'package:sqlite3/sqlite3.dart';

/// Remove objects introduced after the legacy schema used by a test fixture.
void dropCompanionSchema(Database database) {
  database.execute('DROP INDEX IF EXISTS documents_companion_identity');
  database.execute(
    'DROP INDEX IF EXISTS document_companion_publications_recent',
  );
  database.execute('DROP TABLE IF EXISTS document_companion_publications');
  database.execute('DROP TABLE IF EXISTS document_companion_identities');
}
