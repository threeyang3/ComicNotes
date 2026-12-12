CREATE TABLE IF NOT EXISTS accounts (
  id TEXT PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  salt TEXT NOT NULL,
  verifier TEXT NOT NULL,
  failures INTEGER NOT NULL DEFAULT 0,
  retry_at INTEGER NOT NULL DEFAULT 0
) STRICT;
CREATE TABLE IF NOT EXISTS sessions (
  digest TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
) STRICT;
CREATE INDEX IF NOT EXISTS sessions_by_account ON sessions(account_id, expires_at DESC);
CREATE INDEX IF NOT EXISTS sessions_by_expiry ON sessions(expires_at);
-- A deleted account must not make its invitation reusable.
CREATE TABLE IF NOT EXISTS redeemed (
  digest TEXT PRIMARY KEY,
  expires_at INTEGER NOT NULL
) STRICT;

-- Additive schema. Existing account IDs, redeemed invites and sessions remain valid.
CREATE TABLE IF NOT EXISTS account_emails (
  account_id TEXT PRIMARY KEY REFERENCES accounts(id) ON DELETE CASCADE,
  email TEXT NOT NULL UNIQUE
) STRICT;
CREATE TABLE IF NOT EXISTS session_platform (
  digest TEXT PRIMARY KEY REFERENCES sessions(digest) ON DELETE CASCADE,
  platform TEXT NOT NULL
) STRICT;
CREATE TABLE IF NOT EXISTS email_codes (
  address_key TEXT NOT NULL,
  purpose TEXT NOT NULL,
  owner_id TEXT REFERENCES accounts(id) ON DELETE CASCADE,
  scope TEXT NOT NULL,
  nonce TEXT NOT NULL,
  proof TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  remaining INTEGER NOT NULL,
  ready INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (address_key, purpose)
) STRICT;
CREATE INDEX IF NOT EXISTS codes_by_owner ON email_codes(owner_id);
CREATE TABLE IF NOT EXISTS email_sends (
  address_key TEXT NOT NULL,
  sender_key TEXT NOT NULL,
  sent_at INTEGER NOT NULL
) STRICT;
CREATE INDEX IF NOT EXISTS sends_by_time ON email_sends(sent_at);
