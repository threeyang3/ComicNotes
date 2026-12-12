import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { Accounts, Rejection } from '../src/accounts.mjs';
import { createSql } from './sql.mjs';

const digest = value => createHash('sha256').update(value).digest('hex');
const credentials = { username: 'Reviewer', password: randomBytes(16).toString('hex') };

function setup(t) {
  const { sqlite, sql, close } = createSql();
  t.after(close);
  const schema = readFileSync(new URL('../src/accounts.sql', import.meta.url), 'utf8');
  sql.exec(schema);
  const invite = randomBytes(16).toString('hex');
  const directory = new Accounts({
    sql,
    transactionSync(action) {
      sqlite.exec('BEGIN');
      try {
        const result = action();
        sqlite.exec('COMMIT');
        return result;
      } catch (error) {
        sqlite.exec('ROLLBACK');
        throw error;
      }
    },
  }, { [digest(invite)]: Date.now() + 60000 });
  return { directory, sql, invite };
}

test('SQLite never receives raw credentials and expired sessions cannot be restored', t => {
  const { directory, sql, invite } = setup(t);
  const session = directory.register({ ...credentials, invite });
  const account = sql.exec('SELECT * FROM accounts').one();
  assert.equal(account.username, 'reviewer');
  assert.match(account.salt, /^[a-f0-9]{32}$/);
  assert.notEqual(account.verifier, credentials.password);
  assert.equal(sql.exec('SELECT digest FROM sessions').one().digest, digest(session.token));
  assert.equal(sql.exec('SELECT digest FROM redeemed').one().digest, digest(invite));
  sql.exec('UPDATE sessions SET expires_at=0');
  assert.throws(() => directory.session('Bearer ' + session.token), e =>
    e instanceof Rejection && e.message === 'expired');
});

test('failed registration rolls back the invite and account as a unit', t => {
  const { directory, sql, invite } = setup(t);
  sql.exec(`CREATE TRIGGER unavailable BEFORE INSERT ON sessions
    BEGIN SELECT RAISE(ABORT, 'storage unavailable'); END;`);
  assert.throws(() => directory.register({ ...credentials, invite }), /storage unavailable/);
  assert.equal(sql.exec('SELECT COUNT(*) AS n FROM accounts').one().n, 0);
  assert.equal(sql.exec('SELECT COUNT(*) AS n FROM redeemed').one().n, 0);
  sql.exec('DROP TRIGGER unavailable');
  assert.equal(directory.register({ ...credentials, invite }).username, 'reviewer');
});

test('an account cooldown survives new requests, success clears failures', t => {
  const { directory, sql, invite } = setup(t);
  directory.register({ ...credentials, invite });
  sql.exec('UPDATE accounts SET failures=4');
  assert.throws(() => directory.login({ ...credentials, password: credentials.password + 'x' }),
    e => e instanceof Rejection && e.message === 'invalidCredentials');
  assert.throws(() => directory.login(credentials), e =>
    e instanceof Rejection && e.message === 'limited');
  sql.exec('UPDATE accounts SET retry_at=0');
  directory.login(credentials);
  assert.equal(sql.exec('SELECT failures FROM accounts').one().failures, 0);
});
