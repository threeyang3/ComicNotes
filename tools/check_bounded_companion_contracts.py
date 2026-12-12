#!/usr/bin/env python3
"""Limited host checks, not a replacement for Dart tests or Apple builds."""
from __future__ import annotations

import re
import sqlite3
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPANIONS = ROOT / "apps/comicnotes/lib/features/companions"


def schema_checks() -> None:
    text = (ROOT / "packages/comicnotes_database/lib/src/database_schema.dart").read_text()

    def migration(target: int, statements: int) -> list[str]:
        # Later migrations also use multiline SQL. Only exercise the two
        # companion migrations against this minimal documents fixture.
        start = text.index(f"_migrate(database, {target}, () {{")
        end = text.index(f"version = {target};", start)
        ddl = re.findall(
            r"database\.execute\(\s*'''(.*?)'''\s*,?\s*\);", text[start:end], re.S
        )
        assert len(ddl) == statements, f"Review companion migration to v{target}"
        return ddl

    create = migration(32, 4)
    upgrade = migration(33, 3)

    def v32() -> sqlite3.Connection:
        db = sqlite3.connect(":memory:", isolation_level=None)
        db.execute("PRAGMA foreign_keys=ON")
        db.execute("CREATE TABLE documents (id TEXT PRIMARY KEY, format TEXT, fingerprint TEXT, page_count INTEGER)")
        db.execute("INSERT INTO documents VALUES ('book','cbz',?,2)", ("a" * 64,))
        db.execute("BEGIN IMMEDIATE")
        for sql in create:
            db.execute(sql)
        db.execute("PRAGMA user_version=32")
        db.execute("COMMIT")
        db.execute("INSERT INTO document_companion_identities VALUES ('book',?,'legacy-proof','time')", ("a" * 64,))
        db.execute("""INSERT INTO document_companion_publications
          (operation_id,document_id,source_id,locator,comic_path,source_stamp,
           file_sha256,library_revision,library_fields,filename,revision,parents,payload,state,updated_at)
          VALUES ('old','book','source','file:1','/book.cbz','stamp','original-file-hash',
                  'revision','{}','book.cbz.manjian.json','revision','[]','{}','verified','time')""")
        return db

    db = v32()
    try:
        db.execute("BEGIN IMMEDIATE")
        for sql in upgrade:
            db.execute(sql)
        db.execute("PRAGMA user_version=33")
        db.execute("COMMIT")
        row = db.execute("SELECT file_sha256,verification_kind,evidence_digest FROM document_companion_publications").fetchone()
        assert row == ("original-file-hash", "full-v1", None)
        assert db.execute("SELECT identity_json,sample_json FROM document_companion_identities").fetchone() == ("legacy-proof", None)
        journal = (COMPANIONS / "companion_journal.dart").read_text()
        insert = re.search(
            r"database\.execute\(\s*'''(INSERT INTO document_companion_publications.*?)'''",
            journal,
            re.S,
        )
        assert insert is not None
        sql = insert.group(1)
        assert sql.count("?") == 16
        db.execute(sql, ("new", "book", "source", "file:1", "/book.cbz", "stamp", "",
                        "revision", "{}", "book.cbz.manjian.new.json", "revision", "[]", "{}",
                        "time", "sampled-v1", "b" * 64))
        assert db.execute("SELECT file_sha256,verification_kind FROM document_companion_publications WHERE operation_id='new'").fetchone() == ("", "sampled-v1")
        try:
            db.execute("UPDATE document_companion_publications SET verification_kind='invented'")
            raise AssertionError("Missing evidence kind check")
        except sqlite3.IntegrityError:
            pass
        assert not db.execute("PRAGMA foreign_key_check").fetchall()
        db.execute("DELETE FROM documents")
        assert not db.execute("SELECT 1 FROM document_companion_publications").fetchall()
        assert not db.execute("SELECT 1 FROM document_companion_identities").fetchall()
    finally:
        db.close()

    db = v32()
    try:
        # Fail the second ALTER. The first ALTER must roll back as well.
        db.execute("ALTER TABLE document_companion_publications ADD COLUMN verification_kind TEXT")
        db.execute("BEGIN IMMEDIATE")
        try:
            for sql in upgrade:
                db.execute(sql)
            raise AssertionError("Expected duplicate-column failure")
        except sqlite3.OperationalError:
            db.execute("ROLLBACK")
        assert db.execute("PRAGMA user_version").fetchone()[0] == 32
        columns = {r[1] for r in db.execute("PRAGMA table_info(document_companion_identities)")}
        assert "sample_json" not in columns
        assert db.execute("SELECT identity_json FROM document_companion_identities").fetchone()[0] == "legacy-proof"
    finally:
        db.close()
    print("SQLite: actual additive DDL, legacy preservation, new INSERT, constraints, cascade and rollback passed")


def source_contracts() -> None:
    probe = (COMPANIONS / "companion_probe.dart").read_text()
    service = (COMPANIONS / "companion_service.dart").read_text()
    guard = (COMPANIONS / "bounded_companion_source.dart").read_text()
    for forbidden in ("openDownload(", "sha256.bind(", "for (var offset", "pageContentDigest:"):
        assert forbidden not in probe + service, forbidden
    assert "opened.pageCount < 2 ? opened.pageCount : 2" in probe
    assert "index < count" in probe
    assert "DocumentFormat.pdf" not in probe  # Only explicit cbz/epub allowlist.
    assert re.search(
        r"DocumentFormat\.cbz\s*,\s*DocumentFormat\.epub",
        probe,
    )
    assert "fileSize ~/ 4" in guard and "8 * 1024 * 1024" in guard
    assert "maximumRequests = 64" in guard
    assert guard.index("budget.reserve(offset, maxLength)") < guard.index("await _inner.read(")
    assert "previewLink" in service and "confirmLink" in service
    confirmation = service.split("Future<void> confirmLink", 1)[1].split("Future<void> link", 1)[0]
    assert "_inspect(" not in confirmation and "storage.locate" in confirmation
    bridge = (ROOT / "apps/comicnotes/lib/features/settings/native_settings.dart").read_text()
    assert "readerPreferences.addListener(_scheduleRefresh)" in bridge
    assert "readerPreferences.removeListener(_scheduleRefresh)" in bridge
    assert "snapshotRevision" in bridge and "SettingsMutations(" in bridge
    page = (ROOT / "apps/comicnotes/lib/features/settings/settings_page.dart").read_text()
    assert "settingsSections" in page and "Listenable.merge" in page
    assert "Process.run" not in page
    print("Source contracts: budget/allowlist/two-phase link and shared settings wiring passed (not Dart execution)")


if __name__ == "__main__":
    schema_checks()
    source_contracts()
