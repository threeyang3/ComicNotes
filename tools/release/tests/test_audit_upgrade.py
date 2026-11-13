import copy
import json
from pathlib import Path
import sqlite3
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit_upgrade as audit


class UpgradeAuditTests(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory(prefix='manjian-upgrade-test-')
        self.addCleanup(self.workspace.cleanup)
        self.root = Path(self.workspace.name) / 'library'
        self.root.mkdir()
        self.database = self.root / audit.DATABASE
        with sqlite3.connect(self.database) as database:
            database.executescript('''
                PRAGMA user_version=30;
                CREATE TABLE notes (id TEXT PRIMARY KEY, body TEXT, page INTEGER);
                INSERT INTO notes VALUES ('stable-note', 'private body', 13);
                CREATE TABLE duplicates (value TEXT);
                INSERT INTO duplicates VALUES ('one'), ('one');
            ''')
        (self.root / 'note-attachments').mkdir()
        (self.root / 'note-attachments/note.png').write_bytes(b'original image bytes')
        (self.root / 'app-preferences.json').write_text('{"theme":"dark"}')
        (self.root / 'nutstore-sync.json').write_text('{"device":"stable-device"}')

    def execute(self, sql):
        with sqlite3.connect(self.database) as database:
            database.executescript(sql)

    def test_unchanged_library_is_read_only_and_contains_no_raw_rows(self):
        original = self.database.read_bytes()
        before = audit.capture(self.root)
        self.assertEqual(audit.compare(before, audit.capture(self.root)), [])
        self.assertEqual(self.database.read_bytes(), original)
        self.assertNotIn('private body', json.dumps(before))
        self.assertNotIn('stable-note', json.dumps(before))

    def test_added_columns_tables_and_rows_preserve_originals(self):
        before = audit.capture(self.root)
        self.execute('''ALTER TABLE notes ADD COLUMN title TEXT DEFAULT '';
                        INSERT INTO notes VALUES ('new', 'new body', 20, 'new title');
                        CREATE TABLE new_table (id TEXT);
                        PRAGMA user_version=31;''')
        self.assertEqual(audit.compare(before, audit.capture(self.root)), [])

    def test_changed_progress_or_note_is_reported(self):
        before = audit.capture(self.root)
        self.execute('UPDATE notes SET page=0')
        self.assertTrue(any('rows changed or lost: notes' in x for x in audit.compare(before, audit.capture(self.root))))

    def test_duplicate_row_loss_is_not_hidden_by_set_comparison(self):
        before = audit.capture(self.root)
        self.execute('DELETE FROM duplicates WHERE rowid=1')
        self.assertTrue(any('duplicates (1)' in x for x in audit.compare(before, audit.capture(self.root))))

    def test_removed_table_is_reported(self):
        before = audit.capture(self.root)
        self.execute('DROP TABLE notes')
        self.assertIn('table missing: notes', audit.compare(before, audit.capture(self.root)))

    def test_schema_downgrade_is_reported(self):
        before = audit.capture(self.root)
        self.execute('PRAGMA user_version=29')
        self.assertIn('database: schema version decreased', audit.compare(before, audit.capture(self.root)))

    def test_changed_durable_png_and_sync_device_are_reported(self):
        before = audit.capture(self.root)
        (self.root / 'note-attachments/note.png').write_bytes(b'wrong image')
        (self.root / 'nutstore-sync.json').write_text('{"device":"new-device"}')
        issues = audit.compare(before, audit.capture(self.root))
        self.assertIn('file changed or missing: note-attachments/note.png', issues)
        self.assertIn('file changed or missing: nutstore-sync.json', issues)

    def test_only_root_caches_are_excluded(self):
        names = ['covers', 'remote-pdf-cache', 'remote-range-cache', 'series-link-icons']
        for name in names:
            (self.root / name).mkdir()
            (self.root / name / 'cached-data').write_bytes(b'cache')
            nested = self.root / 'documents' / name
            nested.mkdir(parents=True)
            (nested / 'user-data').write_bytes(b'durable')
        result = audit.capture(self.root)
        for name in names:
            self.assertNotIn(f'{name}/cached-data', result['files'])
            self.assertIn(f'documents/{name}/user-data', result['files'])

    def test_committed_wal_data_is_captured(self):
        writer = sqlite3.connect(self.database)
        try:
            writer.execute('PRAGMA journal_mode=WAL')
            writer.execute('PRAGMA wal_autocheckpoint=0')
            writer.execute("INSERT INTO notes VALUES ('wal', 'committed', 4)")
            writer.commit()
            result = audit.capture(self.root)
            self.assertEqual(len(result['tables']['notes']['rows']), 2)
        finally:
            writer.close()

    def test_external_symlinks_are_not_followed(self):
        private = self.root.parent / 'private-secret.txt'
        private.write_text('secret outside the library')
        (self.root / 'external').symlink_to(private)
        result = audit.capture(self.root)
        self.assertEqual(result['files']['external']['kind'], 'symlink')
        self.assertNotIn('secret outside the library', json.dumps(result))

    def test_table_names_are_quoted_not_interpolated_as_sql(self):
        self.execute('CREATE TABLE "quoted""table" ("odd""column" BLOB); '
                     'INSERT INTO "quoted""table" VALUES (X\'0102\');')
        result = audit.capture(self.root)
        self.assertIn('quoted"table', result['tables'])
        self.assertEqual(audit.compare(result, audit.capture(self.root)), [])

    def test_unknown_root_files_are_included(self):
        (self.root / 'future-settings.json').write_text('{"preserve":true}')
        self.assertIn('future-settings.json', audit.capture(self.root)['files'])

    def test_missing_database_is_not_created(self):
        self.database.unlink()
        with self.assertRaises(audit.AuditError):
            audit.capture(self.root)
        self.assertFalse(self.database.exists())

    def test_corrupt_database_is_not_repaired_or_replaced(self):
        self.database.write_bytes(b'not SQLite')
        with self.assertRaises(sqlite3.Error):
            audit.capture(self.root)
        self.assertEqual(self.database.read_bytes(), b'not SQLite')

    def test_foreign_key_violation_stops_acceptance(self):
        self.execute('CREATE TABLE bad (note_id TEXT REFERENCES notes(id)); '
                     "INSERT INTO bad VALUES ('missing');")
        with self.assertRaises(audit.AuditError):
            audit.capture(self.root)

    def test_report_cannot_be_inside_library_or_overwrite_evidence(self):
        snapshot = audit.capture(self.root)
        with self.assertRaises(audit.AuditError):
            audit.save_new(snapshot, self.root / 'evidence.json', self.root)
        output = self.root.parent / 'evidence.json'
        audit.save_new(snapshot, output, self.root)
        with self.assertRaises(FileExistsError):
            audit.save_new(snapshot, output, self.root)
        self.assertEqual(json.loads(output.read_text()), snapshot)

    def test_unknown_formats_or_changed_exclusions_are_rejected(self):
        before = audit.capture(self.root)
        for key, value in [('version', 99), ('excludedRootEntries', []), ('tables', {})]:
            invalid = copy.deepcopy(before)
            invalid[key] = value
            with self.subTest(key=key), self.assertRaises(audit.AuditError):
                audit.compare(before, invalid)

    def test_typed_hashes_do_not_confuse_text_numbers_and_blobs(self):
        values = [None, '', 0, 0.0, '0', b'0']
        self.assertEqual(len({audit.cell_hash(value) for value in values}), len(values))


if __name__ == '__main__':
    unittest.main()
