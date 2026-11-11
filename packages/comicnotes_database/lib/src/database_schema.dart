import 'package:sqlite3/sqlite3.dart';

const comicNotesSchemaVersion = 31;

void migrateComicNotesDatabase(Database database) {
  final current =
      database.select('PRAGMA user_version').single['user_version'] as int;
  if (current > comicNotesSchemaVersion) {
    throw StateError('Database schema $current is newer than this application');
  }
  if (current == comicNotesSchemaVersion) return;

  database.execute('PRAGMA foreign_keys = OFF');
  database.execute('BEGIN IMMEDIATE');
  try {
    var version = current;
    while (version < comicNotesSchemaVersion) {
      switch (version) {
        case 0:
        case 1:
          _migrateLegacyToV2(database);
          version = 2;
        case 2:
          _migrateV2ToV3(database);
          version = 3;
        case 3:
          _migrateV3ToV4(database);
          version = 4;
        case 4:
          database.execute('''CREATE TABLE source_accounts (
            id TEXT PRIMARY KEY, provider TEXT NOT NULL, account_id TEXT NOT NULL,
            auth_profile_id TEXT NOT NULL, display_name TEXT NOT NULL,
            credential_ref TEXT NOT NULL UNIQUE, lifecycle TEXT NOT NULL,
            enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), generation INTEGER NOT NULL,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
            UNIQUE(provider, account_id, auth_profile_id)
          )''');
          version = 5;
        case 5:
          database.execute('''CREATE TABLE offline_operations (
            id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id),
            source_replica_id TEXT NOT NULL, source_id TEXT NOT NULL,
            fingerprint TEXT NOT NULL, page_map TEXT NOT NULL, size INTEGER NOT NULL,
            revision TEXT, phase TEXT NOT NULL, written INTEGER NOT NULL,
            digest TEXT, owns_stage INTEGER NOT NULL, owns_final INTEGER NOT NULL,
            error TEXT, updated_at TEXT NOT NULL
          )''');
          database.execute(
            'CREATE INDEX offline_document ON offline_operations(document_id, updated_at)',
          );
          database.execute(
            "CREATE UNIQUE INDEX offline_active ON offline_operations(document_id) WHERE phase NOT IN ('cancelled','failed','interrupted','deleted','missing')",
          );
          version = 6;
        case 6:
          database.execute('''CREATE TABLE documents_v7 (
            id TEXT PRIMARY KEY, format TEXT NOT NULL, title TEXT,
            page_count INTEGER NOT NULL CHECK(page_count >= 0), fingerprint TEXT,
            created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
            preparation_error TEXT, expected_remote_size INTEGER, expected_remote_revision TEXT
          )''');
          database.execute(
            'INSERT INTO documents_v7 (id,format,title,page_count,fingerprint,created_at,updated_at) SELECT id,format,title,page_count,fingerprint,created_at,updated_at FROM documents',
          );
          database.execute('DROP TABLE documents');
          database.execute('ALTER TABLE documents_v7 RENAME TO documents');
          version = 7;
        case 7:
          database.execute(
            'CREATE TABLE comic_roots (id TEXT PRIMARY KEY, source_id TEXT NOT NULL, locator TEXT NOT NULL, name TEXT NOT NULL, status TEXT NOT NULL, updated_at TEXT, UNIQUE(source_id, locator))',
          );
          database.execute(
            'CREATE TABLE comic_scan_items (root_id TEXT NOT NULL REFERENCES comic_roots(id) ON DELETE CASCADE, locator TEXT NOT NULL, data TEXT NOT NULL, PRIMARY KEY(root_id, locator))',
          );
          database.execute(
            'CREATE TABLE comic_scan_rules (root_id TEXT NOT NULL REFERENCES comic_roots(id) ON DELETE CASCADE, rule_key TEXT NOT NULL, series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE, PRIMARY KEY(root_id, rule_key))',
          );
          database.execute(
            'CREATE TABLE series_metadata (series_id TEXT PRIMARY KEY REFERENCES series(id) ON DELETE CASCADE, data TEXT NOT NULL, updated_at TEXT NOT NULL)',
          );
          database.execute(
            'CREATE TABLE series_field_locks (series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE, field TEXT NOT NULL, PRIMARY KEY(series_id, field))',
          );
          database.execute(
            'CREATE TABLE metadata_cache (cache_key TEXT PRIMARY KEY, data TEXT NOT NULL, updated_at TEXT NOT NULL)',
          );
          version = 8;
        case 8:
          database.execute(
            'CREATE TABLE document_editions (document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE, label TEXT, manual INTEGER NOT NULL DEFAULT 0 CHECK(manual IN (0,1)))',
          );
          version = 9;
        case 9:
          database.execute('''CREATE TABLE shelf_documents (
            shelf_id TEXT NOT NULL REFERENCES shelves(id) ON DELETE CASCADE,
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            PRIMARY KEY(shelf_id, document_id)
          )''');
          version = 10;
        case 10:
          database.execute('''CREATE TABLE shelf_exclusions (
            shelf_id TEXT NOT NULL REFERENCES shelves(id) ON DELETE CASCADE,
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            PRIMARY KEY(shelf_id, document_id)
          )''');
          version = 11;
        case 11:
          database.execute('''CREATE TABLE want_to_read_series (
            series_id TEXT PRIMARY KEY NOT NULL REFERENCES series(id) ON DELETE CASCADE
          )''');
          version = 12;
        case 12:
          final columns = database
              .select('PRAGMA table_info(annotations)')
              .map((row) => row['name'])
              .toSet();
          if (!columns.contains('title')) {
            database.execute(
              "ALTER TABLE annotations ADD COLUMN title TEXT NOT NULL DEFAULT ''",
            );
          }
          if (!columns.contains('review_status')) {
            database.execute(
              "ALTER TABLE annotations ADD COLUMN review_status TEXT NOT NULL DEFAULT 'inbox' CHECK(review_status IN ('inbox','organized'))",
            );
          }
          if (!columns.contains('deleted_at')) {
            database.execute(
              'ALTER TABLE annotations ADD COLUMN deleted_at TEXT',
            );
          }
          if (!columns.contains('source_json')) {
            database.execute(
              'ALTER TABLE annotations ADD COLUMN source_json TEXT',
            );
          }
          database.execute(
            'CREATE INDEX IF NOT EXISTS annotations_lifecycle ON annotations(deleted_at, updated_at)',
          );
          version = 13;
        case 13:
          database.execute('''CREATE TABLE comic_scan_reports (
            root_id TEXT PRIMARY KEY NOT NULL REFERENCES comic_roots(id) ON DELETE CASCADE,
            data TEXT NOT NULL
          )''');
          version = 14;
        case 14:
          database.execute('''CREATE TABLE download_queue_items (
            document_id TEXT PRIMARY KEY NOT NULL,
            position INTEGER NOT NULL,
            source_replica_id TEXT,
            source_id TEXT,
            state TEXT NOT NULL,
            reason TEXT,
            operation_id TEXT
          )''');
          version = 15;
        case 15:
          final needsLocationBackfill = !_tableExists(
            database,
            'library_import_locations',
          );
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_import_locations (
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            location TEXT NOT NULL,
            PRIMARY KEY (document_id, location)
          )''',
          );
          if (needsLocationBackfill) {
            database.execute('''INSERT OR IGNORE INTO library_import_locations
              SELECT document_id, location FROM document_replicas
              WHERE id NOT LIKE 'offline-%' AND location != '' ''');
          }
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_synced_documents (
            document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE
          )''',
          );
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_synced_aliases (
            peer_document_id TEXT PRIMARY KEY NOT NULL,
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE
          )''',
          );
          database.execute(
            'CREATE INDEX IF NOT EXISTS library_synced_alias_target ON library_synced_aliases(document_id)',
          );
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_deleted_documents (
            document_id TEXT PRIMARY KEY NOT NULL
          )''',
          );
          version = 16;
        case 16:
          database.execute('''CREATE TABLE IF NOT EXISTS library_baidu_uploads (
            document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            account_key TEXT NOT NULL,
            fsid TEXT NOT NULL
          )''');
          database.execute('''CREATE TABLE IF NOT EXISTS baidu_upload_target (
            id INTEGER PRIMARY KEY CHECK(id=1),
            source_id TEXT NOT NULL,
            account_key TEXT NOT NULL,
            directory TEXT NOT NULL,
            enabled INTEGER NOT NULL CHECK(enabled IN (0,1))
          )''');
          database.execute('''CREATE TABLE IF NOT EXISTS baidu_upload_jobs (
            document_id TEXT PRIMARY KEY,
            source_id TEXT NOT NULL,
            account_key TEXT NOT NULL,
            local_path TEXT NOT NULL,
            remote_path TEXT NOT NULL,
            state TEXT NOT NULL,
            error TEXT,
            created_at TEXT NOT NULL
          )''');
          version = 17;
        case 17:
          database.execute('''CREATE TABLE IF NOT EXISTS annotation_deletions (
            annotation_id TEXT PRIMARY KEY NOT NULL
          )''');
          version = 18;
        case 18:
          database.execute(
            '''CREATE TABLE IF NOT EXISTS series_wikipedia_publication (
            series_id TEXT PRIMARY KEY NOT NULL REFERENCES series(id) ON DELETE CASCADE,
            data TEXT NOT NULL
          )''',
          );
          version = 19;
        case 19:
          database.execute('''CREATE TABLE IF NOT EXISTS annotation_sync_state (
            annotation_id TEXT PRIMARY KEY REFERENCES annotations(id) ON DELETE CASCADE,
            content TEXT, trash TEXT
          )''');
          database.execute(
            '''CREATE TABLE IF NOT EXISTS annotation_sync_conflicts (
            annotation_id TEXT PRIMARY KEY, variants TEXT NOT NULL
          )''',
          );
          database.execute('''CREATE TABLE IF NOT EXISTS series_related_links (
            series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
            id TEXT NOT NULL, url TEXT NOT NULL, label TEXT, position INTEGER NOT NULL,
            PRIMARY KEY (series_id, id)
          )''');
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_organization_sync (
            singleton INTEGER PRIMARY KEY CHECK(singleton=1),
            materialized TEXT NOT NULL, revisions TEXT NOT NULL
          )''',
          );
          database.execute(
            '''CREATE TABLE IF NOT EXISTS library_remote_replicas (
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            provider TEXT NOT NULL, account_id TEXT NOT NULL, file_id TEXT NOT NULL,
            size INTEGER, revision TEXT,
            PRIMARY KEY (document_id,provider,account_id,file_id)
          )''',
          );
          version = 20;
        case 20:
          database.execute('''
            CREATE TABLE IF NOT EXISTS agent_library_identity (
              key INTEGER PRIMARY KEY CHECK(key=1), id TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS agent_plans (
              id TEXT PRIMARY KEY, kind TEXT NOT NULL, payload TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS agent_operations (
              id TEXT PRIMARY KEY, plan_id TEXT NOT NULL UNIQUE REFERENCES agent_plans(id),
              kind TEXT NOT NULL, payload TEXT NOT NULL, undone INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE IF NOT EXISTS agent_request_keys (
              id TEXT PRIMARY KEY, plan_id TEXT NOT NULL REFERENCES agent_plans(id)
            );
            CREATE TABLE IF NOT EXISTS agent_import_items (
              job_id TEXT NOT NULL REFERENCES agent_operations(id), position INTEGER NOT NULL,
              state TEXT NOT NULL, result TEXT, PRIMARY KEY(job_id, position)
            );
            CREATE TABLE IF NOT EXISTS agent_import_versions (
              account_id TEXT NOT NULL, fsid TEXT NOT NULL, document_id TEXT NOT NULL
                REFERENCES documents(id) ON DELETE CASCADE,
              evidence TEXT NOT NULL, PRIMARY KEY(account_id, fsid)
            );
          ''');
          database.execute(
            'CREATE INDEX IF NOT EXISTS library_remote_object ON library_remote_replicas(provider,account_id,file_id)',
          );
          version = 21;
        case 21:
          database.execute(
            '''CREATE TABLE IF NOT EXISTS document_chapter_cache (
            document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            source_version TEXT NOT NULL, chapters TEXT NOT NULL
          )''',
          );
          version = 22;
        case 22:
          final chapterColumns = database
              .select('PRAGMA table_info(document_chapter_cache)')
              .map((row) => row['name'])
              .toSet();
          for (final (name, type) in const [
            ('fingerprint', 'TEXT'),
            ('page_count', 'INTEGER'),
            ('observed_at', 'TEXT'),
          ]) {
            if (!chapterColumns.contains(name)) {
              database.execute(
                'ALTER TABLE document_chapter_cache ADD COLUMN $name $type',
              );
            }
          }
          database.execute('''
            CREATE TABLE IF NOT EXISTS document_shared_chapters (
              document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
              format TEXT NOT NULL, fingerprint TEXT NOT NULL, page_count INTEGER NOT NULL,
              updated_at TEXT NOT NULL, chapters TEXT NOT NULL
            );
          ''');
          version = 23;
        case 23:
          database.execute('''
            CREATE TABLE IF NOT EXISTS library_remote_relocations (
              id TEXT PRIMARY KEY NOT NULL,
              document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
              account_id TEXT NOT NULL, account_key TEXT NOT NULL,
              previous_file_id TEXT NOT NULL, file_id TEXT NOT NULL,
              format TEXT NOT NULL, fingerprint TEXT NOT NULL, page_count INTEGER NOT NULL,
              updated_at_us INTEGER NOT NULL, size INTEGER, revision TEXT
            );
            CREATE INDEX IF NOT EXISTS library_remote_relocation_scope
              ON library_remote_relocations(document_id,account_id,updated_at_us,id);
          ''');
          version = 24;
        case 24:
          database.execute('''
            CREATE TABLE IF NOT EXISTS document_read_overrides (
              document_id TEXT PRIMARY KEY NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
              is_read INTEGER NOT NULL CHECK(is_read IN (0,1))
            )
          ''');
          version = 25;
        case 25:
          final accountColumns = database.select(
            'PRAGMA table_info(source_accounts)',
          );
          if (!accountColumns.any((row) => row['name'] == 'quark_login_key')) {
            database.execute('''
              ALTER TABLE source_accounts ADD COLUMN quark_login_key TEXT
                CHECK (quark_login_key IS NULL OR (
                  provider='quark' AND auth_profile_id='quark-local-cookie-v1'
                  AND account_id GLOB 'local:?*'
                  AND length(quark_login_key)=64
                  AND length(CAST(quark_login_key AS BLOB))=64
                  AND quark_login_key NOT GLOB '*[^0-9a-f]*'
                ))
            ''');
          }
          database.execute('''
            CREATE UNIQUE INDEX IF NOT EXISTS source_accounts_quark_login_key
              ON source_accounts(quark_login_key) WHERE quark_login_key IS NOT NULL
          ''');
          version = 26;
        case 26:
          final accountColumns = database.select(
            'PRAGMA table_info(source_accounts)',
          );
          if (!accountColumns.any(
            (row) => row['name'] == 'quark_pin_verifier',
          )) {
            database.execute('''
              ALTER TABLE source_accounts ADD COLUMN quark_pin_verifier TEXT
                CHECK (quark_pin_verifier IS NULL OR (
                  provider='quark' AND auth_profile_id='quark-local-cookie-v1'
                  AND account_id GLOB 'local:?*'
                  AND (quark_pin_verifier='legacy' OR (
                    length(quark_pin_verifier)=114
                    AND length(CAST(quark_pin_verifier AS BLOB))=114
                    AND substr(quark_pin_verifier,1,17)='pbkdf2-sha256-v1:'
                    AND substr(quark_pin_verifier,18,32) NOT GLOB '*[^0-9a-f]*'
                    AND substr(quark_pin_verifier,50,1)=':'
                    AND substr(quark_pin_verifier,51,64) NOT GLOB '*[^0-9a-f]*'
                  ))
                ))
            ''');
          }
          database.execute('''
            UPDATE source_accounts SET quark_pin_verifier='legacy'
              WHERE quark_login_key IS NOT NULL AND quark_pin_verifier IS NULL
          ''');
          version = 27;
        case 27:
          final seriesColumns = database.select('PRAGMA table_info(series)');
          if (!seriesColumns.any(
            (row) => row['name'] == 'publication_status',
          )) {
            database.execute('''
            ALTER TABLE series ADD COLUMN publication_status TEXT NOT NULL
              DEFAULT 'unknown'
              CHECK(publication_status IN ('unknown','ongoing','completed'))
          ''');
            // Adopt known metadata from existing libraries; missing evidence
            // remains unknown rather than treating every imported book as ended.
            database.execute('''
            UPDATE series SET publication_status=COALESCE((
              SELECT json_extract(data,'\$.publicationStatus')
              FROM series_metadata WHERE series_id=series.id
                AND json_valid(data)
                AND json_extract(data,'\$.publicationStatus') IN ('ongoing','completed')
            ), 'unknown')
          ''');
          }
          version = 28;
        case 28:
          // Personal reading history survives removal of its source file. The
          // IDs are retained for explicit interoperability, never title joins.
          database.execute('''
            CREATE TABLE IF NOT EXISTS reading_time_sessions (
              session_id TEXT NOT NULL, local_day TEXT NOT NULL,
              document_id TEXT NOT NULL, publication_id TEXT NOT NULL,
              series_id TEXT NOT NULL, document_title TEXT NOT NULL,
              series_title TEXT NOT NULL, started_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              elapsed_milliseconds INTEGER NOT NULL CHECK(elapsed_milliseconds >= 0),
              PRIMARY KEY(session_id,local_day)
            );
            CREATE INDEX IF NOT EXISTS reading_time_day ON reading_time_sessions(local_day);
            CREATE INDEX IF NOT EXISTS reading_time_series_day ON reading_time_sessions(series_id,local_day);
            CREATE TABLE IF NOT EXISTS personal_reviews (
              target_type TEXT NOT NULL, target_id TEXT NOT NULL,
              revision INTEGER NOT NULL, data TEXT NOT NULL,
              updated_at TEXT NOT NULL, deleted_at TEXT,
              PRIMARY KEY(target_type,target_id)
            );
            CREATE TABLE IF NOT EXISTS personal_review_links (
              target_type TEXT NOT NULL, target_id TEXT NOT NULL,
              provider TEXT NOT NULL, account_scope TEXT NOT NULL,
              external_type TEXT NOT NULL, external_id TEXT NOT NULL,
              created_at TEXT NOT NULL,
              PRIMARY KEY(target_type,target_id,provider,account_scope),
              UNIQUE(provider,account_scope,external_type,external_id)
            );
            CREATE TABLE IF NOT EXISTS personal_review_sources (
              provider TEXT NOT NULL, account_scope TEXT NOT NULL,
              external_type TEXT NOT NULL, external_id TEXT NOT NULL,
              data TEXT NOT NULL, observed_at TEXT NOT NULL,
              PRIMARY KEY(provider,account_scope,external_type,external_id)
            );
          ''');
          version = 29;
        case 29:
          database.execute('''
            CREATE TABLE IF NOT EXISTS series_remarks (
              series_id TEXT PRIMARY KEY NOT NULL REFERENCES series(id) ON DELETE CASCADE,
              body TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS publication_remarks (
              publication_id TEXT PRIMARY KEY NOT NULL REFERENCES publications(id) ON DELETE CASCADE,
              body TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS library_remarks_sync (
              singleton INTEGER PRIMARY KEY CHECK(singleton=1),
              materialized TEXT NOT NULL, revisions TEXT NOT NULL
            );
          ''');
          version = 30;
        case 30:
          database.execute(
            '''CREATE TABLE IF NOT EXISTS document_editorial_state (
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            fingerprint TEXT NOT NULL, state TEXT NOT NULL, selected_head TEXT,
            PRIMARY KEY(document_id, fingerprint))''',
          );
          database.execute(
            '''CREATE TABLE IF NOT EXISTS document_editorial_drafts (
            document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            fingerprint TEXT NOT NULL, base_revision TEXT NOT NULL,
            content TEXT NOT NULL, updated_at TEXT NOT NULL,
            PRIMARY KEY(document_id, fingerprint))''',
          );
          version = 31;
        default:
          throw StateError('No migration registered for schema $version');
      }
    }
    database.execute('PRAGMA user_version = $version');
    database.execute('COMMIT');
  } catch (_) {
    database.execute('ROLLBACK');
    rethrow;
  } finally {
    database.execute('PRAGMA foreign_keys = ON');
  }
}

void _migrateV2ToV3(Database db) {
  final columns = db.select('PRAGMA table_info(document_pages)');
  if (!columns.any((row) => row['name'] == 'locator_json')) {
    db.execute('ALTER TABLE document_pages ADD COLUMN locator_json TEXT');
  }
}

void _migrateV3ToV4(Database db) {
  db.execute('''UPDATE annotations AS a
    SET document_id = COALESCE(document_id, (
          SELECT document_id FROM publication_documents
          WHERE publication_id = a.publication_id LIMIT 1
        )),
        page_id = COALESCE(page_id, 'legacy-' || page_index)
    WHERE publication_id IS NOT NULL AND page_index IS NOT NULL
      AND (document_id IS NULL OR page_id IS NULL)
      AND (SELECT COUNT(*) FROM publication_documents
           WHERE publication_id = a.publication_id) = 1''');
  db.execute('''CREATE TABLE IF NOT EXISTS unresolved_annotation_anchors (
    id TEXT PRIMARY KEY, document_id TEXT, page_id TEXT, publication_id TEXT,
    page_index INTEGER, kind TEXT NOT NULL, body TEXT NOT NULL,
    region_left REAL, region_top REAL, region_right REAL, region_bottom REAL,
    style_json TEXT NOT NULL, coordinate_space_version INTEGER NOT NULL,
    tags_json TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
  )''');
  db.execute('''INSERT INTO unresolved_annotation_anchors
    SELECT id, document_id, page_id, publication_id, page_index, kind, body,
      region_left, region_top, region_right, region_bottom, style_json,
      coordinate_space_version, tags_json, created_at, updated_at
    FROM annotations WHERE document_id IS NULL OR page_id IS NULL''');
  db.execute(
    'DELETE FROM annotations WHERE document_id IS NULL OR page_id IS NULL',
  );
}

void _migrateLegacyToV2(Database db) {
  final hasSeries = _tableExists(db, 'series');
  final hasPublications = _tableExists(db, 'publications');
  final hasProgress = _tableExists(db, 'reading_progress');
  final hasAnnotations = _tableExists(db, 'annotations');
  if (hasSeries) {
    db.execute('ALTER TABLE series RENAME TO series_v1');
  }
  if (hasPublications) {
    db.execute('ALTER TABLE publications RENAME TO publications_v1');
  }
  if (hasProgress) {
    db.execute('ALTER TABLE reading_progress RENAME TO reading_progress_v1');
  }
  if (hasAnnotations) {
    db.execute('ALTER TABLE annotations RENAME TO annotations_v1');
  }

  db.execute('''CREATE TABLE series (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, sort_title TEXT, original_title TEXT,
    author TEXT, cover_uri TEXT, description TEXT,
    created_at TEXT NOT NULL, updated_at TEXT NOT NULL
  )''');
  db.execute('''CREATE TABLE series_aliases (
    series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
    alias TEXT NOT NULL, PRIMARY KEY(series_id, alias)
  )''');
  db.execute('''CREATE TABLE publications (
    id TEXT PRIMARY KEY, series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
    type TEXT NOT NULL, title TEXT NOT NULL, number INTEGER, sort_order INTEGER NOT NULL,
    release_date TEXT, cover_uri TEXT
  )''');
  db.execute('''CREATE TABLE documents (
    id TEXT PRIMARY KEY, format TEXT NOT NULL, title TEXT, page_count INTEGER NOT NULL CHECK(page_count > 0),
    fingerprint TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
  )''');
  db.execute('''CREATE TABLE publication_documents (
    publication_id TEXT NOT NULL REFERENCES publications(id) ON DELETE CASCADE,
    document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(publication_id, document_id)
  )''');
  db.execute('''CREATE TABLE document_replicas (
    id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    source_id TEXT NOT NULL, location TEXT NOT NULL, kind TEXT NOT NULL, availability TEXT NOT NULL,
    fingerprint TEXT, cached_at TEXT, updated_at TEXT NOT NULL, UNIQUE(source_id, location)
  )''');
  db.execute('''CREATE TABLE document_pages (
    document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    page_id TEXT NOT NULL, page_index INTEGER NOT NULL CHECK(page_index >= 0),
    source_name TEXT NOT NULL, fingerprint TEXT, PRIMARY KEY(document_id, page_id),
    UNIQUE(document_id, page_index)
  )''');
  db.execute('''CREATE TABLE reading_progress (
    document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
    page_id TEXT, page_index INTEGER NOT NULL CHECK(page_index >= 0),
    updated_at TEXT NOT NULL, completed INTEGER NOT NULL DEFAULT 0 CHECK(completed IN (0,1))
  )''');
  db.execute('''CREATE TABLE shelves (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
  )''');
  db.execute('''CREATE TABLE shelf_series (
    shelf_id TEXT NOT NULL REFERENCES shelves(id) ON DELETE CASCADE,
    series_id TEXT NOT NULL REFERENCES series(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(shelf_id, series_id)
  )''');
  db.execute('''CREATE TABLE annotations (
    id TEXT PRIMARY KEY, document_id TEXT,
    page_id TEXT, publication_id TEXT,
    page_index INTEGER CHECK(page_index IS NULL OR page_index >= 0), kind TEXT NOT NULL, body TEXT NOT NULL,
    region_left REAL, region_top REAL, region_right REAL, region_bottom REAL,
    style_json TEXT NOT NULL, coordinate_space_version INTEGER NOT NULL DEFAULT 1,
    tags_json TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
    CHECK ((kind = 'region') = (region_left IS NOT NULL))
  )''');
  db.execute(
    'CREATE TABLE annotation_tags (annotation_id TEXT NOT NULL REFERENCES annotations(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY(annotation_id, tag))',
  );

  if (hasSeries && hasPublications) {
    final now = DateTime.now().toUtc().toIso8601String();
    db.execute(
      '''INSERT INTO series (id, title, author, cover_uri, description, created_at, updated_at)
      SELECT id, title, author, cover_uri, description, ?, ? FROM series_v1''',
      [now, now],
    );
    final rows = db.select('SELECT * FROM publications_v1');
    for (final row in rows) {
      final id = row['id'] as String;
      final importedAt = row['imported_at'] as String;
      final format = row['format'] as String;
      final pages = row['page_count'] as int;
      db.execute(
        '''INSERT INTO publications (id, series_id, type, title, sort_order)
        VALUES (?, ?, 'volume', ?, 0)''',
        [id, row['series_id'], row['title']],
      );
      db.execute(
        '''INSERT INTO documents (id, format, title, page_count, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)''',
        [id, format, row['title'], pages, importedAt, importedAt],
      );
      db.execute(
        'INSERT INTO publication_documents (publication_id, document_id) VALUES (?, ?)',
        [id, id],
      );
      final path = row['file_path'] as String?;
      if (path != null) {
        db.execute(
          '''INSERT INTO document_replicas
          (id, document_id, source_id, location, kind, availability, updated_at)
          VALUES (?, ?, 'local', ?, 'managedLocal', 'available', ?)''',
          ['$id-local', id, path, importedAt],
        );
      }
    }
    if (hasProgress) {
      db.execute(
        '''INSERT INTO reading_progress (document_id, page_index, updated_at)
        SELECT rp.publication_id, rp.page_index, rp.updated_at FROM reading_progress_v1 rp
        JOIN documents d ON d.id = rp.publication_id''',
      );
    }
    if (hasAnnotations) {
      db.execute('''INSERT INTO annotations
        (id, document_id, page_id, publication_id, page_index, kind, body,
         region_left, region_top, region_right, region_bottom, style_json,
         coordinate_space_version, tags_json, created_at, updated_at)
        SELECT id, publication_id, 'legacy-' || page_index, publication_id, page_index, kind, body,
          region_left, region_top, region_right, region_bottom, '{"color":4284718749,"strokeWidth":2,"opacity":1}', 1,
          tags_json, created_at, updated_at FROM annotations_v1''');
    }
  }
  if (hasAnnotations) db.execute('DROP TABLE annotations_v1');
  if (hasProgress) db.execute('DROP TABLE reading_progress_v1');
  if (hasPublications) db.execute('DROP TABLE publications_v1');
  if (hasSeries) db.execute('DROP TABLE series_v1');
  db.execute(
    'CREATE INDEX annotations_document_page ON annotations(document_id, page_id)',
  );
  db.execute(
    'CREATE INDEX publications_series_order ON publications(series_id, sort_order)',
  );
}

bool _tableExists(Database db, String name) => db.select(
  "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
  [name],
).isNotEmpty;
