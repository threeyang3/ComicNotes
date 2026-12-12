import assert from 'node:assert/strict';
import test from 'node:test';
import { mailConfigured, sendCode, validEmail } from '../src/brevo.mjs';

const env = { BREVO_API_KEY: 'test-key', BREVO_SENDER_EMAIL: 'mail@example.org' };
const request = { email: 'reader+one@example.com', purpose: 'register', code: '012345' };

test('mail configuration requires a single sender address and a usable API key', () => {
  assert.equal(mailConfigured(env), true);
  assert.equal(mailConfigured({}), false);
  for (const key of [null, '', ' ', 'test\r\nkey', 123]) {
    assert.equal(mailConfigured({ ...env, BREVO_API_KEY: key }), false);
  }
  assert.equal(validEmail('Reader.One+main@sub-1.example.com'), true);
  for (const email of [
    undefined, '', 'no-domain', 'a@localhost', '.a@example.com', 'a.@example.com',
    'a..b@example.com', 'a@-example.org', 'a@ex..org', 'a@ex-.org',
    'a@b@example.org', 'a@example.org,other@example.org', 'a@example.org\r\nBcc:x',
    'x'.repeat(65) + '@example.org', 'a@' + 'x'.repeat(64) + '.org',
    'a@' + ('x'.repeat(63) + '.').repeat(4) + 'org',
  ]) {
    assert.equal(mailConfigured({ ...env, BREVO_SENDER_EMAIL: email }), false);
  }
});

test('invalid inputs are rejected before contacting the provider', async () => {
  let calls = 0;
  const transport = () => { calls++; };
  assert.equal(await sendCode({}, request, transport), false);
  for (const invalid of [
    { email: 'not-mail' }, { code: '12345' }, { code: 123456 }, { code: '123456\n' },
    { purpose: 'constructor' }, { purpose: 'unknown' }, { purpose: ['login'] },
  ]) {
    assert.equal(await sendCode(env, { ...request, ...invalid }, transport), false);
  }
  assert.equal(calls, 0);
});

test('each action sends one plain text message with the code only in the body', async () => {
  const actions = { register: '注册账号', login: '登录账号', bind: '绑定邮箱', reset: '重置密码' };
  for (const [purpose, action] of Object.entries(actions)) {
    const calls = [];
    const sent = await sendCode(env, { ...request, purpose }, async (url, options) => {
      calls.push({ url, options });
      return Response.json({ messageId: 'accepted' }, { status: 201 });
    });
    assert.equal(sent, true);
    assert.equal(calls.length, 1);
    const [{ url, options }] = calls;
    assert.equal(url, 'https://api.brevo.com/v3/smtp/email');
    assert.equal(options.method, 'POST');
    assert.equal(options.redirect, 'manual');
    assert.equal(options.headers['api-key'], env.BREVO_API_KEY);
    assert.equal(options.headers['Content-Type'], 'application/json');
    const { textContent, ...metadata } = JSON.parse(options.body);
    assert.deepEqual(metadata, {
      sender: { name: '漫笺', email: env.BREVO_SENDER_EMAIL },
      to: [{ email: request.email }],
      subject: `漫笺 · ${action}验证码`,
    });
    assert.ok(textContent.includes(action));
    assert.match(textContent, /012345/);
    assert.match(textContent, /10 分钟/);
    assert.doesNotMatch(textContent, /test-key|@|https?:/);
  }
});

test('provider errors and malformed acknowledgements fail without retries', async () => {
  for (const respond of [
    () => { throw new Error('network error'); },
    () => Response.json({ messageId: 'unexpected' }, { status: 200 }),
    () => Response.redirect('https://example.invalid/', 307),
    () => new Response('', { status: 429 }),
    () => new Response('', { status: 201 }),
    () => Response.json({}, { status: 201 }),
    () => Response.json({ messageId: '  ' }, { status: 201 }),
    () => Response.json({ messageId: 1 }, { status: 201 }),
  ]) {
    let calls = 0;
    const sent = await sendCode(env, request, async () => {
      calls++;
      return respond();
    });
    assert.equal(sent, false);
    assert.equal(calls, 1);
  }
});

test('a stalled request is aborted after five seconds', async t => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  let signal;
  const result = sendCode(env, request, (_, options) => {
    signal = options.signal;
    return new Promise((_, reject) => signal.addEventListener('abort', () => reject(signal.reason)));
  });
  assert.equal(signal.aborted, false);
  t.mock.timers.tick(5000);
  assert.equal(signal.aborted, true);
  assert.equal(await result, false);
});
