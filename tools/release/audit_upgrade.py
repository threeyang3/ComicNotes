#!/usr/bin/env python3
"""Read-only, offline data comparison for an isolated A -> B installation test.

Does NOT install apps, restore backups, read Keychain, or certify Gatekeeper.
Close both app versions and pause sync before capturing. Reports contain hashes,
not row values, but still reveal table/relative-file names: keep them private.
"""
from __future__ import annotations

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import sqlite3
import sys

FORMAT = 'manjian-upgrade-audit'
VERSION = 1
DATABASE = 'comicnotes.sqlite'
SKIP_ROOT = {
    DATABASE, DATABASE + '-wal', DATABASE + '-shm', DATABASE + '-journal',
    'covers', 'remote-pdf-cache', 'remote-range-cache', 'series-link-icons',
    'upgrade-recovery',
}


class AuditError(RuntimeError):
    pass


def encoded(value) -> bytes:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(',', ':')).encode('utf-8')


def cell_hash(value) -> str:
    if value is None:
        payload = ['null']
    elif isinstance(value, bytes):
        payload = ['blob', value.hex()]
    elif isinstance(value, str):
        payload = ['text', value]
    elif isinstance(value, int):
        payload = ['integer', str(value)]
    elif isinstance(value, float):
        payload = ['real', value.hex()]
    else:
        raise AuditError('Unsupported SQLite value type.')
    return hashlib.sha256(encoded(payload)).hexdigest()


def quote(identifier: str) -> str:
    return '"' + identifier.replace('"', '""') + '"'


def file_hash(path: Path) -> dict:
    before = path.stat()
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    after = path.stat()
    if (before.st_ino, before.st_size, before.st_mtime_ns) != (after.st_ino, after.st_size, after.st_mtime_ns):
        raise AuditError('A file changed during capture; close the app and pause sync.')
    return {'kind': 'file', 'size': after.st_size, 'sha256': digest.hexdigest()}


def capture(root: Path) -> dict:
    root = root.resolve(strict=True)
    database = root / DATABASE
    if not root.is_dir() or not database.is_file() or database.is_symlink():
        raise AuditError('A real library database is required; nothing will be created.')
    tables = {}
    # mode=ro, not immutable=1: committed WAL data must remain visible.
    connection = sqlite3.connect(database.as_uri() + '?mode=ro', uri=True)
    try:
        connection.execute('PRAGMA query_only=ON')
        before = connection.execute('PRAGMA data_version').fetchone()[0]
        connection.execute('BEGIN')
        schema = connection.execute('PRAGMA user_version').fetchone()[0]
        if connection.execute('PRAGMA integrity_check').fetchall() != [('ok',)]:
            raise AuditError('Database integrity check failed.')
        if connection.execute('PRAGMA foreign_key_check').fetchone() is not None:
            raise AuditError('Database foreign-key check failed.')
        names = [row[0] for row in connection.execute(
            "SELECT name FROM sqlite_master WHERE type='table' "
            "AND name NOT LIKE 'sqlite_%' ORDER BY name"
        )]
        for name in names:
            columns = [row[1] for row in connection.execute(f'PRAGMA table_info({quote(name)})')]
            if not columns:
                raise AuditError('A table cannot be inspected.')
            rows = []
            selection = ','.join(quote(column) for column in columns)
            for row in connection.execute(f'SELECT {selection} FROM {quote(name)}'):
                rows.append({column: cell_hash(value) for column, value in zip(columns, row)})
            rows.sort(key=encoded)
            tables[name] = {'columns': columns, 'rows': rows}
        connection.rollback()
        if connection.execute('PRAGMA data_version').fetchone()[0] != before:
            raise AuditError('Database changed during capture; close the app and pause sync.')
    finally:
        connection.close()
    if not tables:
        raise AuditError('Empty database is not an acceptance fixture.')
    files = {}

    def visit(directory: Path) -> None:
        for item in sorted(directory.iterdir()):
            relative = item.relative_to(root)
            if len(relative.parts) == 1 and item.name in SKIP_ROOT:
                continue
            if item.name == '.DS_Store':
                continue
            key = relative.as_posix()
            if item.is_symlink():
                # Never follow an external comic or a directory symlink.
                files[key] = {'kind': 'symlink', 'targetHash': cell_hash(str(item.readlink()))}
            elif item.is_dir():
                visit(item)
            elif item.is_file():
                files[key] = file_hash(item)
            else:
                raise AuditError('Unsupported filesystem entry in the fixture.')

    visit(root)
    return {
        'format': FORMAT, 'version': VERSION, 'schemaVersion': schema,
        'tables': tables, 'files': files, 'excludedRootEntries': sorted(SKIP_ROOT),
        'notCovered': ['Keychain', 'external-originals', 'macOS-permissions',
                       'Gatekeeper', 'running-process-state'],
    }


def compare(before: dict, after: dict) -> list[str]:
    for snapshot in (before, after):
        if snapshot.get('format') != FORMAT or snapshot.get('version') != VERSION:
            raise AuditError('Unrecognized audit format; regenerate with the supported tool.')
        if snapshot.get('excludedRootEntries') != sorted(SKIP_ROOT):
            raise AuditError('Capture exclusions changed; review the comparison explicitly.')
        if not isinstance(snapshot.get('tables'), dict) or not snapshot['tables']:
            raise AuditError('Missing table evidence.')
        if not isinstance(snapshot.get('files'), dict):
            raise AuditError('Missing file evidence.')
    issues = []
    if after['schemaVersion'] < before['schemaVersion']:
        issues.append('database: schema version decreased')
    for name, old in before['tables'].items():
        new = after['tables'].get(name)
        if new is None:
            issues.append(f'table missing: {name}')
            continue
        columns = old['columns']
        if not set(columns).issubset(new['columns']):
            issues.append(f'columns removed/renamed: {name}')
            continue
        # Compare the OLD columns only. New columns/defaults and new rows may be
        # added, but existing rows, including duplicate multiplicity, must stay.
        try:
            old_rows = Counter(encoded({key: row[key] for key in columns}) for row in old['rows'])
            new_rows = Counter(encoded({key: row[key] for key in columns}) for row in new['rows'])
        except (KeyError, TypeError) as error:
            raise AuditError('Malformed row evidence.') from error
        missing = sum((old_rows - new_rows).values())
        if missing:
            issues.append(f'rows changed or lost: {name} ({missing})')
    for name, old in before['files'].items():
        if after['files'].get(name) != old:
            issues.append(f'file changed or missing: {name}')
    return issues


def save_new(snapshot: dict, destination: Path, source: Path) -> None:
    destination = destination.absolute()
    source = source.resolve()
    if destination.resolve().is_relative_to(source):
        raise AuditError('Report must be outside the library directory.')
    # No overwriting earlier evidence, and private mode for a newly created file.
    import os
    descriptor = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, 'w', encoding='utf-8') as stream:
        json.dump(snapshot, stream, ensure_ascii=False, indent=2)
        stream.write('\n')


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest='mode', required=True)
    save = modes.add_parser('capture')
    save.add_argument('--data-dir', type=Path, required=True)
    save.add_argument('--output', type=Path, required=True)
    save.add_argument('--confirm-app-closed', action='store_true')
    diff = modes.add_parser('compare')
    diff.add_argument('before', type=Path)
    diff.add_argument('after', type=Path)
    args = parser.parse_args()
    try:
        if args.mode == 'capture':
            if not args.confirm_app_closed:
                raise AuditError('Quit all Manjian versions and pause sync, then use --confirm-app-closed.')
            snapshot = capture(args.data_dir)
            save_new(snapshot, args.output, args.data_dir)
            print('Captured offline data hashes. No backup or native installation test was performed.')
            return 0
        issues = compare(json.loads(args.before.read_text()), json.loads(args.after.read_text()))
        if issues:
            print('\n'.join(issues))
            print('NOT ACCEPTED. Review each change; do not reset the library to make this check pass.')
            return 1
        print('Recorded rows and files preserved. Keychain, permissions, and real DMG installation still require evidence.')
        return 0
    except (AuditError, OSError, ValueError, KeyError, sqlite3.Error) as error:
        print(f'Upgrade audit stopped: {error}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
