CREATE TABLE IF NOT EXISTS reading_progress (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  id TEXT NOT NULL CHECK (length(id) = 64 AND id NOT GLOB '*[^0-9a-f]*'),
  page INTEGER NOT NULL CHECK (page >= 0 AND page < 10000000),
  completed INTEGER NOT NULL CHECK (completed IN (0, 1)),
  updated INTEGER NOT NULL CHECK (updated > 0),
  PRIMARY KEY (account_id, id)
) STRICT, WITHOUT ROWID;

-- Keep quota checks atomic with inserts. Counting all documents for every
-- upload would also charge scans for devices whose progress has not changed.
CREATE TABLE IF NOT EXISTS reading_progress_counts (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  entries INTEGER NOT NULL CONSTRAINT progress_row_limit CHECK (entries <= 20000)
) STRICT, WITHOUT ROWID;

CREATE TRIGGER IF NOT EXISTS count_new_progress AFTER INSERT ON reading_progress
BEGIN
  INSERT INTO reading_progress_counts (account_id, entries)
  VALUES (NEW.account_id, 1)
  ON CONFLICT (account_id) DO UPDATE SET entries = entries + 1;
END;

CREATE TRIGGER IF NOT EXISTS count_removed_progress AFTER DELETE ON reading_progress
BEGIN
  UPDATE reading_progress_counts SET entries = entries - 1
  WHERE account_id = OLD.account_id;
END;

-- One replaceable compressed snapshot, no version history or attachment bucket.
CREATE TABLE IF NOT EXISTS library_snapshots (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  payload TEXT NOT NULL CHECK(length(payload) <= 1048576)
) STRICT, WITHOUT ROWID;

-- Keep the original head readable without rebuilding existing databases.
CREATE TABLE IF NOT EXISTS library_parts (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  part INTEGER NOT NULL CHECK(part BETWEEN 1 AND 3),
  payload TEXT NOT NULL CHECK(length(payload) <= 1048576),
  PRIMARY KEY(account_id,part)
) STRICT, WITHOUT ROWID;

CREATE TABLE IF NOT EXISTS library_covers (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  digest TEXT NOT NULL,
  content BLOB NOT NULL CHECK(length(content) BETWEEN 1 AND 1048576),
  PRIMARY KEY(account_id,digest)
) STRICT, WITHOUT ROWID;
