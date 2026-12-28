import { createHash } from 'node:crypto';
import { catalogFetch, relativePath, sharedScope } from './opds_cache.mjs';

const widths = new Set(['800', '1024']);
const cacheStates = new Set(['hit', 'miss', 'ahead', 'joined']);
const pageHeaders = {
  'Cache-Control': 'private, no-store',
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff',
};
const allowedErrors = new Set([400, 401, 403, 404, 412, 413, 415, 416, 422, 429, 503, 504]);

function comicPath(path) {
  return relativePath(path) && /\.(?:cbz|epub)$/i.test(path);
}

export function pageCapabilities(url, env) {
  return env.MANJIAN_OPDS_PAGES === '1' && url.pathname === '/v1/opds/file' &&
    url.searchParams.getAll('path').length === 1 && comicPath(url.searchParams.get('path'))
    ? { 'X-Manjian-Page-Widths': [...widths].join(',') } : {};
}

function unsigned(value, max, min = 0) {
  return value !== null && /^(0|[1-9][0-9]*)$/.test(value) &&
    Number(value) >= min && Number(value) <= max;
}

function validTag(value) {
  // A Baidu file handle can use a bare, case-sensitive 32-character tag.
  // Weak tags, wildcards and lists cannot pin a single archive version.
  return value && value.length <= 1024 && /^(?:[a-fA-F0-9]{32}|"[\x21\x23-\x7e]*")$/.test(value);
}

function pageQuery(url) {
  const params = url.searchParams;
  return params.size === 6 && !/%(?![\da-f]{2})/i.test(url.search) &&
    comicPath(params.get('path')) &&
    unsigned(params.get('entry'), 65534) &&
    widths.has(params.get('width')) &&
    unsigned(params.get('size'), 32 * 1024 * 1024, 1) &&
    unsigned(params.get('crc'), 0xffffffff) &&
    unsigned(params.get('length'), 2 ** 32, 1);
}

// Reading order can differ from ZIP directory order. The client can hint
// one other entry, inheriting the authenticated archive, version and width.
function validNextEntry(value, current) {
  if (value.length > 24) return false;
  const fields = value.split(',');
  return fields.length === 3 && fields[0] !== current &&
    unsigned(fields[0], 65534) && unsigned(fields[1], 2 * 1024 * 1024, 1) &&
    unsigned(fields[2], 0xffffffff);
}

// Never relay an origin error body, cookie, redirect or signed URL.
const empty = status => new Response(null, { status, headers: pageHeaders });

export async function servePage(request, url, accountId, originBase, originKey) {
  if (typeof accountId !== 'string' || !accountId) return empty(401);
  const version = request.headers.get('If-Match');
  if (!validTag(version) || !pageQuery(url)) return empty(400);
  const next = request.headers.get('X-Manjian-Next-Entry');
  if (next !== null && !validNextEntry(next, url.searchParams.get('entry'))) return empty(400);
  const scope = createHash('sha256').update('opds-page/v1:' + accountId).digest('hex');
  const target = originBase + '/manjian-opds/page?' + url.searchParams.toString();
  const upstream = await fetch(target, {
    headers: {
      'X-Manjian-Opds-Origin': originKey,
      'X-Manjian-Scope': scope,
      'If-Match': version,
      'Accept-Encoding': 'identity',
      ...(next !== null ? { 'X-Manjian-Next-Entry': next } : {}),
    },
    redirect: 'manual',
    cache: 'no-store',
    signal: request.signal,
  });
  const reject = async status => {
    await upstream.body?.cancel();
    return empty(status);
  };
  if (upstream.status !== 200) return reject(allowedErrors.has(upstream.status) ? upstream.status : 502);
  const headers = upstream.headers;
  const tag = headers.get('ETag');
  if (!validTag(tag)) return reject(502);
  if (tag !== version) return reject(412);
  const length = headers.get('Content-Length');
  const type = headers.get('Content-Type')?.toLowerCase();
  const cache = headers.get('X-Manjian-Page-Cache');
  if (!upstream.body || !unsigned(length, 16 * 1024 * 1024, 1) ||
      (type !== 'image/jpeg' && type !== 'image/png') ||
      !cacheStates.has(cache) ||
      headers.has('Content-Range') ||
      ![null, 'identity'].includes(headers.get('Content-Encoding'))) return reject(502);
  const out = new Headers({
    ...pageHeaders,
    'ETag': tag,
    'Content-Type': type,
    'Content-Length': length,
    'X-Manjian-Page-Cache': cache,
  });
  for (const field of ['X-Manjian-Source-Bytes', 'X-Manjian-Volume-Bytes']) {
    const bytes = headers.get(field);
    if (unsigned(bytes, Number.MAX_SAFE_INTEGER)) out.set(field, bytes);
  }
  const reused = headers.get('X-Manjian-Source-Reused');
  if (reused === '0' || reused === '1') out.set('X-Manjian-Source-Reused', reused);
  const ahead = headers.get('X-Manjian-Page-Ahead');
  if (['queued', 'skipped', 'none'].includes(ahead)) out.set('X-Manjian-Page-Ahead', ahead);
  return new Response(upstream.body, { headers: out });
}

// Authenticated OPDS Atom feeds and thumbnails use a separate, optional
// origin route. Never forward credentials, arbitrary URLs or CDN hops.
export async function serveShowcase(request, url, accountId, originBase, originKey, env) {
  if (typeof accountId !== 'string' || !accountId) return empty(401);
  const route = url.pathname.slice('/v1/opds/'.length);
  const cover = route === 'cover';
  const args = url.searchParams;
  const series = cover && args.has('series');
  const path = args.get(series ? 'series' : 'path');
  if (/%(?![\da-f]{2})/i.test(url.search) || !['catalog', 'browse', 'cover'].includes(route) ||
      (route === 'catalog' ? args.size !== 0 : args.size !== 1 || !relativePath(path)) ||
      (cover && !series && !/\.(epub|cbz|pdf)$/i.test(path))) return empty(400);
  const target = originBase + '/manjian-opds/showcase/' + route + (args.size ? '?' + args : '');
  const { response: upstream, diagnostics } = await catalogFetch(
    request, env, url, originBase, true, shared => fetch(target, {
      headers: {
        'X-Manjian-Opds-Origin': originKey,
        'X-Manjian-Scope': shared ? sharedScope :
          createHash('sha256').update('opds-showcase/v1:' + accountId).digest('hex'),
        'Accept-Encoding': 'identity',
      },
      redirect: 'manual',
      cache: 'no-store',
      signal: request.signal,
    }),
  );
  const type = cover ? 'image/jpeg' : 'application/atom+xml; charset=utf-8';
  const length = upstream.headers.get('Content-Length');
  if (upstream.status !== 200 || !upstream.body || !unsigned(length, 2 * 1024 * 1024, 1) ||
      upstream.headers.get('Content-Type')?.toLowerCase() !== type ||
      upstream.headers.has('Content-Range') ||
      ![null, 'identity'].includes(upstream.headers.get('Content-Encoding'))) {
    await upstream.body?.cancel();
    return empty(allowedErrors.has(upstream.status) ? upstream.status : 502);
  }
  return new Response(upstream.body, { headers: {
    ...pageHeaders, ...diagnostics, 'Content-Type': type, 'Content-Length': length,
  } });
}
