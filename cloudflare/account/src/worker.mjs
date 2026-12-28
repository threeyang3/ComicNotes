import catalogPage from './catalog.html';
import { DurableObject } from 'cloudflare:workers';
import accountSchema from './accounts.sql';
import progressSchema from './progress.sql';
import { Accounts, Rejection } from './accounts.mjs';
import { EmailCodes, optionsFor } from './email_codes.mjs';
import { catalogFetch, catalogOrigin, mirrorName } from './opds_cache.mjs';
export { OpdsMirror } from './opds_mirror.mjs';
import { pageCapabilities, servePage, serveShowcase } from './opds_pages.mjs';
import { coverExchange, librarySnapshot, readProgress, writeProgress } from './progress.mjs';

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
  'POST /v1/covers', 'GET /v1/library', 'POST /v1/library',
  'GET /v1/session', 'GET /v1/progress', 'POST /v1/progress',
]);

async function bodyOf(request, limit) {
  if (request.method === 'GET') return null;
  if (request.headers.get('content-type')?.split(';')[0].trim().toLowerCase() !== 'application/json' ||
      request.headers.has('content-encoding') || !request.body) throw new Rejection(400, 'invalid');
  if (Number(request.headers.get('content-length')) > limit) throw new Rejection(413, 'invalid');
  const bytes = new Uint8Array(Number(request.headers.get('content-length')) || limit);
  let offset = 0;
  for await (const part of request.body) {
    if (part.length > bytes.length - offset) throw new Rejection(413, 'invalid');
    bytes.set(part, offset);
    offset += part.length;
  }
  try {
    return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, offset)));
  } catch {
    throw new Rejection(400, 'invalid');
  }
}

const opdsPaths = new Set(['/v1/opds/catalog', '/v1/opds/browse', '/v1/opds/file']);
const baiduFileRe = /^https:\/\/[a-z0-9-]{1,32}\.baidupcs\.com(?::443)?\//;
const privateQuery = /access.?token|refresh.?token|authorization|cookie|password|secret|credential/i;

function trustedFileRedirect(location) {
  if (location.length > 8192 || !baiduFileRe.test(location) || /[^\x21-\x7e]|#/.test(location)) return false;
  // Match the page resolver and app. Decode names for validation only.
  for (const name of new URL(location).searchParams.keys()) {
    if (privateQuery.test(name)) return false;
  }
  return true;
}

async function handleOpds(request, env, url) {
  const page = url.pathname === '/v1/opds/page';
  const cover = url.pathname === '/v1/opds/cover';
  const showcase = env.MANJIAN_OPDS_SHOWCASE === '1' && request.method === 'GET' &&
    (cover || (url.pathname === '/v1/opds/catalog' && !url.search) ||
      (url.pathname === '/v1/opds/browse' && url.searchParams.size === 1 && url.searchParams.has('path')));
  const ip = request.headers.get('CF-Connecting-IP') ?? 'unknown';
  const key = page ? 'opds-page:' + ip : cover ? 'opds-cover:' + ip : ip;
  if (!(await env.SYNC_GATE.limit({ key })).success) return reply({ error: 'limited' }, 429);
  const authHeader = request.headers.get('Authorization');
  if (!authHeader) return reply({ error: 'unauthorized' }, 401);
  const sessionCheck = await env.ACCOUNTS.getByName('invite-directory-v1').fetch(
    new Request('https://internal/v1/session', {
      method: 'GET',
      headers: { Authorization: authHeader },
    }),
  );
  if (sessionCheck.status !== 200) {
    await sessionCheck.body?.cancel();
    return reply({ error: 'unauthorized' }, 401);
  }
  const accountId = page || showcase ? (await sessionCheck.json()).accountId : null;
  if (!page && !showcase) await sessionCheck.body?.cancel();

  const originKey = env.MANJIAN_OPDS_ORIGIN_KEY;
  if (!originKey) return reply({ error: 'unavailable' }, 503);
  const originBase = catalogOrigin(env);
  if (page) return servePage(request, url, accountId, originBase, originKey);
  if (showcase) return serveShowcase(request, url, accountId, originBase, originKey, env);
  const target = originBase + '/manjian-opds' + url.pathname.slice('/v1/opds'.length) + url.search;
  const { response: upstream, diagnostics } = await catalogFetch(
    request, env, url, originBase, false, shared => fetch(target, {
      method: request.method,
      headers: {
        'X-Manjian-Opds-Origin': originKey,
        'Accept-Encoding': 'identity',
        Accept: shared ? 'application/atom+xml' : request.headers.get('Accept') || '*/*',
      },
      redirect: 'manual',
      cache: 'no-store',
      signal: request.signal,
    }),
  );
  if (upstream.status === 302) {
    await upstream.body?.cancel();
    const loc = upstream.headers.get('Location') ?? '';
    if (url.pathname !== '/v1/opds/file' || !trustedFileRedirect(loc)) {
      return reply({ error: 'unavailable' }, 502);
    }
    return new Response(null, {
      status: 302,
      headers: {
        ...pageCapabilities(url, env),
        Location: loc,
        'Cache-Control': 'private, no-store',
        'Referrer-Policy': 'no-referrer',
        'X-Content-Type-Options': 'nosniff',
      },
    });
  }
  const respHeaders = new Headers({
    ...diagnostics,
    'Cache-Control': 'private, no-store',
    'X-Content-Type-Options': 'nosniff',
  });
  const ct = upstream.headers.get('Content-Type');
  if (ct) respHeaders.set('Content-Type', ct);
  return new Response(upstream.body, { status: upstream.status, headers: respHeaders });
}

export default {
  async scheduled(_controller, env) {
    const name = mirrorName(env);
    if (name) await env.MANJIAN_OPDS_MIRROR_DB.getByName(name).sync();
  },

  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol !== 'https:') return reply({ error: 'invalid' }, 400);
    // Only interactive browser navigation opts into the UI. Keep feed authentication intact.
    if (request.method === 'GET' && url.pathname === '/v1/opds/catalog' &&
        !request.headers.has('Authorization') && request.headers.get('Sec-Fetch-Dest') === 'document' &&
        request.headers.get('Accept')?.includes('text/html')) {
      return new Response(null, { status: 303, headers: {
        Location: '/opds', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
      } });
    }
    if (request.method === 'GET' && ['/opds', '/opds/'].includes(url.pathname)) {
      const nonce = crypto.randomUUID();
      return new Response(catalogPage.replaceAll('__NONCE__', nonce), {
        headers: {
          'Content-Type': 'text/html; charset=utf-8',
          'Cache-Control': 'no-store',
          'Referrer-Policy': 'no-referrer',
          'X-Content-Type-Options': 'nosniff',
          'Content-Security-Policy': `default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
        },
      });
    }
    if (url.pathname === '/health' && request.method === 'GET') {
      return reply({ api: 1, registration: optionsFor(env).inviteRequired ? 'invite' : 'open' });
    }
    if (((request.method === 'GET' || request.method === 'HEAD') && opdsPaths.has(url.pathname)) ||
        (request.method === 'GET' && url.pathname === '/v1/opds/cover' && env.MANJIAN_OPDS_SHOWCASE === '1') ||
        (request.method === 'GET' && url.pathname === '/v1/opds/page' && env.MANJIAN_OPDS_PAGES === '1')) {
      try {
        return await handleOpds(request, env, url);
      } catch {
        return reply({ error: 'unavailable' }, 503);
      }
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
      const library = ['/v1/library', '/v1/covers'].includes(url.pathname);
      // Reject unauthenticated uploads before buffering, and recheck after the await.
      if (library && request.method === 'POST') this.accounts.session(request.headers.get('Authorization'));
      const body = await bodyOf(request, library ? (url.pathname === '/v1/covers' ? 1400000 : 4194432) : url.pathname === '/v1/progress' ? 96 * 1024 : 2048);
      if (library && request.method === 'POST' && body === null) throw new RangeError();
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
        case '/v1/covers': return reply(coverExchange(this.sql, user.accountId, body));
        case '/v1/library': return reply(this.ctx.storage.transactionSync(
          () => librarySnapshot(this.sql, user.accountId, body,
            request.headers.get('X-Manjian-Library'), request.headers.get('X-Manjian-Library-Prefix'))));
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
        if (['libraryConflict', 'libraryCapacity', 'coverCapacity'].includes(error.message)) return reply({ error: error.message }, 409);
        if (error.message === 'capacity') return reply({ error: 'capacity' }, 409);
        return reply({ error: 'invalid' }, 400);
      }
      return reply({ error: 'unavailable' }, 503);
    }
  }
}
