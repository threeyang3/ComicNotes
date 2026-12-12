import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { Accounts, Rejection } from '../src/accounts.mjs';
import { EmailCodes, optionsFor } from '../src/email_codes.mjs';
import { createSql } from './sql.mjs';

const hash = value => createHash('sha256').update(value).digest('hex');
const random = () => randomBytes(16).toString('hex');
const config = {
  BREVO_API_KEY: random(), BREVO_SENDER_EMAIL: 'no-reply@example.org',
  EMAIL_CODE_SECRET: random() + random(),
};
const email = 'test@example.org';
const credentials = { username: 'reader', password: random() };
const denied = code => e => e instanceof Rejection && e.message === code;
const bearer = session => 'Bearer ' + session.token;

function setup(t, deliver = async () => true) {
  const { sqlite, sql, close } = createSql();
  t.after(close);
  const schema = readFileSync(new URL('../src/accounts.sql', import.meta.url), 'utf8');
  sql.exec(schema);
  const pending = [], messages = [];
  const storage = {
    sql,
    transactionSync(fn) {
      sqlite.exec('BEGIN');
      try {
        const result = fn();
        sqlite.exec('COMMIT');
        return result;
      } catch (e) {
        sqlite.exec('ROLLBACK');
        throw e;
      }
    },
  };
  const codes = new EmailCodes({ storage, waitUntil: p => pending.push(p) }, config, async (_, msg) => {
    messages.push(msg);
    return deliver();
  });
  const invite = random(), alternate = random();
  const auth = new Accounts(storage, {
    [hash(invite)]: Date.now() + 60000, [hash(alternate)]: Date.now() + 60000,
  }, codes);
  const advance = () => sql.exec('UPDATE email_sends SET sent_at=sent_at-61000');
  const request = async (body, header) => {
    const before = messages.length;
    assert.deepEqual(auth.requestCode(body, header), { ok: true });
    await Promise.all(pending.splice(0));
    if (messages.length > before) return messages.at(-1).code;
  };
  return { auth, invite, alternate, sql, messages, request, advance, pending, schema };
}

test('missing configuration and unrecognized modes never open registration', () => {
  for (const field of Object.keys(config)) {
    assert.deepEqual(optionsFor({ ...config, [field]: '', REGISTRATION_MODE: 'open' }),
      { emailEnabled: false, inviteRequired: true });
  }
  assert.equal(optionsFor({ ...config, EMAIL_CODE_SECRET: random() }).emailEnabled, false);
  assert.equal(optionsFor({ ...config, REGISTRATION_MODE: 'true' }).inviteRequired, true);
  assert.equal(optionsFor({ ...config, REGISTRATION_MODE: 'open' }).inviteRequired, false);
});

test('verification is invitation-bound, expires, limits guesses and stores only opaque proofs', async t => {
  const { auth, invite, alternate, sql, request, advance } = setup(t);
  const send = { purpose: 'register', email, invite };
  assert.throws(() => auth.requestCode({ ...send, invite: random() }), denied('invalidInvite'));
  assert.throws(() => auth.requestCode({ ...send, email: 'bad' }), denied('invalidEmail'));
  assert.throws(() => auth.requestCode({ ...send, cover: 'data' }), denied('invalid'));
  const code = await request(send);
  assert.match(code, /^[0-9]{6}$/);
  const registration = { ...credentials, email, code, invite };
  for (const table of ['email_sends', 'email_codes']) {
    const row = sql.exec('SELECT * FROM ' + table).one();
    for (const value of [code, email, invite]) assert.ok(!Object.values(row).includes(value));
  }
  assert.equal(await request(send), undefined);
  assert.throws(() => auth.register({ ...registration, invite: alternate }), denied('invalidCode'));
  const wrong = code === '000000' ? '000001' : '000000';
  for (let attempt = 0; attempt < 5; attempt++) {
    assert.throws(() => auth.register({ ...registration, code: wrong }), denied('invalidCode'));
  }
  assert.equal(sql.exec('SELECT remaining FROM email_codes').one().remaining, 0);
  assert.throws(() => auth.register(registration), denied('invalidCode'));
  advance();
  const next = await request(send);
  sql.exec('UPDATE email_codes SET expires_at=?', Date.now() - 1);
  assert.throws(() => auth.register({ ...registration, code: next }), denied('invalidCode'));
  assert.deepEqual(sql.exec('SELECT * FROM redeemed').toArray(), []);
});

test('delayed and failed delivery cannot activate another challenge or admit an unverified code', async t => {
  const responses = [];
  const { auth, invite, sql, messages, advance, pending } =
    setup(t, () => new Promise(resolve => responses.push(resolve)));
  const send = { purpose: 'register', email, invite };
  auth.requestCode(send);
  advance();
  auth.requestCode(send);
  const registration = { ...credentials, email, invite, code: messages.at(-1).code };
  responses[0](true);
  await pending[0];
  assert.equal(sql.exec('SELECT ready FROM email_codes').one().ready, 0);
  assert.throws(() => auth.register(registration), denied('invalidCode'));
  responses[1](false);
  await pending[1];
  assert.deepEqual(sql.exec('SELECT * FROM email_codes').toArray(), []);
  assert.throws(() => auth.register(registration), denied('invalidCode'));
});

test('rolling recipient and global send limits apply before provider submission', async t => {
  const { request, invite, sql, advance } = setup(t);
  const send = { purpose: 'register', email, invite };
  for (let i = 0; i < 5; i++) {
    assert.ok(await request(send));
    advance();
  }
  assert.equal(await request(send), undefined);
  sql.exec('UPDATE email_sends SET sent_at=sent_at-3600000');
  assert.ok(await request(send));
  for (let i = 0; i < 264; i++) {
    sql.exec('INSERT INTO email_sends VALUES (?,?,?)', random(), random(), Date.now());
  }
  assert.equal(await request({ ...send, email: 'other@example.org' }), undefined);
  sql.exec('UPDATE email_sends SET sent_at=0');
  assert.ok(await request(send));
  assert.equal(sql.exec('SELECT COUNT(*) AS n FROM email_sends').one().n, 1);
});

test('registration failure rolls back code, email and invite together', async t => {
  const { auth, invite, sql, request } = setup(t);
  const code = await request({ purpose: 'register', email, invite });
  const body = { ...credentials, email, invite, code };
  sql.exec(`CREATE TRIGGER unavailable BEFORE INSERT ON sessions
    BEGIN SELECT RAISE(ABORT, 'unavailable'); END;`);
  assert.throws(() => auth.register(body), /unavailable/);
  assert.deepEqual(sql.exec('SELECT * FROM account_emails').toArray(), []);
  sql.exec('DROP TRIGGER unavailable');
  const saved = auth.register(body);
  assert.equal(saved.username, credentials.username);
  assert.deepEqual(sql.exec('SELECT * FROM email_codes').toArray(), []);
});

test('password recovery keeps the account ID, revokes every session and clears other pending codes', async t => {
  const { auth, invite, request, advance, sql } = setup(t);
  const code = await request({ purpose: 'register', email, invite });
  const first = auth.register({ ...credentials, invite, code, email: email.toUpperCase() }, 'ios');
  const second = auth.login({ ...credentials, username: email }, 'linux');
  advance();
  const login = await request({ email, purpose: 'login' });
  assert.throws(() => auth.reset({ email, code: login, password: random() }), denied('invalidCode'));
  assert.equal(await request({ email, purpose: 'reset' }), undefined);
  advance();
  const password = random();
  const recovery = { email, password, code: await request({ email, purpose: 'reset' }) };
  sql.exec('UPDATE accounts SET failures=10, retry_at=?', Date.now() + 10000);
  auth.reset(recovery);
  assert.throws(() => auth.reset(recovery), denied('invalidCode'));
  assert.throws(() => auth.loginByCode({ email, code: login }), denied('invalidCode'));
  for (const session of [first, second]) {
    assert.throws(() => auth.session(bearer(session)), denied('expired'));
  }
  assert.deepEqual(sql.exec('SELECT * FROM session_platform').toArray(), []);
  assert.throws(() => auth.login(credentials), denied('invalidCredentials'));
  assert.equal(auth.login({ username: email, password }).accountId, first.accountId);
});

test('binding verifies password and session, changing email invalidates old recovery, deletion cascades', async t => {
  const { auth, invite, alternate, request, advance, sql } = setup(t);
  const { password } = credentials;
  const first = auth.register({ ...credentials, invite });
  const other = auth.login(credentials);
  const header = bearer(first);
  const send = { purpose: 'bind', email, password };
  assert.throws(() => auth.requestCode({ ...send, password: random() }, header), denied('invalidCredentials'));
  const binding = { email, password, code: await request(send, header) };
  assert.throws(() => auth.bind(bearer(other), binding), denied('invalidCode'));
  auth.bind(header, binding);
  assert.throws(() => auth.session(bearer(other)), denied('expired'));
  assert.throws(() => auth.bind(header, binding), denied('invalidCode'));
  advance();
  const duplicate = await request({ purpose: 'register', email, invite: alternate });
  assert.throws(() => auth.register({ ...credentials, username: 'other', invite: alternate,
    email, code: duplicate }), denied('emailTaken'));
  advance();
  const reset = await request({ purpose: 'reset', email });
  const next = 'changed@example.org';
  const code = await request({ ...send, email: next }, header);
  auth.bind(header, { email: next, password, code });
  assert.throws(() => auth.reset({ email, password, code: reset }), denied('invalidCode'));
  assert.throws(() => auth.login({ username: email, password }), denied('invalidCredentials'));
  assert.equal(auth.login({ username: next, password }).accountId, first.accountId);
  advance();
  const otp = await request({ email: next, purpose: 'login' });
  auth.loginByCode({ email: next, code: otp });
  assert.throws(() => auth.loginByCode({ email: next, code: otp }), denied('invalidCode'));
  advance();
  await request({ email: next, purpose: 'reset' });
  auth.remove(auth.session(header), { password });
  for (const table of ['account_emails', 'sessions', 'email_codes']) {
    assert.deepEqual(sql.exec('SELECT * FROM ' + table).toArray(), []);
  }
  assert.equal(await request({ email: next, purpose: 'reset' }), undefined);
});

test('upgrading an existing directory preserves invitations, unlabelled sessions and accounts', t => {
  const { auth, invite, sql, schema } = setup(t);
  for (const table of ['account_emails', 'session_platform', 'email_codes', 'email_sends']) {
    sql.exec('DROP TABLE ' + table);
  }
  const saved = auth.register({ ...credentials, invite });
  sql.exec(schema);
  sql.exec(schema);
  const header = bearer(saved);
  const user = auth.session(header);
  const info = auth.security(user, header);
  assert.equal(info.email, null);
  assert.equal(info.devices[0].platform, 'unknown');
  assert.equal(info.devices[0].current, true);
  assert.throws(() => auth.register({ ...credentials, invite }), denied('invalidInvite'));
  assert.equal(auth.login(credentials).accountId, user.accountId);
});
