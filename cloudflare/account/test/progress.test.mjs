import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { librarySnapshot, readProgress, writeProgress } from '../src/progress.mjs';
import { createSql } from './sql.mjs';

function setup(t) {
  const { sqlite, sql, close } = createSql();
  t.after(close);
  sqlite.exec(`
    CREATE TABLE accounts (id TEXT PRIMARY KEY);
    INSERT INTO accounts VALUES ('a'), ('b');
  `);
  sql.exec(readFileSync(new URL('../src/progress.sql', import.meta.url), 'utf8'));
  return { sqlite, sql };
}

function row(n, overrides = {}) {
  return {
    id: n.toString(16).padStart(64, '0'),
    page: 1, completed: false, updated: 1_750_000_000_000_012,
    ...overrides,
  };
}

const patch = 'splice-v1';
const digest = value => createHash('sha256').update(value).digest('hex');

test('conditional hits and stale library writes need only the current revision', t => {
  const { sql } = setup(t);
  const payload = 'H4sI' + 'A'.repeat(24);
  librarySnapshot(sql, 'a', { revision: 0, payload });
  const revisionOnly = {
    exec(query, ...values) {
      assert.match(query, /^SELECT revision FROM library_snapshots/);
      return sql.exec(query, ...values);
    },
  };
  assert.deepEqual(librarySnapshot(revisionOnly, 'a', null, 'splice-v1/1'),
    { revision: 1, patch, payload: null });
  assert.deepEqual(librarySnapshot(revisionOnly, 'a', null, 'splice-v1/1', '8192/' + digest(payload)),
    { revision: 1, patch, payload: null });
  assert.throws(() => librarySnapshot(revisionOnly, 'a', {
    revision: 2, patch, start: 12, end: 14, replacement: 'BB', digest: digest(payload),
  }), /libraryConflict/);
  for (const header of ['splice-v1/-1', 'splice-v1/01', 'splice-v1/1.0', 'splice-v1/9007199254740992']) {
    assert.throws(() => librarySnapshot(sql, 'a', null, header), RangeError);
  }
  for (const claim of ['-1', '0', '3', '1.2', '04', '4194308']) {
    assert.throws(() => librarySnapshot(sql, 'a', null, 'splice-v1/2', claim + '/' + digest(payload)), RangeError);
  }
  assert.throws(() => librarySnapshot(sql, 'a', null, 'splice-v1/2', '256/no-hash'), RangeError);
});

test('library splice validates bounds, shape, digest and final capacity before any mutation', t => {
  const { sql } = setup(t);
  const original = 'H4sI' + 'A'.repeat(24);
  librarySnapshot(sql, 'a', { revision: 0, payload: original });
  const edit = { revision: 1, patch, start: 5, end: 6, replacement: 'B', digest: digest(original) };
  for (const override of [
    { start: -1 }, { end: original.length + 1 }, { start: 2.5 }, { start: 7 },
    { replacement: 0 }, { digest: 'bad' }, { revision: 0 }, { patch: 'splice-v2' },
    { payload: original }, { accountId: 'b' }, { digest: '0'.repeat(64) },
    { replacement: '!', digest: digest(original.slice(0, 5) + '!' + original.slice(6)) },
    { start: 0, end: 4, replacement: 'AAAA', digest: digest('A'.repeat(28)) },
    { replacement: 'AAA', digest: digest('H4sI' + 'A'.repeat(26)) },
  ]) {
    assert.throws(() => librarySnapshot(sql, 'a', { ...edit, ...override }), RangeError);
    assert.deepEqual(librarySnapshot(sql, 'a', null), { revision: 1, payload: original });
  }
  const atQuota = { ...sql, databaseSize: 700000001 };
  assert.throws(() => librarySnapshot(atQuota, 'a', edit), /libraryCapacity/);
});

test('splices cross 1 MiB part boundaries, skip unchanged parts and remove trailing chunks', t => {
  const { sql, sqlite } = setup(t);
  const size = 1048576;
  const original = 'H4sI' + 'A'.repeat(4 * size - 4);
  librarySnapshot(sql, 'a', { revision: 0, payload: original });
  const before = sqlite.prepare('SELECT total_changes() AS count').get().count;
  const updated = original.slice(0, size - 2) + 'BCDE' + original.slice(size + 2);
  assert.deepEqual(librarySnapshot(sql, 'a', { revision: 1, patch, start: size - 2, end: size + 2,
    replacement: 'BCDE', digest: digest(updated) }), { revision: 2 });
  assert.equal(sqlite.prepare('SELECT total_changes() AS count').get().count - before, 2);
  assert.deepEqual(librarySnapshot(sql, 'a', null), { revision: 2, payload: updated });
  assert.throws(() => librarySnapshot(sql, 'a', { revision: 2, patch, start: 4, end: 4,
    replacement: 'BBBB', digest: digest(updated) }), /libraryCapacity/);
  assert.deepEqual(librarySnapshot(sql, 'a', { revision: 2, patch, start: 28, end: updated.length,
    replacement: '', digest: digest(updated.slice(0, 28)) }), { revision: 3 });
  assert.equal(sql.exec('SELECT count(*) AS n FROM library_parts').one().n, 0);
  assert.deepEqual(librarySnapshot(sql, 'a', null), { revision: 3, payload: updated.slice(0, 28) });
});

test('each account owns its records; removing the account erases its progress and quota', t => {
  const { sql, sqlite } = setup(t);
  const a = row(1);
  const b = row(1, { page: 7, completed: true });
  assert.deepEqual(writeProgress(sql, 'a', { rows: [a] }), { changed: 1 });
  assert.deepEqual(readProgress(sql, 'b', null), { rows: [], next: null });
  writeProgress(sql, 'b', { rows: [b] });
  assert.deepEqual(readProgress(sql, 'a', null), { rows: [a], next: null });
  sqlite.exec("DELETE FROM accounts WHERE id = 'a'");
  assert.deepEqual(readProgress(sql, 'a', null), { rows: [], next: null });
  assert.deepEqual(readProgress(sql, 'b', null), { rows: [b], next: null });
  assert.equal(sql.exec('SELECT count(*) AS n FROM reading_progress_counts').one().n, 1);
  assert.throws(() => writeProgress(sql, 'a', { rows: [a] }), /FOREIGN KEY/);
});

test('merges converge on the newest time, completion, then page and allow later rereads', t => {
  const { sql } = setup(t);
  const updated = row(0).updated;
  const writes = [
    row(0),
    row(0, { page: 5 }),
    row(0, { page: 2, completed: true }),
    row(0, { page: 6, completed: true }),
    row(0, { page: 0, updated: updated + 1 }),
  ];
  for (const entry of writes) {
    assert.deepEqual(writeProgress(sql, 'a', { rows: [entry] }), { changed: 1 });
    assert.deepEqual(writeProgress(sql, 'a', { rows: [entry] }), { changed: 0 });
  }
  for (const entry of [...writes].reverse()) {
    assert.deepEqual(writeProgress(sql, 'a', { rows: [entry] }), { changed: 0 });
  }
  assert.deepEqual(readProgress(sql, 'a'), { rows: [writes.at(-1)], next: null });
});

test('a page uses a stable exclusive cursor and never leaks another account', t => {
  const { sql } = setup(t);
  const rows = Array.from({ length: 500 }, (_, i) => row(i));
  assert.deepEqual(writeProgress(sql, 'a', { rows: [...rows].reverse() }), { changed: 500 });
  writeProgress(sql, 'b', { rows: [row(501)] });
  assert.deepEqual(readProgress(sql, 'a'), { rows, next: null });
  writeProgress(sql, 'a', { rows: [row(502)] });
  const first = readProgress(sql, 'a');
  assert.deepEqual(first, { rows, next: row(499).id });
  assert.deepEqual(readProgress(sql, 'a', first.next), { rows: [row(502)], next: null });
  assert.deepEqual(readProgress(sql, 'a', row(502).id), { rows: [], next: null });
});

test('invalid batches fail before any write, including raw metadata and attachments', t => {
  const { sql } = setup(t);
  for (const key of ['', 1, 'a'.repeat(63), 'A'.repeat(64), 'g'.repeat(64), 'b'.repeat(65)]) {
    assert.throws(() => readProgress(sql, 'a', key), RangeError);
    assert.throws(() => writeProgress(sql, 'a', { rows: [row(0, { id: key })] }), RangeError);
  }
  for (const bad of [
    null, [], false, { id: row(0).id }, row(0, { page: -1 }),
    row(0, { page: 10_000_000 }), row(0, { page: 1.5 }), row(0, { page: '2' }),
    row(0, { completed: 1 }), row(0, { updated: 0 }), row(0, { updated: 1.5 }),
    row(0, { updated: (Date.now() + 360_000) * 1000 }),
    row(0, { title: 'private' }), row(0, { cover: 'data:image/png' }),
    row(0, { account_id: 'b' }), row(1, { page: 2 }),
  ]) {
    assert.throws(() => writeProgress(sql, 'a', { rows: [row(1), bad] }), RangeError);
  }
  for (const bad of [
    null, 42, [], {}, { rows: {} }, { rows: [row(0)], token: 'test' },
    { rows: Array.from({ length: 501 }, (_, i) => row(i)) },
  ]) {
    assert.throws(() => writeProgress(sql, 'a', bad), RangeError);
  }
  assert.deepEqual(writeProgress(sql, 'a', { rows: [] }), { changed: 0 });
  assert.deepEqual(readProgress(sql, 'a'), { rows: [], next: null });
});

test('quota rejects an entire batch atomically, allowing updates at capacity', t => {
  const { sql, sqlite } = setup(t);
  sqlite.exec(`
    WITH RECURSIVE docs(n) AS (
      VALUES(0) UNION ALL SELECT n + 1 FROM docs WHERE n < 19998
    )
    INSERT INTO reading_progress
    SELECT 'a', printf('%064x', n), 1, 0, 1 FROM docs;
  `);
  const over = { rows: [row(0, { page: 3 }), row(19999), row(20000)] };
  assert.throws(() => writeProgress(sql, 'a', over), RangeError);
  assert.equal(readProgress(sql, 'a').rows[0].page, 1);
  assert.deepEqual(readProgress(sql, 'a', row(19998).id), { rows: [], next: null });
  assert.deepEqual(writeProgress(sql, 'a', { rows: [row(19999)] }), { changed: 1 });
  assert.deepEqual(writeProgress(sql, 'a', { rows: [row(0)] }), { changed: 1 });
  assert.throws(() => writeProgress(sql, 'a', { rows: [row(20000)] }), RangeError);
  assert.deepEqual(writeProgress(sql, 'b', { rows: [row(20000)] }), { changed: 1 });
  sqlite.exec("DELETE FROM reading_progress WHERE account_id = 'a' AND id = printf('%064x', 1)");
  assert.deepEqual(writeProgress(sql, 'a', { rows: [row(20000)] }), { changed: 1 });
});
