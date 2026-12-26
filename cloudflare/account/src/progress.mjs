import { createHash } from 'node:crypto';
import { Buffer } from 'node:buffer';
const keyPattern = /^[a-f0-9]{64}$/;
const pageSize = 500;

function validKey(value) {
  return typeof value === 'string' && keyPattern.test(value);
}

function hasFields(value, fields) {
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    Object.keys(value).length === fields.length &&
    fields.every(field => Object.hasOwn(value, field));
}

export function readProgress(sql, accountId, after = null) {
  if (after !== null && !validKey(after)) throw new RangeError();
  const results = sql.exec(`
    SELECT id, page, completed, updated FROM reading_progress
    WHERE account_id = ? AND id > ? ORDER BY id LIMIT ?
  `, accountId, after ?? '', pageSize + 1).toArray();
  const rows = results.slice(0, pageSize).map(row => ({
    ...row,
    completed: row.completed === 1,
  }));
  return { rows, next: results.length > pageSize ? rows.at(-1).id : null };
}

function validateBatch(body) {
  if (!hasFields(body, ['rows']) || !Array.isArray(body.rows) ||
      body.rows.length > pageSize) throw new RangeError();
  const seen = new Set();
  const latest = (Date.now() + 5 * 60 * 1000) * 1000;
  for (const row of body.rows) {
    if (!hasFields(row, ['id', 'page', 'completed', 'updated']) ||
        !validKey(row.id) || seen.has(row.id) ||
        !Number.isInteger(row.page) || row.page < 0 || row.page >= 10_000_000 ||
        typeof row.completed !== 'boolean' ||
        !Number.isSafeInteger(row.updated) || row.updated <= 0 ||
        row.updated > latest) throw new RangeError();
    seen.add(row.id);
  }
}

export function writeProgress(sql, accountId, body) {
  validateBatch(body);
  if (body.rows.length === 0) return { changed: 0 };

  // One bound JSON array keeps the entire page atomic. Tie-breaking matches
  // compareReadingProgressForSync in the local library. RETURNING counts only
  // changed documents, independent of the quota triggers' own writes.
  try {
    const results = sql.exec(`
      INSERT INTO reading_progress (account_id, id, page, completed, updated)
      SELECT ?, json_extract(value, '$.id'), json_extract(value, '$.page'),
             json_extract(value, '$.completed'), json_extract(value, '$.updated')
      FROM json_each(?) WHERE true
      ON CONFLICT (account_id, id) DO UPDATE SET
        page = excluded.page,
        completed = excluded.completed,
        updated = excluded.updated
      WHERE (excluded.updated, excluded.completed, excluded.page) >
            (reading_progress.updated, reading_progress.completed, reading_progress.page)
      RETURNING 1 AS changed
    `, accountId, JSON.stringify(body.rows)).toArray();
    return { changed: results.length };
  } catch (error) {
    if ([error, error.cause].some(e => e?.message?.includes('progress_row_limit'))) {
      throw new RangeError('capacity');
    }
    throw error;
  }
}

const partSize = 1048576;
const maxPayload = 4 * partSize;
const patch = 'splice-v1';
const digestText = text => createHash('sha256').update(text).digest('hex');

function currentRevision(sql, accountId) {
  return sql.exec('SELECT revision FROM library_snapshots WHERE account_id=?',
    accountId).toArray()[0]?.revision ?? 0;
}

function readSnapshot(sql, accountId) {
  const head = sql.exec('SELECT revision,payload FROM library_snapshots WHERE account_id=?',
    accountId).toArray()[0] ?? { revision: 0, payload: '' };
  if (head.payload.length === partSize) {
    for (const row of sql.exec('SELECT payload FROM library_parts WHERE account_id=? ORDER BY part', accountId)) {
      head.payload += row.payload;
    }
  }
  return head;
}

// Clients opt in by header, so old clients still receive exactly two fields.
// Even a 4 MiB library needs only a revision lookup on a conditional hit.
function readLibrary(sql, accountId, offer, prefix) {
  if (offer === null) return readSnapshot(sql, accountId);
  const match = /^splice-v1(?:\/(0|[1-9]\d{0,15}))?$/.exec(offer);
  if (!match) throw new RangeError();
  const known = Number(match[1] ?? 0);
  if (!Number.isSafeInteger(known)) throw new RangeError();
  const proof = prefix === null ? null : /^([1-9]\d{0,6})\/([a-f0-9]{64})$/.exec(prefix);
  const prefixLength = Number(proof?.[1] ?? 0);
  if (prefix !== null && (!proof || prefixLength % 4 || prefixLength > maxPayload)) throw new RangeError();
  if (known > 0 && currentRevision(sql, accountId) === known) {
    return { revision: known, payload: null, patch };
  }
  // A changed revision can reuse a common catalog without retaining any old
  // snapshots. Only hash the current bytes after the cheap revision check.
  const { revision, payload } = readSnapshot(sql, accountId);
  if (proof && known > 0 && revision > known && prefixLength > 192 && prefixLength < payload.length &&
      digestText(payload.slice(0, prefixLength)) === proof[2]) {
    return { revision, patch, prefixLength, suffix: payload.slice(prefixLength), digest: digestText(payload) };
  }
  return { revision, payload, patch };
}

// Called inside transactionSync after session validation. A splice targets the
// exact encoded snapshot that the client merged, never another user's bytes.
export function librarySnapshot(sql, accountId, body, offer = null, prefix = null) {
  if (body === null) return readLibrary(sql, accountId, offer, prefix);
  const splice = hasFields(body, ['revision', 'patch', 'start', 'end', 'replacement', 'digest']);
  if (!Number.isSafeInteger(body?.revision) || body.revision < 0 ||
      body.revision === Number.MAX_SAFE_INTEGER) throw new RangeError();
  const { revision, start, end, replacement } = body;
  if (splice) {
    if (body.patch !== patch || !revision || !validKey(body.digest) ||
        !Number.isSafeInteger(start) || !Number.isSafeInteger(end) ||
        start < 0 || end < start || end > maxPayload || typeof replacement !== 'string') throw new RangeError();
  } else if (!hasFields(body, ['revision', 'payload']) || typeof body.payload !== 'string') {
    throw new RangeError();
  }
  if (sql.databaseSize > 700000000) throw new RangeError('libraryCapacity');
  if (currentRevision(sql, accountId) !== revision) throw new RangeError('libraryConflict');
  let payload = body.payload;
  if (splice) {
    const base = readSnapshot(sql, accountId).payload;
    if (end > base.length) throw new RangeError();
    if (base.length - (end - start) + replacement.length > maxPayload) throw new RangeError('libraryCapacity');
    payload = base.slice(0, start) + replacement + base.slice(end);
    if (payload === base) throw new RangeError();
  }
  if (payload.length > maxPayload) throw new RangeError('libraryCapacity');
  if (!payload.startsWith('H4sI') || payload.length < 28 ||
      payload.length % 4 || !/^[A-Za-z0-9+/]+={0,2}$/.test(payload)) throw new RangeError();
  if (splice && digestText(payload) !== body.digest) {
    throw new RangeError('libraryConflict');
  }
  sql.exec(`INSERT INTO library_snapshots VALUES(?,?,?)
    ON CONFLICT(account_id) DO UPDATE SET revision=excluded.revision,payload=excluded.payload`,
    accountId, revision + 1, payload.slice(0, partSize));
  sql.exec('DELETE FROM library_parts WHERE account_id=? AND part>=?',
    accountId, Math.ceil(payload.length / partSize));
  for (let offset = partSize; offset < payload.length; offset += partSize) {
    sql.exec(`INSERT INTO library_parts VALUES(?,?,?)
      ON CONFLICT(account_id,part) DO UPDATE SET payload=excluded.payload
      WHERE payload<>excluded.payload`,
      accountId, offset / partSize, payload.slice(offset, offset + partSize));
  }
  return { revision: revision + 1 };
}

// A client reconciles only after publishing the matching snapshot. Never
// retire assets on behalf of a stale device or on a partial snapshot.
export function coverExchange(sql, accountId, body) {
  if (!Number.isSafeInteger(body?.revision)) throw new RangeError();
  const head = sql.exec('SELECT revision FROM library_snapshots WHERE account_id=?',
    accountId).toArray()[0];
  if (!head || body.revision !== head.revision) throw new RangeError('libraryConflict');
  if (hasFields(body, ['revision', 'keep'])) {
    if (!Array.isArray(body.keep) || body.keep.length > 512 ||
        !body.keep.every(validKey)) throw new RangeError();
    sql.exec(`DELETE FROM library_covers WHERE account_id=? AND digest NOT IN
      (SELECT value FROM json_each(?))`, accountId, JSON.stringify(body.keep));
    const rows = sql.exec('SELECT digest,length(content) AS size FROM library_covers WHERE account_id=?',
      accountId).toArray();
    return { stored: rows.map(row => row.digest), used: rows.reduce((sum, row) => sum + row.size, 0) };
  }
  if (!validKey(body.digest)) throw new RangeError();
  if (hasFields(body, ['revision', 'digest'])) {
    const row = sql.exec('SELECT content FROM library_covers WHERE account_id=? AND digest=?',
      accountId, body.digest).toArray()[0];
    return { image: row ? Buffer.from(row.content).toString('base64') : null };
  }
  if (!hasFields(body, ['revision', 'digest', 'image']) || typeof body.image !== 'string' ||
      body.image.length > 1398104) throw new RangeError();
  const bytes = Buffer.from(body.image, 'base64');
  if (!bytes.length || bytes.length > 1048576 || bytes.toString('base64') !== body.image ||
      createHash('sha256').update(bytes).digest('hex') !== body.digest) throw new RangeError();
  const usage = sql.exec(`SELECT count(*) AS items,coalesce(sum(length(content)),0) AS used
    FROM library_covers WHERE account_id=?`, accountId).one();
  if (usage.items >= 512 || usage.used + bytes.length > 24 * 1048576 ||
      sql.databaseSize >= 480000000) throw new RangeError('coverCapacity');
  sql.exec('INSERT OR IGNORE INTO library_covers VALUES(?,?,?)', accountId, body.digest, bytes);
  return { ok: true };
}
