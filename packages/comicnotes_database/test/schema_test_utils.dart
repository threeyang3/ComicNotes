import 'package:sqlite3/sqlite3.dart';

/// Remove the current companion schema before rewinding a test fixture to a
/// pre-v32 database version.
void dropCompanionSchema(Database database) {
  database.execute('DROP INDEX IF EXISTS documents_companion_identity');
  database.execute('DROP TABLE IF EXISTS document_companion_publications');
  database.execute('DROP TABLE IF EXISTS document_companion_identities');
}
