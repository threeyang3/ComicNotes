import { catalogFetch, mirrorName } from '../src/opds_cache.mjs';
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

async function setup(t, codes, bindings = {}, { origin, syncLimit = 180, kv = false } = {}) {
  const outbox = [];
  const config = {
    name: 'account-test',
    unsafeInspectDurableObjects: true,
    cf: false,
    compatibilityFlags: ['nodejs_compat'],
    compatibilityDate: '2026-12-01',
    modules: ['worker.mjs', 'accounts.mjs', 'progress.mjs', 'brevo.mjs', 'email_codes.mjs',
      'local_invites.mjs', 'opds_pages.mjs', 'opds_cache.mjs', 'opds_mirror.mjs', 'accounts.sql', 'progress.sql', 'catalog.html']
      .map(name => ({ path: 'src/' + name, type: name.endsWith('.mjs') ? 'ESModule' : 'Text' })),
    durableObjects: {
      ACCOUNTS: { className: 'AccountDirectory', useSQLite: true },
      MANJIAN_OPDS_MIRROR_DB: { className: 'OpdsMirror', useSQLite: true },
    },
    ...(kv ? { kvNamespaces: ['MANJIAN_OPDS_CACHE_KV'] } : {}),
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
  const reconfigure = async vars => {
    const next = { ...config, bindings: { ...config.bindings, ...vars } };
    await mf.setOptions(convertV4MiniflareOptions ? convertV4MiniflareOptions(next) : next);
  };
  return { request, requestCode, expireCooldown, db, mf, reconfigure };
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

async function pageFixture(t, { enabled = true, syncLimit, cache = false } = {}) {
  const first = invite(), second = invite();
  const calls = [];
  const mock = { page: mockPage, redirect };
  const { request, mf } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
  }, {
    MANJIAN_OPDS_ORIGIN: 'https://books.invalid/',
    MANJIAN_OPDS_ORIGIN_KEY: 'test-only',
    ...(cache ? { MANJIAN_OPDS_CACHE: '1' } : {}),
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
  test('OPDS page widths only on opted-in CBZ and EPUB redirects (enabled=' + enabled + ')', async t => {
    const { get, calls } = await pageFixture(t, { enabled });
    for (const path of ['卷/书.CBZ', 'book.epub', 'book.pdf', '../book.cbz']) {
      const file = await get({ path: 'file', query: { path, refresh: '1' } });
      assert.equal(file.status, 302);
      assert.equal(file.headers.get('Location'), redirect);
      assert.equal(file.headers.get('X-Manjian-Page-Widths'),
        enabled && ['卷/书.CBZ', 'book.epub'].includes(path) ? '800,1024' : null);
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
    { path: 'file.pdf' }, { path: '/1.cbz' }, { path: 'a/../x.cbz' }, { path: 'a//x.cbz' },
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

test('OPDS serves versioned EPUB pages through the same scoped reader endpoint', async t => {
  const { get, calls } = await pageFixture(t);
  const query = { ...pageQuery, path: '系列/第 1 卷.EPUB' };
  assert.equal((await get({ query, token: null })).status, 401);
  const response = await get({ query });
  assert.equal(response.status, 200);
  assert.deepEqual(new Uint8Array(await response.arrayBuffer()), pageBytes);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'https://books.invalid/manjian-opds/page?' + new URLSearchParams(query));
  assert.equal(calls[0].headers.get('If-Match'), sourceTag);
});

// A 1x1 blue baseline JPEG made for these tests.
const coverBytes = Buffer.from('/9j/2wBDAAYEBQYFBAYGBQYHBwYIChAKCgkJChQODwwQFxQYGBcUFhYaHSUfGhsjHBYWICwgIyYnKSopGR8tMC0oMCUoKSj/2wBDAQcHBwoIChMKChMoGhYaKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCj/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAABQj/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCewFIh3//Z', 'base64');

const cacheHeader = 'X-Manjian-OPDS-Cache';
const cacheBackend = 'X-Manjian-OPDS-Cache-Backend';
const refresh = { 'Cache-Control': 'no-cache' };
function feed(title) {
  return '<feed xmlns="http://www.w3.org/2005/Atom"><title>' + title + '</title><id>urn:books:root</id>' +
    '<link rel="self" href="/v1/opds/catalog" /><entry><title>系列</title><id>urn:series:1</id>' +
    '<author><name>测试</name></author><summary type="text">一 &amp; 二</summary>' +
    '<link rel="subsection" type="application/atom+xml" href="/v1/opds/browse?path=A+B"/>' +
    '<link rel="http://opds-spec.org/image/thumbnail" type="image/jpeg" href="/v1/opds/cover?series=A+B"/>' +
    '</entry><entry><title>第 1 卷</title><id>urn:volume:1</id>' +
    '<link rel="http://opds-spec.org/acquisition" type="application/epub+zip" href="/v1/opds/file?path=A+B%2F1.epub"/>' +
    '</entry></feed>';
}
function bookResponse(body, headers = {}, status = 200) {
  return new Response(body, { status, headers: {
    'Content-Type': typeof body === 'string' ? 'application/atom+xml; charset=utf-8' : 'image/jpeg',
    'Content-Length': String(Buffer.byteLength(body)),
    'Cache-Control': 'private, no-store',
    ...headers,
  } });
}
async function cacheFixture(t, kv = false, showcase = true, mirror = false, enabled = true) {
  const first = invite(), second = invite();
  const calls = [];
  const mock = { load: request => bookResponse(request.url.includes('/cover?') ? coverBytes : feed(calls.length)) };
  const { request, mf, reconfigure } = await setup(t, {
    [hash(first)]: Date.now() + 60000, [hash(second)]: Date.now() + 60000,
  }, {
    MANJIAN_OPDS_ORIGIN: 'https://books.invalid',
    MANJIAN_OPDS_ORIGIN_KEY: 'test-only',
    ...(enabled ? { MANJIAN_OPDS_CACHE: '1' } : {}),
    ...(mirror ? { MANJIAN_OPDS_MIRROR: '1', MANJIAN_OPDS_PUBLIC_ORIGIN: 'https://local.invalid' } : {}),
    ...(showcase ? { MANJIAN_OPDS_SHOWCASE: '1' } : {}),
  }, {
    kv, origin(request) {
      calls.push(request);
      return mock.load(request);
    },
  });
  const user = await request('register', 201, { ...identity, invite: first });
  const other = await request('register', 201, { ...identity, username: 'reader_2', invite: second });
  async function fetchBook(path, token = user.token, headers = {}, method = 'GET') {
    const response = await mf.dispatchFetch('https://local.invalid/v1/opds/' + path, {
      method, redirect: 'manual', headers: {
        ...(token ? { Authorization: 'Bearer ' + token } : {}),
        Cookie: 'private', 'X-Manjian-Opds-Origin': 'fake', 'X-Manjian-Scope': 'fake', ...headers,
      },
    });
    const bytes = Buffer.from(await response.arrayBuffer());
    for (const name of ['Set-Cookie', 'X-Manjian-Opds-Origin', 'X-Manjian-Scope', 'Authorization', 'X-Expires']) {
      assert.equal(response.headers.has(name), false);
    }
    if (response.status === 200) assert.equal(response.headers.get('Cache-Control'), 'private, no-store');
    if (response.headers.has(cacheHeader)) {
      assert.equal(response.headers.get(cacheBackend), mirror ? 'DurableObject' : kv ? 'KV' : 'CacheAPI');
    }
    return { status: response.status, bytes, headers: response.headers, state: response.headers.get(cacheHeader) };
  }
  return { mf, calls, mock, user, other, request, fetchBook, reconfigure };
}

const folderPath = 'browse?path=A+B';
const jacketPath = 'cover?series=A+B';
const volumePath = 'cover?path=A+B%2F1.pdf';
function directoryXML(book, { rootVersion = 1, updated = 1, version = 1, removed = false, missing = false,
  dc = 'dc', summary = '测试书目' } = {}) {
  const entry = book
    ? '<entry><id>urn:uuid:3b1821de-7f74-4aef-a0b4-894393120a0c</id><title>测试 第001-050话</title>' +
      '<updated>2026-12-01T00:00:0' + version + 'Z</updated><author><name>作者</name></author>' +
      '<' + dc + ':language>zh-Hans</' + dc + ':language><' + dc + ':publisher>测试社</' + dc + ':publisher>' +
      '<summary type="text">' + summary + '</summary>' +
      '<link rel="http://opds-spec.org/acquisition" href="/v1/opds/file?path=A%20B%2F1.pdf" type="application/pdf" length="37128"/>' +
      '<link rel="http://opds-spec.org/image/thumbnail" href="/v1/opds/cover?path=A+B%2F1.pdf" type="image/jpeg" /></entry>'
    : '<entry><id>urn:manjian:opds:dir:888888</id><title>测试系列</title>' +
      '<updated>2026-12-01T00:00:0' + rootVersion + 'Z</updated>' +
      '<link rel="subsection" href="/v1/opds/browse?path=A%20B" type="application/atom+xml;profile=opds-catalog;kind=navigation"/>' +
      '<link rel="http://opds-spec.org/image/thumbnail" href="/v1/opds/cover?series=A+B" type="image/jpeg" /></entry>';
  return '<?xml version="1.0" encoding="UTF-8"?>\n<feed xmlns="http://www.w3.org/2005/Atom" xmlns:' + dc +
    '="http://purl.org/dc/terms/" xmlns:opds="http://opds-spec.org/2010/catalog">' +
    '<id>urn:manjian:opds:feed:000000</id><title>目录</title><updated>2026-12-01T00:00:0' + updated + 'Z</updated>' +
    '<link rel="start" href="/v1/opds/catalog" type="application/atom+xml;profile=opds-catalog;kind=navigation"/>' +
    ((book ? missing : removed) ? '' : entry) + '</feed>';
}
async function mirrorFixture(t) {
  const fixture = await cacheFixture(t, false, true, true);
  const state = {};
  const show = request => {
    const path = new URL(request.url).pathname;
    if (path.endsWith('/cover')) return bookResponse(coverBytes);
    return bookResponse(directoryXML(path.endsWith('/browse'), state));
  };
  fixture.mock.load = show;
  const sync = async () => {
    const worker = await fixture.mf.getWorker('account-test');
    const result = await worker.scheduled({ scheduledTime: Date.now(), cron: '*/15 * * * *' });
    assert.equal(result.outcome, 'ok');
  };
  const storage = () => fixture.mf.unsafeGetDurableObjectStorage('account-test', 'OpdsMirror', {
    name: mirrorName({
      MANJIAN_OPDS_ORIGIN: 'https://books.invalid', MANJIAN_OPDS_ORIGIN_KEY: 'test-only',
      MANJIAN_OPDS_SHOWCASE: '1', MANJIAN_OPDS_CACHE: '1', MANJIAN_OPDS_MIRROR: '1',
      MANJIAN_OPDS_PUBLIC_ORIGIN: 'https://local.invalid', MANJIAN_OPDS_MIRROR_DB: true,
    }),
  });
  return { ...fixture, state, sync, storage, show };
}

test('OPDS mirror schedules metadata and artwork, checks sessions and reuses the published snapshot', async t => {
  const { sync, calls, state, fetchBook, other, request, storage } = await mirrorFixture(t);
  await sync();
  assert.deepEqual(calls.map(call => call.url.split('/showcase/')[1]), ['catalog', folderPath, jacketPath, volumePath]);
  for (const req of calls) {
    assert.equal(req.headers.get('X-Manjian-Opds-Origin'), 'test-only');
    assert.equal(req.headers.get('X-Manjian-Scope'), hash('opds-showcase/shared-v1'));
    assert.equal(req.headers.has('Authorization'), false);
    assert.equal(req.headers.has('Cookie'), false);
  }
  const db = await storage();
  const first = await db.exec('SELECT route,generation FROM items ORDER BY route');
  for (const path of ['catalog', folderPath, jacketPath, volumePath]) {
    assert.equal((await fetchBook(path, null)).status, 401);
    assert.equal((await fetchBook(path)).state, 'HIT');
    assert.equal((await fetchBook(path, other.token)).state, 'HIT');
  }
  assert.equal(calls.length, 4);
  state.updated = 2;
  await sync();
  assert.equal(calls.length, 5);
  assert.deepEqual(await db.exec('SELECT route,generation FROM items ORDER BY route'), first);
  assert.equal((await fetchBook(folderPath)).bytes.toString(), directoryXML(true));
  await request('logout', 200, {}, other.token);
  assert.equal((await fetchBook(volumePath, other.token)).status, 401);
  assert.equal(calls.length, 5);
});

test('OPDS mirror handles changed metadata, malformed origins, version switches and removal', async t => {
  const { calls, state, sync, mock, show, fetchBook, storage, user, reconfigure } = await mirrorFixture(t);
  for (const route of ['catalog', folderPath, jacketPath, volumePath]) {
    assert.equal((await fetchBook(route)).state, 'MISS');
    assert.equal((await fetchBook(route)).state, 'HIT');
  }
  const db = await storage();
  const before = await db.exec('SELECT route, generation FROM items ORDER BY route');
  for (const fail of [() => new Response('temporarily unavailable', { status: 503 }),
    () => bookResponse('<error>bad reply</error>'),
    () => bookResponse(directoryXML(false).replace('catalog"', 'catalog?token=abc"'))]) {
    mock.load = fail;
    await sync();
    assert.equal((await fetchBook(folderPath)).state, 'HIT');
    assert.deepEqual(await db.exec('SELECT route, generation FROM items ORDER BY route'), before);
  }
  mock.load = show;
  Object.assign(state, { rootVersion: 2, version: 2, dc: 'ns1', summary: '补充的元数据' });
  const start = calls.length;
  await sync();
  assert.equal(calls.length, start + 4);
  assert.equal((await fetchBook(folderPath)).bytes.toString(), directoryXML(true, state));
  state.missing = true;
  assert.equal((await fetchBook(folderPath, user.token, refresh)).state, 'REFRESH');
  assert.equal((await fetchBook(volumePath)).status, 404);
  state.removed = true;
  await sync();
  const end = calls.length;
  for (const path of [folderPath, jacketPath, volumePath]) assert.equal((await fetchBook(path)).status, 404);
  assert.equal(calls.length, end);
  assert.equal((await db.exec('SELECT route FROM items')).length, 1);
  assert.equal((await db.exec('SELECT route FROM parts')).length, 1);
  await reconfigure({ MANJIAN_OPDS_CACHE_VERSION: '2' });
  assert.equal((await fetchBook('catalog')).state, 'MISS');
  assert.equal((await fetchBook('catalog')).state, 'HIT');
  await reconfigure({ MANJIAN_OPDS_MIRROR: '0', MANJIAN_OPDS_CACHE: '0' });
  const disabled = calls.length;
  await sync();
  assert.equal(calls.length, disabled);
  assert.equal((await fetchBook('catalog')).state, null);
});

test('OPDS mirror keeps nested mixed directories and unchanged artwork when only one entry changes', async t => {
  const { fetchBook, mock, show, sync, calls, state, storage, user } = await mirrorFixture(t);
  const subdir = 'browse?path=A+B%2FExtras';
  const extra = 'cover?path=A+B%2FExtras%2F1.pdf';
  mock.load = request => {
    if (request.url.endsWith(folderPath)) return bookResponse(directoryXML(true, state)
      .replace('</feed>', '<entry><title>Extra</title><link rel="subsection" href="/v1/opds/' + subdir + '"/></entry></feed>'));
    if (request.url.endsWith(subdir)) return bookResponse(directoryXML(true).replaceAll('A+B%2F1.pdf', 'A+B%2FExtras%2F1.pdf'));
    return show(request);
  };
  await sync();
  assert.deepEqual(calls.map(c => c.url.split('/showcase/')[1]), ['catalog', folderPath, subdir, jacketPath, volumePath, extra]);
  assert.equal((await fetchBook(extra)).state, 'HIT');
  const db = await storage();
  const snapshot = await db.exec('SELECT generation FROM items WHERE route=?', '/v1/opds/' + extra);
  state.version = 3;
  assert.equal((await fetchBook(folderPath, user.token, refresh)).state, 'REFRESH');
  assert.equal((await fetchBook(extra)).state, 'HIT');
  assert.deepEqual(await db.exec('SELECT generation FROM items WHERE route=?', '/v1/opds/' + extra), snapshot);
  assert.equal((await fetchBook(volumePath)).state, 'MISS');
  state.removed = true;
  await fetchBook('catalog', user.token, refresh);
  assert.equal((await fetchBook(extra)).status, 404);
  assert.equal((await db.exec('SELECT route FROM items')).length, 1);
});

test('OPDS mirror bounds batches, prioritizes all folders and allows on-demand reading during prefill', async t => {
  const { sync, mock, calls, fetchBook, storage } = await mirrorFixture(t);
  const root = directoryXML(false);
  const entry = root.slice(root.indexOf('<entry>'), root.indexOf('</feed>'));
  mock.load = req => {
    if (req.url.endsWith('catalog')) return bookResponse(root.replace(entry,
      Array.from({ length: 12 }, (_, n) => entry.replaceAll(/A(%20|\+)B/g, 'series' + n)).join('')));
    if (req.url.includes('/cover?')) return bookResponse(coverBytes);
    return bookResponse(directoryXML(true, { missing: true }));
  };
  await sync();
  assert.equal(calls.length, 8);
  assert.ok(calls.slice(1).every(c => c.url.includes('/browse?')));
  const path = 'cover?series=series11';
  assert.equal((await fetchBook(path)).state, 'MISS');
  assert.equal((await fetchBook(path)).state, 'HIT');
  const db = await storage();
  assert.equal((await db.exec('SELECT route FROM items WHERE kind=1 AND signature IS NULL')).length, 5);
  assert.ok(calls.every(c => !c.url.includes('/file')));
});

test('OPDS showcase preserves session isolation, limits thumbnail requests and strips origin headers', async t => {
  const { user, other, calls, mock, fetchBook, request } = await cacheFixture(t, false, true, false, false);
  mock.load = req => bookResponse(req.url.includes('/cover?') ? pageBytes : '<feed/>',
    { 'Set-Cookie': 'secret', Location: redirect, 'X-Manjian-Scope': 'private' });
  const series = '私有 目录/1 + 2&3';
  const volume = 'cover?' + new URLSearchParams({ path: series + '/001.epub' });
  const folder = 'cover?' + new URLSearchParams({ series });
  const paths = ['catalog', 'browse?' + new URLSearchParams({ path: series }), volume, folder, 'cover?path=a.pdf'];
  for (const path of paths) {
    assert.equal((await fetchBook(path, null)).status, 401);
    assert.equal((await fetchBook(path, 'invalid')).status, 401);
  }
  for (const query of ['path=/a.cbz', 'series=a%2F..', 'series=a%5cb', 'series=a%FF', 'path=a.png',
    'path=a.cbz&path=b.cbz', 'series=a&path=a.cbz', 'series=', 'path=a%GG.epub', 'url=abc.jpg']) {
    assert.equal((await fetchBook('cover?' + query)).status, 400);
  }
  assert.equal(calls.length, 0);
  for (const path of paths) {
    const result = await fetchBook(path, user.token, { 'If-Match': sourceTag });
    assert.equal(result.status, 200);
    const origin = calls.at(-1);
    assert.equal(origin.url, 'https://books.invalid/manjian-opds/showcase/' + path);
    assert.equal(origin.headers.get('X-Manjian-Scope'), hash('opds-showcase/v1:' + user.accountId));
    assert.equal(origin.headers.get('X-Manjian-Opds-Origin'), 'test-only');
    for (const name of ['Authorization', 'If-Match', 'Cookie']) assert.equal(origin.headers.has(name), false);
    assert.equal(result.headers.has('Location'), false);
    if (path.startsWith('cover')) assert.deepEqual(new Uint8Array(result.bytes), pageBytes);
    else assert.equal(result.bytes.toString(), '<feed/>');
  }
  await fetchBook(volume, other.token);
  assert.equal(calls.at(-1).headers.get('X-Manjian-Scope'), hash('opds-showcase/v1:' + other.accountId));
  for (const response of [
    new Response('private', { status: 302, headers: { Location: redirect } }),
    new Response('private', { status: 403 }),
    new Response('private', { headers: { 'Content-Type': 'image/svg+xml' } }),
    new Response(pageBytes, { headers: { 'Content-Type': 'image/jpeg', 'Content-Range': 'bytes 0-3/50' } }),
  ]) {
    mock.load = () => response;
    const result = await fetchBook(volume);
    assert.equal(result.status, response.status === 403 ? 403 : 502);
    assert.equal(result.headers.has('Location'), false);
    assert.equal(result.bytes.length, 0);
  }
  await request('logout', 200, {}, user.token);
  const before = calls.length;
  assert.equal((await fetchBook(volume)).status, 401);
  assert.equal(calls.length, before);
});

test('OPDS thumbnails are opt-in independently of reading pages', async t => {
  const { get, calls } = await pageFixture(t);
  assert.equal((await get({ path: 'cover', query: { path: 'a.cbz' } })).status, 404);
  assert.equal(calls.length, 0);
});

for (const kv of [false, true]) {
  const backend = kv ? 'KV' : 'Cache API';
  test('OPDS ' + backend + ' checks every session, shares safe feeds and covers, refreshes and invalidates', async t => {
    const { mf, calls, mock, user, other, request, fetchBook, reconfigure } = await cacheFixture(t, kv);
    for (const path of ['catalog', folderPath, jacketPath, 'cover?path=A+B%2F1.epub']) {
      const before = calls.length;
      const initial = await fetchBook(path);
      assert.equal(initial.state, 'MISS', path);
      assert.equal(initial.status, 200);
      const fromCache = await fetchBook(path, other.token);
      assert.equal(fromCache.state, 'HIT', path);
      assert.deepEqual(fromCache.bytes, path.startsWith('cover') ? coverBytes : Buffer.from(feed(before + 1)));
      assert.deepEqual(fromCache.bytes, initial.bytes);
      for (const token of [null, 'invalid']) {
        const denied = await fetchBook(path, token);
        assert.equal(denied.status, 401);
        assert.equal(denied.state, null);
      }
      assert.equal(calls.length, before + 1, path);
      const last = calls.at(-1);
      assert.equal(last.url, 'https://books.invalid/manjian-opds/showcase/' + path);
      assert.equal(last.headers.get('X-Manjian-Scope'), hash('opds-showcase/shared-v1'));
      assert.equal(last.headers.get('X-Manjian-Opds-Origin'), 'test-only');
      for (const name of ['Cookie', 'Authorization', 'If-Match']) assert.equal(last.headers.has(name), false);
    }
    if (kv) {
      const namespace = await mf.getKVNamespace('MANJIAN_OPDS_CACHE_KV');
      const { keys } = await namespace.list();
      assert.equal(keys.length, 4);
      const ttl = keys.map(k => Math.round(k.expiration - Date.now() / 1000));
      assert.equal(ttl.filter(s => s > 280 && s <= 301).length, 2);
      assert.equal(ttl.filter(s => s > 86380 && s <= 86401).length, 2);
      for (const key of keys) {
        assert.match(key.name, /^manjian-opds-shared-v1:[0-9a-f]{64}$/);
        assert.deepEqual(Object.keys(key.metadata), ['expires']);
      }
    }
    const internal = await mf.dispatchFetch('https://local.invalid/.internal/manjian-opds-shared-v1/' + hash('x'));
    assert.equal(internal.status, 404);
    await internal.body.cancel();
    assert.equal((await fetchBook('browse?path=A%20B')).state, 'HIT');
    const fresh = await fetchBook('catalog', other.token, refresh);
    assert.equal(fresh.state, 'REFRESH');
    assert.equal(fresh.bytes.toString(), feed(5));
    assert.equal((await fetchBook('catalog')).bytes.toString(), feed(5));
    assert.equal(calls.length, 5);
    await request('logout', 200, {}, user.token);
    assert.equal((await fetchBook('catalog')).status, 401);
    assert.equal(calls.length, 5);
    const load = mock.load;
    mock.load = () => new Response('removed', { status: 404 });
    assert.equal((await fetchBook('catalog', other.token, refresh)).status, 404);
    mock.load = load;
    assert.equal((await fetchBook('catalog', other.token)).state, 'MISS');
    assert.equal(calls.length, 7);
    await reconfigure({ MANJIAN_OPDS_CACHE_VERSION: '2' });
    assert.equal((await fetchBook('catalog', other.token)).state, 'MISS');
    assert.equal((await fetchBook('catalog', other.token)).state, 'HIT');
    await reconfigure({ MANJIAN_OPDS_CACHE_VERSION: '2', MANJIAN_OPDS_CACHE: '0' });
    assert.equal((await fetchBook('catalog', other.token)).state, null);
    assert.equal(calls.length, 9);
  });

  test('OPDS ' + backend + ' handles legacy feeds without caching arbitrary requests or bodies', async t => {
    const { calls, mock, fetchBook, user } = await cacheFixture(t, kv, false);
    assert.equal((await fetchBook('catalog')).state, 'MISS');
    assert.equal((await fetchBook('catalog')).state, 'HIT');
    assert.equal((await fetchBook('browse?path=dir')).state, 'MISS');
    assert.equal((await fetchBook('browse?path=dir')).state, 'HIT');
    assert.equal(calls.length, 2);
    assert.equal(calls[1].url, 'https://books.invalid/manjian-opds/browse?path=dir');
    for (const name of ['Authorization', 'X-Manjian-Scope', 'Cookie']) assert.equal(calls[0].headers.has(name), false);
    for (const path of ['catalog?token=1', 'browse?path=dir&page=2', 'browse?path=dir&path=dir',
      'browse?path=..', 'browse?path=%2Fdir', 'browse?path=A%3Fsig%3Dxxx', 'file?path=book.cbz']) {
      assert.equal((await fetchBook(path)).state, null, path);
      assert.equal((await fetchBook(path)).state, null, path);
    }
    assert.equal((await fetchBook('catalog', user.token, {}, 'HEAD')).state, null);
    for (const headers of [{ Range: 'bytes=0-2' }, { 'If-Match': '"x"' }, { 'Cache-Control': 'no-store' }]) {
      assert.equal((await fetchBook('catalog', user.token, headers)).state, null);
    }
    mock.load = () => bookResponse(feed('x').replace('1.epub', '1%5Bteam%40group%5D.epub'));
    assert.equal((await fetchBook('browse?path=marked')).state, 'MISS');
    assert.equal((await fetchBook('browse?path=marked')).state, 'HIT');
    for (const bad of [
      () => bookResponse(feed('x'), { 'Set-Cookie': 'session=test' }),
      () => bookResponse(feed('x').replace('1.epub', '1%5Buser%40example.com%5D.epub')),
      () => bookResponse(feed('x').replace('1.epub', 'user%40group%2F1.epub')),
      () => bookResponse(feed('x').replace('1.epub', 'mail%40host%5Bteam%40group%5D.epub')),
      () => bookResponse(feed('x'), { 'Content-Type': 'text/html' }),
      () => bookResponse(feed('x'), { Vary: 'Authorization' }),
      () => bookResponse(feed('x'), {}, 503),
      () => bookResponse('<html>private</html>'),
      () => bookResponse(feed('reader@example.invalid')),
      () => bookResponse(feed('test-only')),
      () => bookResponse(feed('https://cdn.invalid/image?sig=abc')),
      () => bookResponse(feed('x').replace('/v1/opds/catalog', 'https://cdn.invalid/image')),
      () => bookResponse(feed('x').replace('1.epub', '1.epub&amp;signature=abc')),
      () => bookResponse(feed('x').replace('1.epub', '1.epub%3Ftoken%3Dsecret')),
      () => bookResponse(feed('x').replace('</entry>', '<progress>10</progress></entry>')),
      () => bookResponse(feed('x').replace('</entry>', '</bad>')),
    ]) {
      const before = calls.length;
      mock.load = bad;
      assert.equal((await fetchBook('browse?path=unsafe')).state, 'BYPASS');
      assert.equal((await fetchBook('browse?path=unsafe')).state, 'BYPASS');
      assert.equal(calls.length, before + 2);
    }
  });
}

test('OPDS ignores unexpected showcase payloads, including mislabeled, oversized or annotated images', async t => {
  const { fetchBook, mock, calls } = await cacheFixture(t);
  const comment = Buffer.from([0xff, 0xfe, 0, 5, 1, 2, 3]);
  const annotated = Buffer.concat([coverBytes.subarray(0, 2), comment, coverBytes.subarray(2)]);
  const tooWide = Buffer.from(coverBytes);
  tooWide.writeUInt16BE(481, tooWide.indexOf(Buffer.from([0xff, 0xc0])) + 7);
  for (const bytes of [annotated, tooWide, Buffer.from('not an image'), Buffer.alloc(2 * 1024 * 1024 + 1)]) {
    mock.load = () => bookResponse(bytes);
    const before = calls.length;
    for (let i = 0; i < 2; i++) {
      const result = await fetchBook('cover?series=A+B');
      assert.equal(result.status, bytes.length > 2 * 1024 * 1024 ? 502 : 200);
      assert.notEqual(result.state, 'HIT');
    }
    assert.equal(calls.length, before + 2);
  }
  mock.load = () => bookResponse(feed('wrong type'), { 'Content-Type': 'text/xml' });
  assert.equal((await fetchBook('catalog')).status, 502);
  assert.equal((await fetchBook('catalog')).status, 502);
});

test('OPDS file redirects and page images never use the shared cache', async t => {
  const { get, calls } = await pageFixture(t, { cache: true });
  for (let i = 0; i < 2; i++) {
    const file = await get({ path: 'file', query: { path: pageQuery.path }, tag: null });
    assert.equal(file.status, 302);
    assert.equal(file.headers.get(cacheHeader), null);
    const page = await get();
    assert.equal(page.status, 200);
    assert.equal(page.headers.get(cacheHeader), null);
    await page.arrayBuffer();
  }
  assert.equal(calls.length, 4);
});

test('OPDS rejects expired and invalid cache values, isolates origins and modes and survives KV errors', async () => {
  const records = new Map();
  const kv = {
    async getWithMetadata(key, options) {
      assert.deepEqual(options, { type: 'arrayBuffer', cacheTtl: 30 });
      return records.get(key) ?? {};
    },
    async put(key, value, { expirationTtl, metadata }) {
      assert.equal(expirationTtl, 300);
      records.set(key, { value, metadata });
    },
  };
  let calls = 0;
  async function read({ host = 'local.invalid', origin = 'https://books.invalid', showcase = true } = {}) {
    const url = new URL('https://' + host + '/v1/opds/catalog');
    const { response, diagnostics } = await catalogFetch(new Request(url),
      { MANJIAN_OPDS_CACHE: '1', MANJIAN_OPDS_CACHE_KV: kv }, url, origin, showcase,
      async () => bookResponse(feed(++calls)));
    const result = await response.text();
    assert.equal(result, feed(calls));
    return diagnostics[cacheHeader];
  }
  assert.equal(await read(), 'MISS');
  assert.equal(await read(), 'HIT');
  const old = [...records.values()][0];
  old.metadata.expires = Date.now() - 1;
  assert.equal(await read(), 'MISS');
  [...records.values()][0].value = Buffer.from('private response');
  assert.equal(await read(), 'MISS');
  assert.equal(await read({ origin: 'https://other.invalid' }), 'MISS');
  assert.equal(await read({ host: 'other.invalid' }), 'MISS');
  assert.equal(await read({ showcase: false }), 'MISS');
  assert.equal(records.size, 4);
  kv.getWithMetadata = kv.put = async () => { throw new Error('KV unavailable'); };
  assert.equal(await read(), 'BYPASS');
  assert.equal(calls, 7);
});

test('OPDS mirror stores a large, chunked directory atomically and never enrolls unlisted paths', async t => {
  const { fetchBook, state, storage, mock, calls } = await mirrorFixture(t);
  state.summary = '测试'.repeat(55000);
  assert.equal((await fetchBook('catalog')).state, 'MISS');
  assert.equal((await fetchBook(folderPath)).state, 'MISS');
  const db = await storage();
  const parts = await db.exec('SELECT seq FROM parts WHERE route=? ORDER BY seq', '/v1/opds/' + folderPath);
  assert.deepEqual(parts.map(p => p.seq), [0, 1]);
  mock.load = () => new Response('unavailable', { status: 503 });
  const copy = await fetchBook(folderPath);
  assert.equal(copy.bytes.toString(), directoryXML(true, state));
  assert.equal(copy.state, 'HIT');
  assert.equal(calls.length, 2);
  const unknown = 'cover?path=absent%2Funknown.cbz';
  mock.load = () => bookResponse(coverBytes);
  for (let i = 0; i < 2; i++) assert.equal((await fetchBook(unknown)).state, null);
  assert.equal(calls.length, 4);
  assert.equal((await db.exec('SELECT route FROM items WHERE route=?', '/v1/opds/' + unknown)).length, 0);
});

function subdirectories(paths) {
  const entries = paths.map(path => '<entry><title>版别</title>' +
    '<link rel="subsection" href="/v1/opds/browse?path=' + path + '"/>' +
    '<link rel="http://opds-spec.org/image/thumbnail" href="/v1/opds/cover?series=' + path + '"/></entry>');
  return directoryXML(true, { missing: true }).replace('</feed>', entries.join('') + '</feed>');
}

test('OPDS mirror borrows an available child jacket without storing it, and honors parent refresh', async t => {
  const { fetchBook, mock, show, calls, user, other, storage } = await mirrorFixture(t);
  const ten = 'A+B%2FEdition10', two = 'A+B%2FEdition2', one = 'A+B%2FEdition1';
  const image = Buffer.from(coverBytes);
  image[8] = 17;
  let folders = [ten, two, one], real = false;
  mock.load = req => {
    if (req.url.endsWith(folderPath)) return bookResponse(subdirectories(folders));
    if (req.url.endsWith(jacketPath)) return real ? bookResponse(image) : new Response(null, { status: 404 });
    if (req.url.endsWith('series=' + two)) return bookResponse(image);
    return show(req);
  };
  await fetchBook('catalog');
  await fetchBook(folderPath);
  assert.equal((await fetchBook(jacketPath)).status, 404);
  await fetchBook('cover?series=' + ten);
  const before = calls.length;
  assert.equal((await fetchBook(jacketPath, null)).status, 401);
  const borrowed = await fetchBook(jacketPath, other.token);
  assert.equal(borrowed.state, 'HIT');
  assert.deepEqual(borrowed.bytes, coverBytes);
  assert.equal(calls.length, before);
  await fetchBook('cover?series=' + two);
  assert.deepEqual((await fetchBook(jacketPath)).bytes, image);
  assert.equal(calls.length, before + 1);
  const db = await storage();
  const alias = '/v1/opds/' + jacketPath;
  assert.equal((await db.exec('SELECT signature FROM items WHERE route=?', alias))[0].signature, null);
  assert.equal((await db.exec('SELECT seq FROM parts WHERE route=?', alias)).length, 0);
  folders = [ten, one];
  await fetchBook(folderPath, user.token, refresh);
  assert.deepEqual((await fetchBook(jacketPath)).bytes, coverBytes);
  assert.equal(calls.length, before + 2);
  real = true;
  assert.equal((await fetchBook(jacketPath, user.token, refresh)).state, 'REFRESH');
  assert.deepEqual((await fetchBook(jacketPath)).bytes, image);
  assert.equal(calls.length, before + 3);
});

test('OPDS mirror reuses a grandchild volume but rejects unrelated, skipped and stale images', async t => {
  const { fetchBook, mock, show, calls, user, storage } = await mirrorFixture(t);
  const skip = 'A+B%2FOther%2FSkipped', child = 'A+B%2FChild', second = child + '%2FSecond';
  const book = 'cover?path=' + second + '%2F1.pdf';
  mock.load = req => {
    if (req.url.endsWith(folderPath)) return bookResponse(subdirectories(['A+BB%2FElsewhere', skip, child]));
    if (req.url.endsWith('path=' + child)) return bookResponse(subdirectories([second]));
    if (req.url.endsWith('path=' + second)) return bookResponse(directoryXML(true).replaceAll(/A%20B|A\+B/g, second));
    if (req.url.endsWith(jacketPath)) return new Response(null, { status: 404 });
    return show(req);
  };
  for (const route of ['catalog', folderPath, 'cover?series=' + skip, 'browse?path=' + child, 'browse?path=' + second]) {
    assert.equal((await fetchBook(route)).state, 'MISS', route);
  }
  assert.equal((await fetchBook('cover?series=A+BB%2FElsewhere')).state, null);
  assert.equal((await fetchBook(jacketPath)).status, 404);
  await fetchBook(book);
  const before = calls.length;
  const borrowed = await fetchBook(jacketPath);
  assert.equal(borrowed.state, 'HIT');
  assert.deepEqual(borrowed.bytes, coverBytes);
  assert.equal(calls.length, before);
  const db = await storage();
  await db.exec('UPDATE items SET due=0 WHERE route=?', '/v1/opds/' + book);
  assert.equal((await fetchBook(jacketPath)).status, 404);
  await fetchBook(book, user.token, refresh);
  await db.exec("UPDATE parts SET data=x'00' WHERE route=?", '/v1/opds/' + book);
  assert.equal((await fetchBook(jacketPath)).status, 404);
  assert.equal(calls.length, before + 3);
});

test('OPDS mirror consults the origin for a mixed parent even when its direct book has no image', async t => {
  const { fetchBook, mock, show, calls } = await mirrorFixture(t);
  const child = 'A+B%2FSpecial';
  const body = subdirectories([child]).replace('</feed>', '<entry><title>第 1 册</title>' +
    '<link rel="http://opds-spec.org/acquisition" href="/v1/opds/file?path=A+B%2F1.epub"/></entry></feed>');
  mock.load = req => req.url.endsWith(folderPath) ? bookResponse(body) : show(req);
  for (const route of ['catalog', folderPath, 'cover?series=' + child]) await fetchBook(route);
  assert.equal((await fetchBook(jacketPath)).state, 'MISS');
  assert.ok(calls.at(-1).url.endsWith(jacketPath));
  assert.equal(calls.length, 4);
});
