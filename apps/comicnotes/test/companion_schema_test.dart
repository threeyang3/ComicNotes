import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_database/src/schema_v31.dart' as legacy;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'v31 to v32 preserves all old table contents and only adds companion storage',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      legacy.migrateComicNotesDatabase(db);
      expect(db.select('PRAGMA user_version').single['user_version'], 31);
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
      expect(db.select('PRAGMA user_version').single['user_version'], 32);
      for (final table in tables) {
        expect(
          db
              .select('SELECT * FROM "$table"')
              .map((r) => Map<String, Object?>.from(r))
              .toList(),
          before[table],
          reason: table,
        );
      }
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.execute(
        '''INSERT INTO document_companion_identities
      VALUES ('existing',?, '{}','2026-01-01')''',
        ['a' * 64],
      );
      db.execute("DELETE FROM documents WHERE id='existing'");
      expect(db.select('SELECT * FROM document_companion_identities'), isEmpty);
      migrateComicNotesDatabase(db); // Idempotent.
      expect(db.select('PRAGMA user_version').single['user_version'], 32);
    },
  );

  test('unknown future schema is neither downgraded nor rewritten', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute('PRAGMA user_version=33');
    expect(() => migrateComicNotesDatabase(db), throwsStateError);
    expect(db.select('PRAGMA user_version').single['user_version'], 33);
  });

  test('failed migration rolls back its additions and leaves v31 usable', () {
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
}
