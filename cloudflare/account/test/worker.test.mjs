import { mintLocalInvite } from '../src/local_invites.mjs';
import { servePage } from '../src/opds_pages.mjs';
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { createRequire } from 'node:module';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';

const require = createRequire(import.meta.url);
const { Miniflare, convertV4MiniflareOptions } = require('miniflare');

const invite = () => randomBytes(16).toString('hex');
const hash = code => createHash('sha256').update(code).digest('hex');
const password = randomBytes(16).toString('hex');
const identity = { username: 'reader_1', password };
const email = 'reader@example.invalid';
const mail = {
  BREVO_API_KEY: 'test-only',
  BREVO_SENDER_EMAIL: 'mail@example.invalid',
  EMAIL_CODE_SECRET: randomBytes(32).toString('hex'),
};

async function setup(t, codes, bindings = {}, { origin, syncLimit = 180 } = {}) {
  const outbox = [];
  const config = {
    name: 'account-test',
    unsafeInspectDurableObjects: true,
    cf: false,
    compatibilityFlags: ['nodejs_compat'],
    compatibilityDate: '2026-12-01',
    modules: ['worker.mjs', 'accounts.mjs', 'progress.mjs', 'brevo.mjs', 'email_codes.mjs',
      'local_invites.mjs', 'opds_pages.mjs', 'accounts.sql', 'progress.sql', 'catalog.html']
      .map(name => ({ path: 'src/' + name, type: name.endsWith('.mjs') ? 'ESModule' : 'Text' })),
    durableObjects: { ACCOUNTS: { className: 'AccountDirectory', useSQLite: true } },
    bindings: { INVITE_HASHES: JSON.stringify(codes), ...bindings },
    // Intercept every outbound request, including tests that expect no mail.
    async outboundService(request) {
      if (origin && new URL(request.url).origin === 'https://books.invalid') return origin(request);
      if (request.method !== 'POST' || request.url !== 'https://api.brevo.com/v3/smtp/email' ||
          request.headers.get('api-key') !== mail.BREVO_API_KEY) {
        return new Response(null, { status: 403 });
      }
      outbox.push(await request.json());
      return Response.json({ messageId: 'simulated' }, { status: 201 });
    },
    ratelimits: {
      AUTH_GATE: { namespace_id: '614101', simple: { limit: 100, period: 60 } },
      SYNC_GATE: { namespace_id: '614102', simple: { limit: syncLimit, period: 60 } },
    },
  };
  const mf = new Miniflare(convertV4MiniflareOptions ? convertV4MiniflareOptions(config) : config);
  t.after(() => mf.dispose());
  t.after(() => assert.equal(outbox.length, 0, 'unexpected mail'));
  await mf.ready;
  const request = async (path, status, body, token, platform, library, prefix) => {
    const response = await mf.dispatchFetch('https://local.invalid/v1/' + path, {
      method: body ? 'POST' : 'GET',
      headers: {
        'Content-Type': 'application/json',
        ...(token ? { Authorization: 'Bearer ' + token } : {}),
        ...(platform ? { 'X-Manjian-Platform': platform } : {}),
        ...(library ? { 'X-Manjian-Library': library } : {}),
        ...(prefix ? { 'X-Manjian-Library-Prefix': prefix } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    assert.equal(response.headers.get('cache-control'), 'no-store');
    const result = await response.json();
    assert.equal(response.status, status, path + ' ' + (result.error ?? 'unexpected status'));
    if (status >= 400) assert.deepEqual(Object.keys(result), ['error']);
    return result;
  };
  const db = await mf.unsafeGetDurableObjectStorage(config.name, 'AccountDirectory',
    { name: 'invite-directory-v1' });
  async function requestCode(body, token) {
    assert.deepEqual(await request('email/code', 200, { email, ...body }, token), { ok: true });
    // Delivery runs under waitUntil. Wait for its acknowledgement before using the message.
    const deadline = Date.now() + 2000;
    const query = 'SELECT 1 FROM email_codes WHERE purpose=? AND ready=1';
    while (!(await db.exec(query, body.purpose)).length) {
      if (Date.now() >= deadline) assert.fail('mock delivery did not complete');
      await delay(10);
    }
    assert.equal(outbox.length, 1);
    const message = outbox.shift();
    assert.deepEqual(message.to, [{ email }]);
    const digits = message.textContent.match(/\b\d{6}\b/g);
    assert.equal(digits?.length, 1);
    return { email, code: digits[0] };
  }
  // Age only send history in the test's temporary SQLite database.
  const expireCooldown = () => db.exec('UPDATE email_sends SET sent_at=sent_at-61000');
  return { request, requestCode, expireCooldown, db, mf };
}

test('one-use invites, normalized sign-in, scoped sessions, progress and deletion', async t => {
  const first = invite(), second = invite(), expired = invite();
  const { request } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
    [hash(expired)]: Date.now() - 1,
  });
  await request('register', 403, { ...identity, invite: expired });
  await request('register', 400, { ...identity, invite: first, password: 'short' });
  const saved = await request('register', 201, { ...identity, invite: first });
  assert.match(saved.token, /^[a-f0-9]{64}$/);
  await request('register', 403, { ...identity, invite: first });
  await request('register', 409, { ...identity, invite: second });
  const other = await request('register', 201, { ...identity, username: 'reader_2', invite: second });
  await request('login', 401, { ...identity, password: password + 'x' });
  const login = await request('login', 200, { ...identity, username: 'READER_1' });
  assert.equal(login.accountId, saved.accountId);
  assert.notEqual(login.token, saved.token);
  const restored = await request('session', 200, undefined, saved.token);
  assert.deepEqual(restored, { username: 'reader_1', expiresAt: saved.expiresAt, accountId: saved.accountId });
  const row = { id: hash('book'), page: 7, completed: true, updated: Date.now() * 1000 };
  await request('progress', 401, { rows: [row] });
  await request('progress', 400, { rows: [{ ...row, cover: 'file' }] }, saved.token);
  await request('progress', 200, { rows: [row] }, saved.token);
  assert.deepEqual((await request('progress', 200, undefined, login.token)).rows, [row]);
  assert.deepEqual((await request('progress', 200, undefined, other.token)).rows, []);
  await request('logout', 200, {}, saved.token);
  await request('session', 401, undefined, saved.token);
  await request('delete', 401, { password: password + '!' }, login.token);
  await request('delete', 200, { password }, login.token);
  await request('progress', 401, undefined, login.token);
  await request('register', 403, { ...identity, invite: first });
  await request('login', 401, identity);
  await request('session', 200, undefined, other.token);
});

test('missing invitations, invalid routes and oversized bodies fail closed', async t => {
  const { request } = await setup(t, {});
  await request('register', 403, { ...identity, invite: invite() });
  await request('login', 413, { ...identity, password: 'a'.repeat(4096) });
  await request('session?token=bad', 400);
  await request('progress?after=bad', 400);
  await request('upload', 404, {});
});

test('open registration needs a verified email, login codes are single use and reset revokes sessions', async t => {
  const { request, requestCode, expireCooldown } = await setup(t, {}, { ...mail, REGISTRATION_MODE: 'open' });
  assert.deepEqual(await request('options', 200), { emailEnabled: true, inviteRequired: false });
  const fields = { ...identity, invite: '' };
  assert.deepEqual(await request('register', 400, fields), { error: 'emailRequired' });
  for (const purpose of ['login', 'reset']) {
    assert.deepEqual(await request('email/code', 200, { email, purpose }), { ok: true });
  }
  const proof = await requestCode({ purpose: 'register', invite: '', email: email.toUpperCase() });
  const saved = await request('register', 201, { ...fields, ...proof });
  assert.equal((await request('security', 200, undefined, saved.token)).email, email);
  assert.deepEqual(await request('email/code', 200, { purpose: 'login', email }), { ok: true });

  await expireCooldown();
  const loginProof = await requestCode({ purpose: 'login' });
  const signedIn = await request('email/login', 200, loginProof, undefined, 'ios');
  assert.equal(signedIn.accountId, saved.accountId);
  assert.deepEqual(await request('email/login', 400, loginProof), { error: 'invalidCode' });

  await expireCooldown();
  const resetProof = await requestCode({ purpose: 'reset' });
  const updated = { ...resetProof, password: randomBytes(16).toString('hex') };
  assert.deepEqual(await request('email/login', 400, resetProof), { error: 'invalidCode' });
  assert.deepEqual(await request('email/reset', 200, updated), { ok: true });
  assert.deepEqual(await request('email/reset', 400, updated), { error: 'invalidCode' });
  await request('session', 401, undefined, saved.token);
  await request('session', 401, undefined, signedIn.token);
  await request('login', 401, identity);
  const recovered = await request('login', 200, { username: email, password: updated.password });
  assert.equal(recovered.accountId, saved.accountId);
});

test('mail is disabled by default and incomplete open-mode configuration still requires invites', async t => {
  for (const settings of [{}, { ...mail, REGISTRATION_MODE: 'open', EMAIL_CODE_SECRET: '' }]) {
    const first = invite();
    const { request } = await setup(t, { [hash(first)]: Date.now() + 60000 }, settings);
    assert.deepEqual(await request('options', 200), { emailEnabled: false, inviteRequired: true });
    await request('register', 403, { ...identity, invite: '' });
    const proof = { email, code: '123456' };
    for (const [path, body] of [
      ['email/code', { email, purpose: 'register', invite: first }],
      ['email/login', proof],
      ['email/reset', { ...proof, password }],
      ['register', { ...identity, invite: first, ...proof }],
    ]) {
      assert.deepEqual(await request(path, 503, body), { error: 'emailUnavailable' });
    }
    const user = await request('register', 201, { ...identity, invite: first });
    assert.deepEqual(await request('email/bind', 503, { ...proof, password }, user.token),
      { error: 'emailUnavailable' });
    assert.equal((await request('login', 200, identity)).accountId, user.accountId);
  }
});

test('device details and revocation are limited to other sessions of the same account', async t => {
  const first = invite(), second = invite();
  const { request } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
  });
  const saved = await request('register', 201, { ...identity, invite: first }, undefined, 'macos');
  const phone = await request('login', 200, identity, undefined, 'android');
  const other = await request('register', 201, { ...identity, username: 'reader_2', invite: second });
  await request('security', 401);
  const security = await request('security', 200, undefined, saved.token);
  assert.deepEqual(Object.keys(security).sort(), ['devices', 'email']);
  assert.equal(security.email, null);
  assert.equal(security.devices.length, 2);
  const current = security.devices.find(d => d.current);
  const remote = security.devices.find(d => !d.current);
  assert.equal(current.platform, 'macos');
  assert.equal(remote.platform, 'android');
  assert.notEqual(current.id, remote.id);
  for (const device of security.devices) {
    assert.match(device.id, /^[a-f0-9]{32}$/);
    assert.ok(device.createdAt > 0 && device.createdAt < device.expiresAt);
    assert.deepEqual(Object.keys(device).sort(), ['createdAt', 'current', 'expiresAt', 'id', 'platform']);
  }
  const stranger = await request('security', 200, undefined, other.token);
  assert.equal(stranger.devices.length, 1);
  assert.equal(stranger.devices[0].platform, 'unknown');
  await request('devices/revoke', 401, { id: remote.id });
  for (const id of ['invalid', current.id, stranger.devices[0].id]) {
    assert.deepEqual(await request('devices/revoke', 400, { id }, saved.token), { error: 'invalid' });
  }
  await request('session', 200, undefined, phone.token);
  assert.deepEqual(await request('devices/revoke', 200, { id: remote.id }, saved.token), { ok: true });
  await request('session', 401, undefined, phone.token);
  await request('session', 200, undefined, other.token);
  assert.deepEqual((await request('security', 200, undefined, saved.token)).devices, [current]);
});

test('invited users can bind mail only with their password and the session that requested the code', async t => {
  const first = invite();
  const { request, requestCode } = await setup(t, { [hash(first)]: Date.now() + 60000 }, mail);
  assert.deepEqual(await request('options', 200), { emailEnabled: true, inviteRequired: true });
  await request('email/code', 403, { email, purpose: 'register', invite: '' });
  const saved = await request('register', 201, { ...identity, invite: first });
  const second = await request('login', 200, identity);
  await request('email/code', 401, { purpose: 'bind', email, password });
  await request('email/code', 401, { purpose: 'bind', email, password: password + 'x' }, saved.token);
  const proof = await requestCode({ purpose: 'bind', password }, saved.token);
  const body = { ...proof, password };
  await request('email/bind', 401, { ...body, password: password + 'x' }, saved.token);
  assert.deepEqual(await request('email/bind', 400, body, second.token), { error: 'invalidCode' });
  assert.deepEqual(await request('email/bind', 200, body, saved.token), { ok: true });
  await request('session', 401, undefined, second.token);
  assert.equal((await request('security', 200, undefined, saved.token)).email, email);
  assert.equal((await request('login', 200, { username: email, password })).accountId, saved.accountId);
});

test('email registration redeems only the matching, unused invite', async t => {
  const first = invite(), second = invite();
  const { request, requestCode } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
  }, mail);
  const proof = await requestCode({ purpose: 'register', invite: first });
  const body = { ...identity, ...proof };
  assert.deepEqual(await request('register', 400, { ...body, invite: second }), { error: 'invalidCode' });
  const saved = await request('register', 201, { ...body, invite: first });
  assert.equal((await request('security', 200, undefined, saved.token)).email, email);
  const other = { ...identity, username: 'reader_2' };
  await request('register', 403, { ...other, invite: first });
  await request('register', 201, { ...other, invite: second });
});

test('library snapshots isolate users, reject stale writes and cascade on deletion', async t => {
  const a = invite(), b = invite();
  const { request, db } = await setup(t, { [hash(a)]: Date.now()+60000, [hash(b)]: Date.now()+60000 });
  const first = await request('register', 201, { ...identity, invite:a });
  const second = await request('register', 201, { ...identity, username:'other', invite:b });
  const empty = { revision:0, payload:'' };
  await request('library', 401);
  assert.deepEqual(await request('library', 200, undefined, first.token), empty);
  const payload = (await import('node:zlib')).gzipSync('{"version":1}').toString('base64');
  const body = { revision:0, payload };
  await request('library',400,{...body,accountId:second.accountId},first.token);
  await request('library',400,{...body,payload:'invalid'},first.token);
  assert.deepEqual(await request('library',200,body,first.token),{revision:1});
  assert.equal((await request('library',409,body,first.token)).error,'libraryConflict');
  assert.deepEqual(await request('library',200,undefined,second.token),empty);
  assert.deepEqual(await request('library',200,undefined,first.token),{revision:1,payload});
  await request('library',409,{revision:1,payload:'H4sI'+'A'.repeat(4194304)},first.token);
  const full = 'H4sI' + 'A'.repeat(4194300);
  await request('library', 401, body);
  await request('library', 413, { revision: 1, payload: full + 'A'.repeat(200) }, first.token);
  await request('library', 200, { revision: 1, payload: full }, first.token);
  assert.equal((await request('library', 200, undefined, first.token)).payload, full);
  const image = Buffer.from('cover');
  const digest = createHash('sha256').update(image).digest('hex');
  const read = { revision: 2, digest };
  const put = { ...read, image: image.toString('base64') };
  await request('covers', 401, put);
  await request('covers', 400, { ...put, digest: '0'.repeat(64) }, first.token);
  await request('covers', 200, put, first.token);
  await request('covers', 409, { revision: 1, keep: [] }, first.token);
  assert.deepEqual(await request('covers', 200, { revision: 2, keep: [digest] }, first.token), { stored: [digest], used: image.length });
  assert.equal((await request('covers', 200, read, first.token)).image, put.image);
  await request('library', 200, body, second.token);
  assert.equal((await request('covers', 200, { ...read, revision: 1 }, second.token)).image, null);
  await request('covers', 200, { revision: 2, keep: [] }, first.token);
  assert.equal((await request('covers', 200, read, first.token)).image, null);
  // Exercise the account quota with fixture blobs, without uploading files.
  await db.exec(`WITH RECURSIVE idx(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM idx WHERE n<24)
    INSERT INTO library_covers SELECT ?,printf('%064x', n),zeroblob(1048576) FROM idx`, first.accountId);
  assert.deepEqual(await request('covers', 409, put, first.token), { error: 'coverCapacity' });
  assert.deepEqual(await request('library', 200, {revision:2,payload}, first.token), {revision:3});
  assert.equal((await db.exec('SELECT part FROM library_parts')).length, 0);
  await request('delete', 200, { password }, second.token);
  await request('delete', 200, { password }, first.token);
  assert.equal((await db.exec('SELECT digest FROM library_covers')).length, 0);
  assert.equal((await db.exec('SELECT part FROM library_parts')).length, 0);
  assert.equal((await db.exec('SELECT revision FROM library_snapshots')).length, 0);
  await request('library',401,undefined,first.token);
});

test('conditional library reads negotiate splices, old clients read a complete snapshot', async t => {
  const a = invite(), b = invite();
  const { request } = await setup(t, { [hash(a)]: Date.now()+60000, [hash(b)]: Date.now()+60000 });
  const { token } = await request('register', 201, { ...identity, invite: a });
  const other = await request('register', 201, { ...identity, username: 'reader_2', invite: b });
  const read = (version, status = 200, auth = token) =>
    request('library', status, undefined, auth, undefined, version);
  const patch = 'splice-v1';
  await read(patch, 401, null);
  assert.deepEqual(await read(patch), { revision: 0, payload: '', patch });
  const { gzipSync, gunzipSync } = await import('node:zlib');
  const before = gzipSync('{"version":2,"notes":[]}').toString('base64');
  const after = gzipSync('{"version":2,"notes":["hello"]}').toString('base64');
  await request('library', 200, { revision: 0, payload: before }, token);
  assert.deepEqual(await read('splice-v1/1'), { revision: 1, payload: null, patch });
  assert.deepEqual(await read('splice-v1/1', 200, other.token), { revision: 0, payload: '', patch });
  assert.deepEqual(await read('splice-v1/0'), { revision: 1, payload: before, patch });
  const edit = { revision: 1, patch, start: 10, end: before.length,
    replacement: after.slice(10), digest: hash(after) };
  await request('library', 401, edit);
  assert.deepEqual(await request('library', 409, edit, other.token), { error: 'libraryConflict' });
  assert.deepEqual(await request('library', 200, edit, token), { revision: 2 });
  assert.deepEqual(await request('library', 409, edit, token), { error: 'libraryConflict' });
  const legacy = await request('library', 200, undefined, token);
  assert.deepEqual(legacy, { revision: 2, payload: after });
  assert.deepEqual(JSON.parse(gunzipSync(Buffer.from(legacy.payload, 'base64'))), { version: 2, notes: ['hello'] });
  assert.deepEqual(await read('splice-v1/1'), { ...legacy, patch });
  assert.deepEqual(await read('splice-v1/2'), { revision: 2, payload: null, patch });
  await request('library', 200, { revision: 2, payload: before }, token);
  assert.deepEqual(await read('splice-v1/2'), { revision: 3, payload: before, patch });
});

test('a failed part write rolls back both the splice and the revision', async t => {
  const code = invite();
  const { request, db } = await setup(t, { [hash(code)]: Date.now()+60000 });
  const { token } = await request('register', 201, { ...identity, invite: code });
  const payload = 'H4sI' + 'A'.repeat(1048576);
  await request('library', 200, { revision: 0, payload }, token);
  const modified = payload.slice(0, -6) + 'BBBBBB';
  const edit = { revision: 1, patch: 'splice-v1', start: payload.length - 6,
    end: payload.length, replacement: 'BBBBBB', digest: hash(modified) };
  await db.exec(`CREATE TRIGGER reject_part BEFORE UPDATE ON library_parts
    BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END`);
  assert.deepEqual(await request('library', 503, edit, token), { error: 'unavailable' });
  await db.exec('DROP TRIGGER reject_part');
  const legacy = await request('library', 200, undefined, token);
  assert.equal(legacy.revision, 1);
  assert.equal(hash(legacy.payload), hash(payload));
  assert.deepEqual(await request('library', 200, edit, token), { revision: 2 });
  assert.equal(hash((await request('library', 200, undefined, token)).payload), hash(modified));
});

test('devices with the same compressed catalog exchange just the updated tail', async t => {
  const code = invite();
  const { request } = await setup(t, { [hash(code)]: Date.now()+60000 });
  const { token } = await request('register', 201, { ...identity, invite: code });
  const second = await request('login', 200, identity);
  const { gzipSync, gunzipSync } = await import('node:zlib');
  const books = Array.from({ length: 200 }, (_, i) => hash(String(i)));
  const catalog = gzipSync('{"books":' + JSON.stringify(books));
  const encode = note => Buffer.concat([catalog, gzipSync(',"notes":["' + note + '"]}')]).toString('base64');
  const before = encode('first'), after = encode('second');
  const prefixLength = Math.floor(catalog.length / 3) * 4;
  const prefix = before.slice(0, prefixLength);
  const proof = prefixLength + '/' + hash(prefix);
  const read = (revision, claim) => request('library', 200, undefined, second.token,
    undefined, 'splice-v1/' + revision, claim);
  await request('library', 200, { revision: 0, payload: before }, token);
  assert.deepEqual(await read(1, proof), { revision: 1, patch: 'splice-v1', payload: null });
  await request('library', 200, { revision: 1, patch: 'splice-v1', start: prefixLength,
    end: before.length, replacement: after.slice(prefixLength), digest: hash(after) }, token);
  const reply = await read(1, proof);
  assert.deepEqual(reply, { revision: 2, patch: 'splice-v1', prefixLength,
    suffix: after.slice(prefixLength), digest: hash(after) });
  assert.ok(JSON.stringify(reply).length < after.length / 10);
  assert.deepEqual(JSON.parse(gunzipSync(Buffer.from(prefix + reply.suffix, 'base64'))),
    { books, notes: ['second'] });
  const full = { revision: 2, patch: 'splice-v1', payload: after };
  assert.deepEqual(await read(1), full);
  assert.deepEqual(await read(1, prefixLength + '/' + hash('different')), full);
  assert.deepEqual(await read(1, '4/' + hash('H4sI')), full);
  assert.deepEqual(await read(1, '4194304/' + hash(prefix)), full);
  assert.deepEqual(await read(3, proof), full);
  assert.deepEqual(await request('library', 200, undefined, second.token),
    { revision: 2, payload: after });
});

test('web shelf is an empty shell, Atom still requires a session', async t => {
  const { mf } = await setup(t, []);
  const page = await mf.dispatchFetch('https://local.invalid/opds');
  assert.equal(page.status, 200);
  const html = await page.text();
  const nonce = /<script nonce="([^"]+)">/.exec(html)[1];
  assert.ok(!html.includes('__NONCE__'));
  assert.ok(page.headers.get('content-security-policy').includes("script-src 'nonce-" + nonce + "'"));
  assert.doesNotMatch(html, /baidupcs|localStorage|innerHTML|opds\/file/);
  const navigation = await mf.dispatchFetch('https://local.invalid/v1/opds/catalog', {
    headers: { Accept: 'text/html', 'Sec-Fetch-Dest': 'document' }, redirect: 'manual',
  });
  assert.equal(navigation.status, 303);
  assert.equal(navigation.headers.get('location'), '/opds');
  const feed = await mf.dispatchFetch('https://local.invalid/v1/opds/catalog');
  assert.equal(feed.status, 401);
  await feed.body.cancel();
});

test('new local codes and old invites coexist, and each local code is consumed at most once', async t => {
  const old = invite();
  const key = randomBytes(32).toString('hex');
  const first = mintLocalInvite(key);
  const second = mintLocalInvite(key);
  const expired = mintLocalInvite(key, Date.now() - 15 * 86400_000);
  const { request } = await setup(t, { [hash(old)]: Date.now() + 60000 }, { LOCAL_INVITE_KEY: key });
  await request('register', 403, { ...identity, invite: expired });
  await request('register', 403, { ...identity, invite: first.replace(/.$/, c => c === '0' ? '1' : '0') });
  await request('register', 201, { ...identity, invite: old });
  await request('register', 409, { ...identity, invite: first });
  await request('register', 201, { ...identity, username: 'local_one', invite: first });
  await request('register', 403, { ...identity, username: 'local_other', invite: first });
  await request('register', 201, { ...identity, username: 'local_two', invite: second });
});

const sourceTag = '0aBcdEF01234567890abcdef01234567';
const pageQuery = {
  path: '卷 册/1+2&3.CBZ', entry: '0', width: '800',
  size: '1234', crc: '4294967295', length: '5000000',
};
const redirect = 'https://d1.baidupcs.com/example.cbz?sign=private';
const pageBytes = new Uint8Array([255, 216, 255, 217]);

function mockPage(request, headers = {}) {
  return new Response(pageBytes, { headers: {
    'Content-Type': 'image/jpeg',
    'Content-Length': String(pageBytes.length),
    'ETag': request.headers.get('If-Match'),
    'X-Manjian-Page-Cache': 'miss',
    'X-Manjian-Source-Bytes': '1024',
    'Cache-Control': 'public, max-age=600',
    'Set-Cookie': 'private=1',
    'X-Manjian-Scope': 'private',
    'Location': redirect,
    ...headers,
  } });
}

async function pageFixture(t, { enabled = true, syncLimit } = {}) {
  const first = invite(), second = invite();
  const calls = [];
  const mock = { page: mockPage, redirect };
  const { request, mf } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
  }, {
    MANJIAN_OPDS_ORIGIN: 'https://books.invalid/',
    MANJIAN_OPDS_ORIGIN_KEY: 'test-only',
    ...(enabled ? { MANJIAN_OPDS_PAGES: '1' } : {}),
  }, {
    syncLimit,
    origin(request) {
      calls.push(request);
      return new URL(request.url).pathname === '/manjian-opds/page'
        ? mock.page(request)
        : new Response(null, { status: 302, headers: { Location: mock.redirect } });
    },
  });
  const user = await request('register', 201, { ...identity, invite: first });
  function get({ method = 'GET', path = 'page', query = pageQuery, rawQuery, token = user.token,
    tag = sourceTag, extra = {} } = {}) {
    return mf.dispatchFetch('https://local.invalid/v1/opds/' + path + '?' +
      (rawQuery ?? new URLSearchParams(query)), {
      method, redirect: 'manual', headers: {
        ...(token ? { Authorization: 'Bearer ' + token } : {}),
        ...(tag ? { 'If-Match': tag } : {}),
        ...extra,
      },
    });
  }
  return { get, request, user, second, calls, mock };
}

test('OPDS file redirects follow the same trusted CDN policy as page reads', async t => {
  const { get, mock } = await pageFixture(t);
  const query = { path: pageQuery.path };
  for (const path of ['catalog', 'browse']) {
    const response = await get({ path, query });
    assert.equal(response.status, 502);
    assert.equal(response.headers.has('Location'), false);
  }
  for (const location of [
    'https://user@d1.baidupcs.com/book', 'https://d1.baidupcs.com:444/book',
    'https://d1.baidupcs.com/book#fragment', 'https://d1.baidupcs.com/book?secret=example',
    'https://d1.baidupcs.com/book?sign=x&Access%5FToken=example', 'https://d1.baidupcs.com/book?Cookie',
    'https://d1.baidupcs.com/book?sign=' + 'a'.repeat(8192),
  ]) {
    mock.redirect = location;
    const response = await get({ path: 'file', query });
    assert.equal(response.status, 502);
    assert.equal(response.headers.has('Location'), false);
    assert.equal(response.headers.has('X-Manjian-Page-Widths'), false);
  }
  mock.redirect = 'https://d1.baidupcs.com:443/book?sign=preserve%2Bencoding&x=secret';
  const accepted = await get({ path: 'file', query });
  assert.equal(accepted.status, 302);
  assert.equal(accepted.headers.get('Location'), mock.redirect);
});

for (const enabled of [false, true]) {
  test('OPDS page widths only on opted-in CBZ redirects (enabled=' + enabled + ')', async t => {
    const { get, calls } = await pageFixture(t, { enabled });
    for (const path of ['卷/书.CBZ', 'book.epub', 'book.pdf', '../book.cbz']) {
      const file = await get({ path: 'file', query: { path, refresh: '1' } });
      assert.equal(file.status, 302);
      assert.equal(file.headers.get('Location'), redirect);
      assert.equal(file.headers.get('X-Manjian-Page-Widths'),
        enabled && path === '卷/书.CBZ' ? '800,1024' : null);
    }
    if (!enabled) assert.equal((await get()).status, 404);
    for (const method of ['HEAD', 'POST']) assert.equal((await get({ method })).status, 404);
    assert.equal(calls.length, 4);
  });
}

test('OPDS page checks the session on hits, scopes by account and filters headers both ways', async t => {
  const { get, request, user, second, calls, mock } = await pageFixture(t);
  for (const token of [null, 'fake']) assert.equal((await get({ token })).status, 401);
  assert.equal(calls.length, 0);
  const first = await get({ extra: {
    'X-Manjian-Opds-Origin': 'forged', 'X-Manjian-Scope': 'forged',
    'X-Debug': 'private', Range: 'bytes=0-1', Cookie: 'private=1',
  } });
  assert.equal(first.status, 200);
  assert.deepEqual(new Uint8Array(await first.arrayBuffer()), pageBytes);
  const origin = calls[0];
  assert.equal(origin.method, 'GET');
  assert.equal(origin.url, 'https://books.invalid/manjian-opds/page?' + new URLSearchParams(pageQuery));
  assert.equal(origin.headers.get('X-Manjian-Opds-Origin'), 'test-only');
  const scope = hash('opds-page/v1:' + user.accountId);
  assert.equal(origin.headers.get('X-Manjian-Scope'), scope);
  assert.equal(origin.headers.get('If-Match'), sourceTag);
  for (const key of ['Cookie', 'Authorization', 'Range', 'X-Debug']) assert.ok(!origin.headers.has(key));
  for (const key of ['Set-Cookie', 'Location', 'X-Manjian-Scope']) assert.ok(!first.headers.has(key));
  assert.equal(first.headers.get('Cache-Control'), 'private, no-store');
  assert.equal(first.headers.get('Content-Type'), 'image/jpeg');
  assert.equal(first.headers.get('Content-Length'), String(pageBytes.length));
  assert.equal(first.headers.get('ETag'), sourceTag);
  assert.equal(first.headers.get('X-Manjian-Page-Cache'), 'miss');
  assert.equal(first.headers.get('X-Manjian-Source-Bytes'), '1024');

  mock.page = request => mockPage(request, {
    'X-Manjian-Page-Cache': 'hit', 'Content-Type': 'image/png', 'X-Manjian-Source-Bytes': '0',
  });
  const login = await request('login', 200, identity);
  const hit = await get({ token: login.token, tag: '"strong"', query: { ...pageQuery, width: '1024' } });
  assert.equal(hit.status, 200);
  assert.equal(hit.headers.get('ETag'), '"strong"');
  assert.equal(hit.headers.get('Content-Type'), 'image/png');
  assert.equal(hit.headers.get('X-Manjian-Page-Cache'), 'hit');
  assert.equal(hit.headers.get('X-Manjian-Source-Bytes'), '0');
  assert.equal(calls[1].headers.get('X-Manjian-Scope'), scope);
  await hit.body.cancel();
  const other = await request('register', 201, { ...identity, username: 'reader_2', invite: second });
  const distinct = await get({ token: other.token });
  assert.equal(distinct.status, 200);
  assert.notEqual(calls[2].headers.get('X-Manjian-Scope'), scope);
  await distinct.body.cancel();
  await request('logout', 200, {}, user.token);
  assert.equal((await get()).status, 401);
  assert.equal(calls.length, 3);
});

test('OPDS page rejects malformed entry identities and unpinned reads before contacting origin', async t => {
  const { get, calls } = await pageFixture(t);
  for (const tag of [null, '*', 'bad', 'W/"weak"', '"a","b"', '"a b"', '"' + 'a'.repeat(1023) + '"']) {
    assert.equal((await get({ tag })).status, 400);
  }
  for (const override of [
    { path: 'file.epub' }, { path: '/1.cbz' }, { path: 'a/../x.cbz' }, { path: 'a//x.cbz' },
    { path: 'a\\book.cbz' }, { path: 'a\0x.cbz' }, { path: 'a'.repeat(2048) + '.cbz' },
    { entry: '-1' }, { entry: '65535' }, { width: '799' }, { width: '0800' },
    { size: '33554433' }, { size: '0' }, { crc: '4294967296' }, { crc: '0xff' },
    { length: '1e9' }, { length: '4294967297' }, { length: '0' }, { token: 'private' },
  ]) {
    assert.equal((await get({ query: { ...pageQuery, ...override } })).status, 400);
  }
  const valid = new URLSearchParams(pageQuery).toString();
  for (const rawQuery of [valid + '&entry=0', valid.replace('&entry=0', ''), 'path=bad%X.cbz&' + valid.slice(valid.indexOf('entry='))]) {
    assert.equal((await get({ rawQuery })).status, 400);
  }
  assert.equal(calls.length, 0);
});

test('OPDS page passes a single bounded neighbor under the current page scope and revision', async t => {
  const { get, calls, user } = await pageFixture(t);
  const hint = 'X-Manjian-Next-Entry';
  for (const [entry, next, width] of [
    ['0', '65534,2097152,4294967295', '800'],
    ['7', '0,1,0', '1024'],
  ]) {
    const query = { ...pageQuery, entry, width };
    const result = await get({ query, extra: {
      [hint]: next, 'X-Manjian-Scope': 'forged', 'X-Manjian-Page-Ahead': 'queued',
      'X-Manjian-Source-Reused': '1', 'X-Manjian-Page-Cache': 'ahead',
    } });
    assert.equal(result.status, 200);
    assert.deepEqual(new Uint8Array(await result.arrayBuffer()), pageBytes);
    const origin = calls.at(-1);
    assert.equal(origin.url, 'https://books.invalid/manjian-opds/page?' + new URLSearchParams(query));
    assert.equal(origin.headers.get(hint), next);
    assert.equal(origin.headers.get('If-Match'), sourceTag);
    assert.equal(origin.headers.get('X-Manjian-Scope'), hash('opds-page/v1:' + user.accountId));
    for (const key of ['X-Manjian-Page-Ahead', 'X-Manjian-Source-Reused', 'X-Manjian-Page-Cache']) {
      assert.equal(origin.headers.has(key), false);
    }
    assert.equal(result.headers.has(hint), false);
    assert.equal(result.headers.has('X-Manjian-Page-Ahead'), false);
    assert.equal(result.headers.has('X-Manjian-Source-Reused'), false);
  }
  assert.equal(calls.length, 2);
  const file = await get({ path: 'file', query: { path: pageQuery.path }, extra: { [hint]: '1,2,3' } });
  assert.equal(file.status, 302);
  assert.equal(calls[2].headers.has(hint), false);
});

test('OPDS page rejects self, repeated and malformed next entries without hitting the origin', async t => {
  const { get, calls } = await pageFixture(t);
  const hint = 'X-Manjian-Next-Entry';
  for (const next of [
    '0,1,1', '1,2', '1,2,3,4', '1,2,3,4,5,6', '1,,3', '1, 2,3', '1,2,\t3',
    '-1,1,1', '01,1,1', '65535,1,1', '1,0,1', '1,2097153,1', '1,001,1',
    '1,1,-1', '1,1,4294967296', '1,1,00', '1,1,0xff', '1,1e4,2', '1,2,3&width=800',
  ]) {
    assert.equal((await get({ extra: { [hint]: next } })).status, 400, JSON.stringify(next));
  }
  for (const [first, second] of [['1,2,3', '1,2,3'], ['1,2', '3']]) {
    const duplicate = { [hint]: first, [hint.toLowerCase()]: second };
    assert.equal((await get({ extra: duplicate })).status, 400);
  }
  assert.equal(calls.length, 0);
});

// Miniflare dispatchFetch can omit empty header fields on the loopback hop.
// Also exercise the exact input seen by the handler when a field is present.
test('OPDS page rejects an explicitly empty or combined next-entry header', async t => {
  const url = new URL('https://local.invalid/v1/opds/page?' + new URLSearchParams(pageQuery));
  t.mock.method(globalThis, 'fetch', () => assert.fail('unexpected origin request'));
  for (const values of [[''], ['1,2', '3'], ['1,2,3', '4,5,6']]) {
    const headers = new Headers({ 'If-Match': sourceTag });
    for (const value of values) headers.append('X-Manjian-Next-Entry', value);
    const request = new Request(url, { headers });
    assert.equal((await servePage(request, url, 'reader', 'https://books.invalid', 'test-only')).status, 400);
  }
});

test('OPDS page passes only recognized pre-generation and source diagnostics', async t => {
  const { get, mock, calls } = await pageFixture(t);
  for (const [cache, ahead, reused, valid] of [
    ['ahead', 'queued', '1', true], ['joined', 'skipped', '0', true], ['hit', 'none', '1', true],
    ['miss', 'queued, skipped', '2', false], ['miss', 'private', '0, 1', false],
  ]) {
    mock.page = request => mockPage(request, {
      'X-Manjian-Page-Cache': cache, 'X-Manjian-Page-Ahead': ahead,
      'X-Manjian-Source-Reused': reused, 'X-Manjian-Next-Entry': 'private',
    });
    const result = await get();
    assert.equal(result.status, 200);
    assert.equal(calls.at(-1).headers.has('X-Manjian-Next-Entry'), false);
    assert.equal(result.headers.has('X-Manjian-Next-Entry'), false);
    assert.equal(result.headers.get('X-Manjian-Page-Cache'), cache);
    assert.equal(result.headers.get('X-Manjian-Page-Ahead'), valid ? ahead : null);
    assert.equal(result.headers.get('X-Manjian-Source-Reused'), valid ? reused : null);
    assert.equal(result.headers.get('X-Manjian-Source-Bytes'), '1024');
    assert.equal(result.headers.get('Cache-Control'), 'private, no-store');
    await result.body.cancel();
  }
});

test('OPDS volume byte accounting is optional, origin-only and bounded to safe integers', async t => {
  const { get, mock, calls } = await pageFixture(t);
  const field = 'X-Manjian-Volume-Bytes';
  for (const value of [null, '0', '9007199254740991', '9007199254740992', '-1', '01', '1e5', '1, 2']) {
    mock.page = request => mockPage(request, value === null ? {} : { [field]: value });
    const result = await get({ extra: { [field]: '999' } });
    assert.equal(result.status, 200);
    assert.equal(calls.at(-1).headers.has(field), false);
    assert.equal(result.headers.get(field), ['0', '9007199254740991'].includes(value) ? value : null);
    assert.equal(result.headers.get('X-Manjian-Source-Bytes'), '1024');
    await result.body.cancel();
  }
  const file = await get({ path: 'file', query: { path: pageQuery.path }, extra: { [field]: '999' } });
  assert.equal(file.headers.has(field), false);
  assert.equal(calls.at(-1).headers.has(field), false);
});

test('OPDS page rejects redirects, partial images, mislabeled responses and revision changes', async t => {
  const { get, calls, mock } = await pageFixture(t);
  for (const code of [302, 307, 400, 401, 403, 404, 412, 413, 415, 416, 422, 429, 500, 503, 504]) {
    mock.page = () => new Response('private details', { status: code, headers: { Location: redirect } });
    const response = await get();
    assert.equal(response.status, [302, 307, 500].includes(code) ? 502 : code);
    assert.equal(await response.text(), '');
    assert.equal(response.headers.get('Location'), null);
    assert.equal(response.headers.get('Cache-Control'), 'private, no-store');
  }
  assert.equal(calls.length, 15);
  for (const headers of [
    { 'Content-Type': 'image/svg+xml' }, { 'Content-Range': 'bytes 0-3/20' },
    { 'X-Manjian-Page-Cache': 'secret' }, { ETag: 'W/"weak"' },
  ]) {
    mock.page = request => mockPage(request, headers);
    assert.equal((await get()).status, 502);
  }
  mock.page = request => mockPage(request, { ETag: '"another-file"' });
  assert.equal((await get()).status, 412);
  mock.page = request => mockPage(request, { 'X-Manjian-Source-Bytes': 'not-a-count' });
  const response = await get();
  assert.equal(response.headers.get('X-Manjian-Source-Bytes'), null);
  await response.body.cancel();
});

test('OPDS page rate limits do not exhaust file requests', async t => {
  const { get, calls } = await pageFixture(t, { syncLimit: 1 });
  const first = await get();
  assert.equal(first.status, 200);
  await first.body.cancel();
  assert.equal((await get()).status, 429);
  assert.equal((await get({ path: 'file', query: { path: 'book.cbz' } })).status, 302);
  assert.equal(calls.length, 2);
});

// workerd computes Content-Length for fixed bodies. Use a stream to exercise
// invalid origin declarations, and prove we cancel without buffering the image.
test('OPDS page cancels unbounded, encoded and oversized streams and bypasses shared caching', async t => {
  const url = new URL('https://local.invalid/v1/opds/page?' + new URLSearchParams(pageQuery));
  const request = new Request(url, { headers: { 'If-Match': sourceTag } });
  let headers, cancelled = 0;
  t.mock.method(globalThis, 'fetch', async (target, init) => {
    assert.equal(init.cache, 'no-store');
    assert.equal(init.redirect, 'manual');
    assert.equal(init.signal, request.signal);
    return new Response(new ReadableStream({ cancel() { cancelled++; } }), {
      headers: { ...headers, 'Content-Type': 'image/jpeg', ETag: sourceTag, 'X-Manjian-Page-Cache': 'miss' },
    });
  });
  const invalid = [{}, { 'Content-Length': '0' }, { 'Content-Length': '16777217' },
    { 'Content-Length': '1e4' }, { 'Content-Length': '10', 'Content-Encoding': 'gzip' }];
  for (headers of invalid) {
    const response = await servePage(request, url, 'reader', 'https://books.invalid', 'test-only');
    assert.equal(response.status, 502);
  }
  assert.equal(cancelled, invalid.length);
});
