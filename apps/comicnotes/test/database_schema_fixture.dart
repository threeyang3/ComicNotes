import 'package:sqlite3/sqlite3.dart';

/// Remove objects introduced after the legacy schema used by a test fixture.
void dropCompanionSchema(Database database) {
  if (database
      .select('PRAGMA table_info(offline_operations)')
      .any((column) => column['name'] == 'location_id')) {
    database.execute('ALTER TABLE offline_operations DROP COLUMN location_id');
  }
  database.execute('ALTER TABLE publications DROP COLUMN full_title');
  database.execute('ALTER TABLE publications DROP COLUMN custom_display_title');
  database.execute('ALTER TABLE documents DROP COLUMN original_filename');
  database.execute('DROP INDEX IF EXISTS documents_companion_identity');
  database.execute(
    'DROP INDEX IF EXISTS document_companion_publications_recent',
  );
  database.execute('DROP TABLE IF EXISTS document_companion_publications');
  database.execute('DROP TABLE IF EXISTS document_companion_identities');
}
