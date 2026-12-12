import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { readProgress, writeProgress } from '../src/progress.mjs';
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
