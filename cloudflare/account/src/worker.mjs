import { DurableObject } from 'cloudflare:workers';
import accountSchema from './accounts.sql';
import progressSchema from './progress.sql';
import { Accounts, Rejection } from './accounts.mjs';
import { EmailCodes, optionsFor } from './email_codes.mjs';
import { readProgress, writeProgress } from './progress.mjs';

function reply(data, status = 200) {
  return Response.json(data, {
    status,
    headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' },
  });
}

const routes = new Set([
  'GET /v1/options', 'GET /v1/security', 'POST /v1/devices/revoke',
  'POST /v1/email/code', 'POST /v1/email/login', 'POST /v1/email/reset', 'POST /v1/email/bind',
  'POST /v1/register', 'POST /v1/login', 'POST /v1/logout', 'POST /v1/delete',
  'GET /v1/session', 'GET /v1/progress', 'POST /v1/progress',
]);

async function bodyOf(request, limit) {
  if (request.method === 'GET') return null;
  if (request.headers.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json' ||
      request.headers.has('content-encoding') || !request.body) throw new Rejection(400, 'invalid');
  if (Number(request.headers.get('content-length')) > limit) throw new Rejection(413, 'invalid');
  const bytes = new Uint8Array(limit);
  let offset = 0;
  for await (const part of request.body) {
    if (part.length > limit - offset) throw new Rejection(413, 'invalid');
    bytes.set(part, offset);
    offset += part.length;
  }
  try {
    return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, offset)));
  } catch {
    throw new Rejection(400, 'invalid');
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol !== 'https:') return reply({ error: 'invalid' }, 400);
    if (url.pathname === '/health' && request.method === 'GET') {
      return reply({ api: 1, registration: optionsFor(env).inviteRequired ? 'invite' : 'open' });
    }
    const route = request.method + ' ' + url.pathname;
    if (!routes.has(route)) return reply({ error: 'invalid' }, 404);
    if (url.search && (route !== 'GET /v1/progress' || !/^\?after=[a-f0-9]{64}$/.test(url.search))) {
      return reply({ error: 'invalid' }, 400);
    }
    try {
      const gate = url.pathname.startsWith('/v1/email/') ||
        ['POST /v1/login', 'POST /v1/register', 'POST /v1/delete'].includes(route)
        ? env.AUTH_GATE : env.SYNC_GATE;
      const key = request.headers.get('CF-Connecting-IP') ?? 'unknown';
      if (!(await gate.limit({ key })).success) return reply({ error: 'limited' }, 429);
      if (route === 'GET /v1/options') return reply(optionsFor(env));
      return await env.ACCOUNTS.getByName('invite-directory-v1').fetch(request);
    } catch {
      return reply({ error: 'unavailable' }, 503);
    }
  },
};

// A single invite directory keeps account uniqueness, invite redemption,
// session revocation and progress writes in one SQLite consistency domain.
export class AccountDirectory extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(accountSchema);
    this.sql.exec(progressSchema);
    this.accounts = new Accounts(ctx.storage, JSON.parse(env.INVITE_HASHES ?? '{}'),
      new EmailCodes(ctx, env), env.LOCAL_INVITE_KEY);
  }

  async fetch(request) {
    try {
      const url = new URL(request.url);
      const body = await bodyOf(request, url.pathname === '/v1/progress' ? 96 * 1024 : 2048);
      // No awaits between authentication and the final SQLite operation.
      const auth = this.accounts;
      const header = request.headers.get('Authorization');
      const platform = request.headers.get('X-Manjian-Platform');
      switch (url.pathname) {
        case '/v1/register': return reply(auth.register(body, platform), 201);
        case '/v1/login': return reply(auth.login(body, platform));
        case '/v1/email/code': return reply(auth.requestCode(body, header));
        case '/v1/email/login': return reply(auth.loginByCode(body, platform));
        case '/v1/email/reset': return reply(auth.reset(body));
        case '/v1/email/bind': return reply(auth.bind(header, body));
      }
      const user = auth.session(header);
      switch (url.pathname) {
        case '/v1/session': return reply(user);
        case '/v1/security': return reply(auth.security(user, header));
        case '/v1/devices/revoke': return reply(auth.revoke(user, header, body));
        case '/v1/logout': return reply(auth.signOut(header, body));
        case '/v1/delete': return reply(auth.remove(user, body));
        case '/v1/progress':
          return reply(request.method === 'GET'
            ? readProgress(this.sql, user.accountId, url.searchParams.get('after'))
            : writeProgress(this.sql, user.accountId, body));
        default: return reply({ error: 'invalid' }, 404);
      }
    } catch (error) {
      if (error instanceof Rejection) return reply({ error: error.message }, error.status);
      if (error instanceof RangeError) {
        if (error.message === 'capacity') return reply({ error: 'capacity' }, 409);
        return reply({ error: 'invalid' }, 400);
      }
      return reply({ error: 'unavailable' }, 503);
    }
  }
}
