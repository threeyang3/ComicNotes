import { createHash } from 'node:crypto';

export const limit = 2 * 1024 * 1024;
const atom = 'http://www.w3.org/2005/Atom';
const namespace = 'manjian-opds-shared-v1';
const secrets = /(?:access[_-]?token|refresh[_-]?token|authorization|cookie|password|secret|credential|api[_-]?key|signature|(?:^|[^a-z])(?:token|sig|sign|auth|expires|signedurl|session|accountid|username)\s*[:=]|\bbearer\s+|baidupcs\.com)/i;

export function relativePath(path) {
  return path && [...path].length <= 2048 &&
    !/[\\\x00-\x1f\x7f-\x9f\ufffd]/.test(path) &&
    path.split('/').every(part => part && part !== '.' && part !== '..');
}

export function approvedPath(url, link = false) {
  const { pathname, search, searchParams: query } = url;
  if (url.hash || url.username || url.password) return false;
  if (pathname === '/v1/opds/catalog') return !search;
  if (query.size !== 1 || !/^\?(?:path|series)=[^&]+$/.test(search) || /%(?![\da-f]{2})/i.test(search)) return false;
  const cover = pathname === '/v1/opds/cover';
  const series = cover && query.has('series');
  const path = query.get(series ? 'series' : 'path');
  if (!relativePath(path) || secrets.test(path) || /[?#]|%[a-f\d]{2}/i.test(path)) return false;
  // Only a bracketed release-group suffix in an encoded book filename.
  // Keep mail addresses, userinfo, folder names and free text excluded.
  if (path.includes('@') && (series || pathname === '/v1/opds/browse' ||
      !/^[^@]*\[[a-z0-9_-]{1,32}@[a-z0-9_-]{1,32}\]\.(?:epub|cbz|pdf)$/i.test(path))) return false;
  if (pathname === '/v1/opds/browse' || series) return true;
  return (cover || (link && pathname === '/v1/opds/file')) && /\.(epub|cbz|pdf)$/i.test(path);
}

const allowed = {
  feed: ['title', 'id', 'updated', 'subtitle', 'author', 'link', 'entry'],
  entry: ['title', 'id', 'updated', 'published', 'summary', 'content', 'author', 'link', 'category'],
  author: ['name'],
};

// A strict subset of the built-in Atom wire format, not a general XML parser.
// Unknown elements, extensions, embedded markup, remote links, extra query
// fields and personal reading metadata always stay on the uncached path.
function sharedFeed(bytes, origin, originKey, inspect) {
  const xml = new TextDecoder('utf-8', { fatal: true }).decode(bytes).trim()
    .replace(/^<\?xml\s+version=["']1\.0["'](?:\s+encoding=["']utf-8["'])?\s*\?>\s*/i, '');
  if (!xml.startsWith('<feed ') || !xml.endsWith('</feed>') || secrets.test(xml) ||
      (originKey && xml.includes(originKey)) ||
      /@|&#|[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(xml)) return false;
  const stack = [];
  const dc = new Set();
  let entry;
  const attribute = /\s+([\w:.-]+)\s*=\s*(?:"([^"<]*)"|'([^'<]*)')/y;
  let cursor = 0, count = 0, hasTitle = false;
  while (cursor < xml.length) {
    const next = xml.indexOf('<', cursor);
    if (next < 0 || ++count > 120000) return false;
    const content = xml.slice(cursor, next).trim();
    if (content && (!stack.length || Object.hasOwn(allowed, stack.at(-1)) ||
        /(?:https?:|\/\/|&(?!(?:amp|quot|apos);)|%[0-9a-f]{2})/i.test(content))) return false;
    const end = xml.indexOf('>', next);
    if (end < 0 || end - next > 16384) return false;
    const tag = xml.slice(next + 1, end);
    cursor = end + 1;
    if (tag.startsWith('/')) {
      if (tag.slice(1) !== stack.pop() || (!stack.length && cursor !== xml.length)) return false;
      if (tag === '/entry' && entry) {
        inspect(entry.links, xml.slice(entry.start, cursor));
        entry = undefined;
      }
      continue;
    }
    const name = /^[a-z][a-z0-9:]*/.exec(tag)?.[0];
    const field = stack.at(-1) === 'entry' && dc.has(name);
    if (stack.length ? !field && !allowed[stack.at(-1)]?.includes(name) : name !== 'feed') return false;
    if (name === 'entry' && inspect) entry = { start: next, links: [] };
    if (name === 'title' && stack.length === 1) hasTitle = true;
    let position = name.length;
    const attributes = Object.create(null);
    for (;;) {
      attribute.lastIndex = position;
      const attr = attribute.exec(tag);
      if (!attr) break;
      position = attribute.lastIndex;
      const key = attr[1], value = attr[2] ?? attr[3];
      if (Object.hasOwn(attributes, key)) return false;
      attributes[key] = value;
      if (key === 'xmlns' && value === atom) continue;
      if (name === 'feed' && key.startsWith('xmlns:') && /^https?:\/\/(?:opds-spec\.org|purl\.org|www\.w3\.org)\/[\w/.-]*$/.test(value)) {
        if (value === 'http://purl.org/dc/terms/') {
          for (const field of ['language', 'publisher']) dc.add(key.slice(6) + ':' + field);
        }
        continue;
      }
      if (key === 'href' && name === 'link') {
        if (!value.startsWith('/v1/opds/') && !value.startsWith(origin + '/v1/opds/')) return false;
        const url = new URL(value, origin);
        if (url.origin !== origin || !approvedPath(url, true)) return false;
        if (entry) entry.links.push(url);
      } else if (name === 'link' && key === 'rel') {
        if (!/^(?:self|start|up|subsection|collection|alternate|next|http:\/\/opds-spec\.org\/(?:acquisition|image|cover)(?:\/[a-z-]+)?)$/.test(value)) return false;
      } else if (!['type', 'title', 'length', 'xml:lang', 'term', 'label', 'thr:count'].includes(key) ||
                 /[?&%]|https?:/i.test(value)) return false;
    }
    if (name === 'feed' && attributes.xmlns !== atom) return false;
    if (name === 'link' && !attributes.href) return false;
    const rest = tag.slice(position).trim();
    if (!rest) stack.push(name);
    else if (rest !== '/' || name === 'feed' || name === 'entry') return false;
  }
  return hasTitle && !stack.length;
}

// Accept only the small, baseline JPEG format produced by showcase. Reject
// EXIF, comments, extra images, trailing bytes and full-size reading pages.
function thumbnail(bytes) {
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8 ||
      bytes.at(-2) !== 0xff || bytes.at(-1) !== 0xd9) return false;
  const word = n => bytes[n] * 256 + bytes[n + 1];
  let frame = false;
  for (let i = 2; i + 4 < bytes.length;) {
    const marker = bytes[i + 1], length = word(i + 2);
    if (bytes[i] !== 0xff || length < 2 || i + length + 2 >= bytes.length) return false;
    if (marker === 0xe0 && i === 2) {
      if (length !== 16 || word(i + 4) !== 0x4a46 || word(i + 6) !== 0x4946) return false;
    } else if (marker === 0xc0) {
      if (frame || length < 11 || !word(i + 5) || word(i + 5) > 800 ||
          !word(i + 7) || word(i + 7) > 480) return false;
      frame = true;
    } else if (marker === 0xda && frame) {
      let start = i + 2 + length;
      if (start >= bytes.length - 2) return false;
      while ((start = bytes.indexOf(0xff, start)) < bytes.length - 2) {
        if (start < 0 || bytes[start + 1] !== 0) return false;
        start += 2;
      }
      return true;
    } else if (marker !== 0xdb && marker !== 0xc4) return false;
    i += length + 2;
  }
  return false;
}

export function approvedBody(data, cover, origin, originKey, inspect) {
  if (!data?.byteLength || data.byteLength > limit) return false;
  const bytes = new Uint8Array(data);
  if (cover) return thumbnail(bytes);
  try { return sharedFeed(bytes, origin, originKey, inspect); } catch { return false; }
}

export function eligible(response, showcase, expectedType) {
  const h = response.headers;
  if (!response.body || response.status !== 200 || h.has('Set-Cookie') || h.has('Location') ||
      h.has('Content-Range') || h.has('WWW-Authenticate') || h.has('Authorization') ||
      ![null, 'identity'].includes(h.get('Content-Encoding')) ||
      ![null, 'accept-encoding'].includes(h.get('Vary')?.toLowerCase() ?? null)) return false;
  const length = h.get('Content-Length');
  if (length !== null && (!/^[1-9]\d{0,6}$/.test(length) || Number(length) > limit)) return false;
  if (showcase) return length !== null && h.get('Content-Type')?.toLowerCase() === expectedType;
  return ['application/atom+xml', 'application/xml', 'text/xml']
    .includes(h.get('Content-Type')?.split(';')[0].trim().toLowerCase());
}

export async function readBounded(response) {
  const reader = response.body.getReader();
  const parts = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      reader.cancel().catch(() => {});
      return null;
    }
    parts.push(value);
  }
  const declared = response.headers.get('Content-Length');
  return declared && Number(declared) !== size ? null : new Blob(parts).arrayBuffer();
}

async function storeFor(kv, origin, hash, ttl, type) {
  const key = namespace + ':' + hash;
  if (kv) {
    return {
      async read() {
        const { value, metadata } = await kv.getWithMetadata(key, { type: 'arrayBuffer', cacheTtl: 30 });
        return metadata?.expires > Date.now() ? value : null;
      },
      write: value => kv.put(key, value, {
        expirationTtl: ttl, metadata: { expires: Date.now() + ttl * 1000 },
      }),
      remove: () => kv.delete(key),
    };
  }
  const store = await caches.open(namespace);
  const request = new Request(origin + '/.internal/' + namespace + '/' + hash);
  return {
    async read() {
      const result = await store.match(request);
      if (!result) return null;
      if (Number(result.headers.get('X-Expires')) > Date.now() &&
          Number(result.headers.get('Content-Length')) <= limit) return result.arrayBuffer();
      await result.body?.cancel();
      return null;
    },
    write: value => store.put(request, new Response(value, { headers: {
      'Content-Type': type, 'Cache-Control': 'public, max-age=' + ttl,
      'X-Expires': String(Date.now() + ttl * 1000),
    } })),
    remove: () => store.delete(request),
  };
}

export const catalogOrigin = env =>
  (env.MANJIAN_OPDS_ORIGIN || 'https://muse-oci.threeyang.top').replace(/\/+$/, '');
export const publicOrigin = env =>
  (env.MANJIAN_OPDS_PUBLIC_ORIGIN || 'https://manjian-account.threeyang9.workers.dev').replace(/\/+$/, '');
export const digest = data => createHash('sha256').update(data).digest('hex');
export const sharedScope = digest('opds-showcase/shared-v1');
export const canonicalRoute = url => url.pathname + (url.searchParams.size ? '?' + url.searchParams : '');

// A new origin, mode or administrative version must never open old storage.
export function mirrorName(env) {
  const version = env.MANJIAN_OPDS_CACHE_VERSION ?? '1';
  if (env.MANJIAN_OPDS_CACHE !== '1' || env.MANJIAN_OPDS_MIRROR !== '1' ||
      !env.MANJIAN_OPDS_MIRROR_DB || !env.MANJIAN_OPDS_ORIGIN_KEY ||
      !/^[a-zA-Z0-9_-]{1,64}$/.test(version)) return null;
  return 'opds-mirror-v1:' + digest(JSON.stringify([
    publicOrigin(env), catalogOrigin(env), env.MANJIAN_OPDS_SHOWCASE === '1', version,
  ]));
}

async function mirrorStore(db, route, refresh) {
  const item = await db.lookup(route, refresh);
  if (!item || item.gone) return item;
  return {
    read: () => item.data,
    write: data => db.save(route, item.generation, data),
    remove: status => [404, 410].includes(status) && db.missing(route, item.generation),
  };
}

// Called only after rate limiting, a live session check and origin configuration
// checks. The shared loader must not forward user identity or request headers.
export async function catalogFetch(request, env, url, originBase, showcase, load) {
  const version = env.MANJIAN_OPDS_CACHE_VERSION ?? '1';
  const directives = request.headers.get('Cache-Control') ?? '';
  const bypass = () => load(false).then(response => ({ response, diagnostics: {} }));
  if (env.MANJIAN_OPDS_CACHE !== '1' || request.method !== 'GET' || !approvedPath(url) ||
      !/^[a-zA-Z0-9_-]{1,64}$/.test(version) || /\bno-store\b/i.test(directives) ||
      ['Range', 'If-Match', 'If-None-Match', 'If-Modified-Since', 'If-Unmodified-Since', 'If-Range']
        .some(name => request.headers.has(name))) return bypass();
  const refresh = /\bno-cache\b|\bmax-age\s*=\s*0\b/i.test(directives);
  const kv = env.MANJIAN_OPDS_CACHE_KV;
  const mirror = mirrorName(env);
  const cover = url.pathname === '/v1/opds/cover';
  const valid = data => approvedBody(data, cover, url.origin, env.MANJIAN_OPDS_ORIGIN_KEY);
  const type = cover ? 'image/jpeg' : 'application/atom+xml; charset=utf-8';
  const hash = createHash('sha256').update(JSON.stringify([
    url.origin, originBase, showcase, version, url.pathname, url.searchParams.toString(),
  ])).digest('hex');
  const result = (response, state) => ({ response, diagnostics: {
    'X-Manjian-OPDS-Cache': state,
    'X-Manjian-OPDS-Cache-Backend': mirror ? 'DurableObject' : kv ? 'KV' : 'CacheAPI',
  } });
  let store;
  try {
    if (mirror) {
      if (url.origin !== publicOrigin(env)) return bypass();
      store = await mirrorStore(env.MANJIAN_OPDS_MIRROR_DB.getByName(mirror), canonicalRoute(url), refresh);
      if (!store) return bypass();
      if (store.gone) return result(new Response(null, { status: 404 }), 'BYPASS');
    } else {
      store = await storeFor(kv, url.origin, hash, cover ? 86400 : 300, type);
    }
    if (!refresh) {
      const bytes = await store.read();
      if (valid(bytes)) {
        return result(new Response(bytes, { headers: {
          'Content-Type': type, 'Content-Length': String(bytes.byteLength),
        } }), 'HIT');
      }
    }
  } catch { /* An unavailable cache must not block an authenticated origin read. */ }

  const response = await load(true);
  if (!store) return result(response, 'BYPASS');
  async function reject() {
    if (refresh && [200, 403, 404, 410].includes(response.status)) {
      try { await store.remove(response.status); } catch { /* Best effort invalidation. */ }
    }
    return result(response, 'BYPASS');
  }
  if (!eligible(response, showcase, type)) return reject();
  // Bound validation even on an older, chunked feed. The original stream stays
  // available if the response is not safe to share or the cache write fails.
  try {
    const bytes = await readBounded(response.clone());
    if (!valid(bytes)) return reject();
    if (await store.write(bytes) === false) return result(response, 'BYPASS');
    return result(response, refresh ? 'REFRESH' : 'MISS');
  } catch { return result(response, 'BYPASS'); }
}
