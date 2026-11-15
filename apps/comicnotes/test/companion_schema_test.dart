import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_database/src/schema_v31.dart' as legacy;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'v31 to latest preserves old tables and adds versioned evidence columns',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      legacy.migrateComicNotesDatabase(db);
      db.execute(
        '''INSERT INTO documents
      (id,format,page_count,fingerprint,created_at,updated_at)
      VALUES ('existing','cbz',1,?, '2026-01-01','2026-01-01')''',
        ['a' * 64],
      );
      final tables = db
          .select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
          )
          .map((row) => row['name'] as String)
          .toList();
      final before = {
        for (final table in tables)
          table: db
              .select('SELECT * FROM "$table"')
              .map((r) => Map<String, Object?>.from(r))
              .toList(),
      };
      migrateComicNotesDatabase(db);
      expect(db.userVersion, comicNotesSchemaVersion);
      for (final table in tables) {
        expect(
          db
              .select('SELECT * FROM "$table"')
              .map(
                (r) => {
                  for (final key in before[table]!.first.keys) key: r[key],
                },
              )
              .toList(),
          before[table],
          reason: table,
        );
      }
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.execute(
        '''INSERT INTO document_companion_identities
      (document_id,fingerprint,identity_json,verified_at)
      VALUES ('existing',?, '{}','2026-01-01')''',
        ['a' * 64],
      );
      db.execute("DELETE FROM documents WHERE id='existing'");
      expect(db.select('SELECT * FROM document_companion_identities'), isEmpty);
      migrateComicNotesDatabase(db);
      expect(db.userVersion, comicNotesSchemaVersion);
    },
  );

  test('unknown future schema is neither downgraded nor rewritten', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.userVersion = comicNotesSchemaVersion + 1;
    expect(() => migrateComicNotesDatabase(db), throwsStateError);
    expect(db.userVersion, comicNotesSchemaVersion + 1);
  });

  test('failed v32 migration rolls back additions and leaves v31 usable', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    legacy.migrateComicNotesDatabase(db);
    db.execute('CREATE INDEX documents_companion_identity ON documents(id)');
    expect(
      () => migrateComicNotesDatabase(db),
      throwsA(isA<SqliteException>()),
    );
    expect(db.select('PRAGMA user_version').single['user_version'], 31);
    expect(
      db.select(
        "SELECT 1 FROM sqlite_master WHERE name='document_companion_publications'",
      ),
      isEmpty,
    );
    expect(db.select('PRAGMA foreign_keys').single['foreign_keys'], 1);
  });

  test(
    'v32 legacy proof is retained; new sample evidence never impersonates it',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      legacy.migrateComicNotesDatabase(db);
      db.execute(
        'CREATE TABLE document_companion_identities (identity_json TEXT NOT NULL)',
      );
      db.execute(
        "INSERT INTO document_companion_identities VALUES ('legacy-proof')",
      );
      db.execute(
        'CREATE TABLE document_companion_publications (file_sha256 TEXT NOT NULL)',
      );
      db.execute(
        "INSERT INTO document_companion_publications VALUES ('old-full-hash')",
      );
      db.execute('PRAGMA user_version=32');
      migrateComicNotesDatabase(db);
      expect(
        db.select('SELECT * FROM document_companion_identities').single,
        containsPair('identity_json', 'legacy-proof'),
      );
      final publication = db
          .select('SELECT * FROM document_companion_publications')
          .single;
      expect(publication['file_sha256'], 'old-full-hash');
      expect(publication['verification_kind'], 'full-v1');
      expect(publication['evidence_digest'], isNull);
    },
  );
}
