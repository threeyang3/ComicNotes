import 'package:sqlite3/sqlite3.dart';

/// Remove the schema additions after v31 when rewinding a current fixture.
void dropCompanionSchema(Database database) {
  dropTranslationSchema(database);
  if (database
      .select('PRAGMA table_info(offline_operations)')
      .any((column) => column['name'] == 'location_id')) {
    database.execute('ALTER TABLE offline_operations DROP COLUMN location_id');
  }
  if (database.userVersion >= 34) {
    database.execute('ALTER TABLE publications DROP COLUMN full_title');
    database.execute(
      'ALTER TABLE publications DROP COLUMN custom_display_title',
    );
    database.execute('ALTER TABLE documents DROP COLUMN original_filename');
  }
  database.execute('DROP INDEX IF EXISTS documents_companion_identity');
  database.execute('DROP TABLE IF EXISTS document_companion_publications');
  database.execute('DROP TABLE IF EXISTS document_companion_identities');
}

/// Remove local reading translation tables when rewinding a schema fixture.
void dropTranslationSchema(Database database) {
  dropVocabularySchema(database);
  database.execute('DROP TABLE IF EXISTS translation_ocr_cache');
  database.execute('DROP TABLE IF EXISTS translation_machine_cache');
  database.execute('DROP TABLE IF EXISTS translation_regions');
}

/// Remove saved vocabulary when rewinding a fixture to v36 or earlier.
void dropVocabularySchema(Database database) {
  dropCatalogSchema(database);
  database.execute('DROP TABLE IF EXISTS reading_vocabulary');
}

void dropCatalogSchema(Database database) {
  database.execute('DROP TABLE IF EXISTS catalog_entry_sync');
  database.execute('DROP TABLE IF EXISTS catalog_membership_sync');
  database.execute('DROP TABLE IF EXISTS catalog_previous_memberships');
  database.execute('DROP TABLE IF EXISTS catalog_vocabulary_owners');
  database.execute('DROP INDEX IF EXISTS publication_documents_by_document');
  database.execute('DROP TABLE IF EXISTS catalog_local_annotation_ids');
  database.execute('DROP TABLE IF EXISTS catalog_local_objects');
  database.execute('DROP TABLE IF EXISTS catalog_resources');
  database.execute('DROP TABLE IF EXISTS catalog_entries');
  database.execute('DROP TABLE IF EXISTS catalog_connections');
}
