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
