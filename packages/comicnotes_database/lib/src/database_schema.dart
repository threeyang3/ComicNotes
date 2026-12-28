import 'package:sqlite3/sqlite3.dart';

import 'schema_v31.dart' as legacy;
import 'schema_series_browse.dart';

const comicNotesSchemaVersion = 46;

/// Each committed stage is independently recoverable. No historic record or
/// whole-file verification proof is deleted by the sampled-evidence upgrade.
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
  if (version == 31) {
    _migrate(database, 32, () {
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
    });
    version = 32;
  }
  if (version == 32) {
    _migrate(database, 33, () {
      database.execute('''ALTER TABLE document_companion_identities
      ADD COLUMN sample_json TEXT''');
      database.execute('''ALTER TABLE document_companion_publications
      ADD COLUMN verification_kind TEXT NOT NULL DEFAULT 'full-v1'
      CHECK(verification_kind IN ('full-v1','sampled-v1'))''');
      database.execute('''ALTER TABLE document_companion_publications
      ADD COLUMN evidence_digest TEXT''');
    });
    version = 33;
  }
  if (version == 33) {
    _migrate(database, 34, () {
      database.execute('ALTER TABLE publications ADD COLUMN full_title TEXT');
      database.execute(
        'ALTER TABLE publications ADD COLUMN custom_display_title INTEGER NOT NULL DEFAULT 0',
      );
      database.execute(
        'ALTER TABLE documents ADD COLUMN original_filename TEXT',
      );
    });
    version = 34;
  }
  if (version == 34) {
    _migrate(database, 35, () {
      database.execute(
        '''ALTER TABLE offline_operations ADD COLUMN location_id TEXT
        CHECK(location_id IS NULL OR (
          length(location_id) = 36
          AND substr(location_id, 9, 1) = '-'
          AND substr(location_id, 14, 1) = '-'
          AND substr(location_id, 19, 1) = '-'
          AND substr(location_id, 24, 1) = '-'
          AND length(replace(location_id, '-', '')) = 32
          AND location_id NOT GLOB '*[^0-9a-f-]*'
        ))''',
      );
    });
    version = 35;
  }
  if (version == 35) {
    _migrate(database, 36, () {
      // Reading translations are device-local. These tables deliberately do not
      // participate in annotation sync or remote document sidecars.
      database.execute('''CREATE TABLE IF NOT EXISTS translation_ocr_cache (
        cache_key TEXT PRIMARY KEY,
        scope_key TEXT NOT NULL,
        blocks_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS translation_regions (
        scope_key TEXT NOT NULL,
        block_id TEXT NOT NULL,
        block_json TEXT NOT NULL,
        source_correction TEXT,
        source_revision INTEGER NOT NULL DEFAULT 0 CHECK(source_revision >= 0),
        translation_correction TEXT,
        correction_source_digest TEXT,
        updated_at TEXT NOT NULL,
        PRIMARY KEY(scope_key,block_id)
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS translation_machine_cache (
        cache_key TEXT PRIMARY KEY,
        scope_key TEXT NOT NULL,
        block_id TEXT NOT NULL,
        engine_key TEXT NOT NULL,
        source_digest TEXT NOT NULL,
        translated_text TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )''');
      database.execute(
        '''CREATE INDEX IF NOT EXISTS translation_machine_lookup
        ON translation_machine_cache(scope_key,block_id,engine_key,updated_at)''',
      );
    });
    version = 36;
  }
  if (version == 36) {
    _migrate(database, 37, () {
      // A saved word is personal study data, not a disposable translation
      // cache. Source IDs deliberately have no cascading foreign keys: removing
      // the comic must not remove the reader's vocabulary or notes.
      database.execute('''CREATE TABLE IF NOT EXISTS reading_vocabulary (
        id TEXT PRIMARY KEY,
        lookup_key TEXT NOT NULL UNIQUE,
        term TEXT NOT NULL CHECK(length(trim(term)) > 0),
        context TEXT NOT NULL,
        translation TEXT NOT NULL,
        reading TEXT NOT NULL,
        dictionary_form TEXT NOT NULL,
        part_of_speech TEXT NOT NULL,
        explanation TEXT NOT NULL,
        example TEXT NOT NULL,
        notes TEXT NOT NULL,
        document_id TEXT,
        page_id TEXT,
        page_index INTEGER CHECK(page_index IS NULL OR page_index >= 0),
        region_json TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )''');
      database.execute('''CREATE INDEX IF NOT EXISTS reading_vocabulary_recent
        ON reading_vocabulary(updated_at DESC,id)''');
    });
    version = 37;
  }
  if (version == 37) {
    _migrate(database, 38, () {
      // A catalog entry is not library membership. Documents only become
      // library items after the user adds a publication_documents relation.
      // Connections and saved observations are durable personal data, never
      // part of the disposable catalog/page cache or legacy sync payload.
      database.execute(
        '''CREATE INDEX IF NOT EXISTS publication_documents_by_document
        ON publication_documents(document_id,publication_id)''',
      );
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_connections (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        uri TEXT NOT NULL,
        account_scope TEXT NOT NULL,
        allow_insecure_http INTEGER NOT NULL DEFAULT 0 CHECK(allow_insecure_http IN (0,1)),
        connected INTEGER NOT NULL DEFAULT 1 CHECK(connected IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_entries (
        connection_id TEXT NOT NULL REFERENCES catalog_connections(id),
        entry_id TEXT NOT NULL,
        snapshot_json TEXT NOT NULL,
        snapshot_revision INTEGER NOT NULL DEFAULT 1 CHECK(snapshot_revision > 0),
        favorite INTEGER NOT NULL DEFAULT 0 CHECK(favorite IN (0,1)),
        local_title TEXT,
        local_summary TEXT,
        local_cover_uri TEXT,
        local_cover_set INTEGER NOT NULL DEFAULT 0 CHECK(local_cover_set IN (0,1)),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        PRIMARY KEY(connection_id,entry_id)
      )''');
      database.execute('''CREATE INDEX IF NOT EXISTS catalog_entries_saved
        ON catalog_entries(connection_id,favorite,updated_at DESC)''');
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_resources (
        document_id TEXT PRIMARY KEY REFERENCES documents(id),
        connection_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        resource_key TEXT NOT NULL,
        content_version TEXT NOT NULL,
        created_at TEXT NOT NULL,
        FOREIGN KEY(connection_id,entry_id) REFERENCES catalog_entries(connection_id,entry_id),
        UNIQUE(connection_id,entry_id,resource_key,content_version)
      )''');
      database.execute(
        '''CREATE INDEX IF NOT EXISTS catalog_resources_latest
        ON catalog_resources(connection_id,entry_id,resource_key,created_at DESC)''',
      );
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_local_objects (
        kind TEXT NOT NULL CHECK(kind IN ('series','publication')),
        id TEXT NOT NULL,
        PRIMARY KEY(kind,id)
      )''');
      // Retain a note's device-local identity even after an explicit deletion,
      // so its tombstone cannot leak into the older cross-device contract.
      database.execute(
        '''CREATE TABLE IF NOT EXISTS catalog_local_annotation_ids (
        annotation_id TEXT PRIMARY KEY
      )''',
      );
    });
    version = 38;
  }
  if (version == 38) {
    _migrate(database, 39, () {
      // EPUB words share the existing personal vocabulary. Keep comic source
      // columns and lookup keys intact; the nullable payload carries a semantic
      // position tied to one file revision rather than a viewport page number.
      if (!database
          .select('PRAGMA table_info(reading_vocabulary)')
          .any((column) => column['name'] == 'text_source_json')) {
        database.execute(
          'ALTER TABLE reading_vocabulary ADD COLUMN text_source_json TEXT',
        );
      }
    });
    version = 39;
  }
  if (version == 39) {
    _migrate(database, 40, () {
      // Personal edits and their causal history share the same transaction as
      // their visible records. Machine translation caches never enter it.
      database.execute('''CREATE TABLE IF NOT EXISTS personal_data_state (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        writer_id TEXT NOT NULL
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS personal_data_bootstrap (
        kind TEXT PRIMARY KEY
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS personal_data_local_only (
        kind TEXT NOT NULL,
        record_id TEXT NOT NULL,
        PRIMARY KEY(kind,record_id)
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS personal_data_pause (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        reason TEXT NOT NULL CHECK(reason='capacity')
      )''');
      database.execute('''CREATE TABLE IF NOT EXISTS personal_data_versions (
        kind TEXT NOT NULL,
        record_id TEXT NOT NULL,
        version_key TEXT NOT NULL,
        clock_json TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        value_json TEXT,
        byte_count INTEGER NOT NULL CHECK(byte_count>=0),
        PRIMARY KEY(kind,record_id,version_key)
      )''');
      if (!database
          .select('PRAGMA table_info(reading_vocabulary)')
          .any((column) => column['name'] == 'page_digest')) {
        database.execute(
          '''ALTER TABLE reading_vocabulary ADD COLUMN page_digest TEXT
          CHECK(page_digest IS NULL OR (
            length(page_digest)=64 AND page_digest NOT GLOB '*[^0-9a-f]*'
          ))''',
        );
      }
    });
    version = 40;
  }
  if (version == 40) {
    _migrate(database, 41, () {
      database.execute('''CREATE TABLE IF NOT EXISTS reading_time_pending_sync (
        session_id TEXT NOT NULL,
        local_day TEXT NOT NULL,
        PRIMARY KEY(session_id, local_day),
        FOREIGN KEY(session_id, local_day)
          REFERENCES reading_time_sessions(session_id, local_day) ON DELETE CASCADE
      )''');
    });
    version = 41;
  }
  if (version == 41) {
    _migrate(database, 42, () {
      database.execute('''CREATE TABLE IF NOT EXISTS epub_reader_state (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        snapshot_json TEXT NOT NULL
      )''');
      database.execute(
        '''CREATE TABLE IF NOT EXISTS epub_reader_position_changes (
        document_id TEXT NOT NULL,
        fingerprint TEXT NOT NULL,
        change_order INTEGER NOT NULL,
        revision_json TEXT,
        PRIMARY KEY(document_id, fingerprint)
      )''',
      );
      database.execute(
        '''CREATE UNIQUE INDEX IF NOT EXISTS epub_position_change_order
        ON epub_reader_position_changes(change_order)''',
      );
      createSeriesBrowseRevisions(database);
    });
    version = 42;
  }
  if (version == 42) {
    _migrate(database, 43, () {
      database.execute(
        'CREATE INDEX IF NOT EXISTS shelf_series_by_series ON shelf_series(series_id,shelf_id)',
      );
      createShelfBrowseRevision(database);
    });
    version = 43;
  }
  if (version == 43) {
    _migrate(database, 44, () {
      database.execute(
        'CREATE INDEX IF NOT EXISTS document_replicas_by_document ON document_replicas(document_id)',
      );
    });
    version = 44;
  }
  if (version == 44) {
    _migrate(database, 45, () {
      // Folder sync keeps its ID-only tombstones. Never infer a document for
      // a legacy deletion from a later, possibly private, copy of the note.
      database.execute(
        '''CREATE TABLE IF NOT EXISTS account_annotation_deletions (
        annotation_id TEXT PRIMARY KEY,
        document_id TEXT,
        publication_id TEXT,
        series_id TEXT
      )''',
      );
    });
    version = 45;
  }
  if (version == 45) {
    _migrate(database, 46, () {
      // An observation refresh must never undo a newer unfavorite or edit.
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_entry_sync (
        connection_id TEXT NOT NULL, entry_id TEXT NOT NULL,
        favorite_at TEXT NOT NULL, metadata_at TEXT NOT NULL,
        feed_uri TEXT, feed_checked INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY(connection_id,entry_id),
        FOREIGN KEY(connection_id,entry_id)
          REFERENCES catalog_entries(connection_id,entry_id) ON DELETE CASCADE
      )''');
      database.execute(
        '''INSERT OR IGNORE INTO catalog_entry_sync
        (connection_id,entry_id,favorite_at,metadata_at)
        SELECT connection_id,entry_id,updated_at,updated_at FROM catalog_entries''',
      );
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_membership_sync (
        document_id TEXT PRIMARY KEY REFERENCES catalog_resources(document_id)
          ON DELETE CASCADE, changed_at TEXT NOT NULL, read_at TEXT
      )''');
      // Notes and reading sessions keep their original attribution after a
      // book leaves the collection. Do not recreate the removed bookshelf.
      database.execute(
        '''CREATE TABLE IF NOT EXISTS catalog_previous_memberships (
        document_id TEXT NOT NULL REFERENCES catalog_resources(document_id)
          ON DELETE CASCADE, series_id TEXT NOT NULL, publication_id TEXT NOT NULL,
        PRIMARY KEY(document_id,series_id,publication_id)
      )''',
      );
      database.execute('''CREATE TABLE IF NOT EXISTS catalog_vocabulary_owners (
        record_id TEXT PRIMARY KEY, document_id TEXT NOT NULL
      )''');
      database.execute('''INSERT OR IGNORE INTO catalog_vocabulary_owners
        SELECT id,document_id FROM reading_vocabulary
        WHERE document_id IN (SELECT document_id FROM catalog_resources)''');
    });
  }
}

void _migrate(Database database, int version, void Function() apply) {
  database.execute('BEGIN IMMEDIATE');
  try {
    apply();
    database.execute('PRAGMA user_version = $version');
    database.execute('COMMIT');
  } catch (_) {
    database.execute('ROLLBACK');
    rethrow;
  } finally {
    database.execute('PRAGMA foreign_keys = ON');
  }
}
