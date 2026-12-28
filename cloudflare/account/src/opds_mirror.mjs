import { DurableObject } from 'cloudflare:workers';
import {
  approvedBody, approvedPath, canonicalRoute, catalogOrigin, digest, eligible,
  mirrorName, publicOrigin, readBounded, sharedScope,
} from './opds_cache.mjs';

const root = '/v1/opds/catalog';
const minute = 60_000;
const hour = 60 * minute;
const batch = 8;
const chunk = 256 * 1024;
const browse = 1, series = 2, volume = 3;
const maxCoverFolders = 5, maxCoverDepth = 2;
const natural = new Intl.Collator('zh', { numeric: true, sensitivity: 'base' });
const folderRoute = path => '/v1/opds/browse?' + new URLSearchParams({ path });

// Read the stored Atom as well as the index. A direct book may have an
// acquisition link without an image, in which case it has no items row.
function coverCandidates(data, folder, env) {
  const directories = [], books = [];
  let directoriesOnly = true;
  const inspectEntry = (links, xml) => {
    const targets = links.filter(u => ['/v1/opds/browse', '/v1/opds/file'].includes(u.pathname));
    const directory = targets.length === 1 && targets[0].pathname === '/v1/opds/browse';
    if (!directory) directoriesOnly = false;
    if (targets.length !== 1) return;
    const path = targets[0].searchParams.get('path');
    if (!path.includes('/') || path.slice(0, path.lastIndexOf('/')) !== folder) return;
    const image = links.find(u => u.pathname === '/v1/opds/cover' &&
      u.searchParams.get(directory ? 'series' : 'path') === path);
    const row = { path, stamp: digest(xml), image: image && canonicalRoute(image) };
    (directory ? directories : books).push(row);
  };
  if (!approvedBody(data, false, publicOrigin(env), env.MANJIAN_OPDS_ORIGIN_KEY, inspectEntry)) return null;
  const order = (a, b) => natural.compare(a.path, b.path);
  return { directoriesOnly, directories: directories.sort(order), books: books.sort(order) };
}

// A directory owns its immediate children. No external URLs, file downloads,
// headers, client-provided arbitrary paths or page images enter the work list.
function inspect(data, item, env) {
  const origin = publicOrigin(env);
  const cover = item.kind >= series;
  const children = new Map();
  const parent = new URL(item.route, origin).searchParams.get('path');
  const accept = (links, xml) => {
    const stamp = digest(xml);
    for (const url of links) {
      const directory = url.pathname === '/v1/opds/browse';
      if (!directory && (url.pathname !== '/v1/opds/cover' || env.MANJIAN_OPDS_SHOWCASE !== '1')) continue;
      const path = url.searchParams.get('path') ?? url.searchParams.get('series');
      if (parent && !path.startsWith(parent + '/')) continue;
      const kind = directory ? browse : url.searchParams.has('series') ? series : volume;
      children.set(canonicalRoute(url), { kind, stamp });
    }
  };
  if (!approvedBody(data, cover, origin, env.MANJIAN_OPDS_ORIGIN_KEY, accept)) return null;
  // OpenList generates a fresh feed timestamp on each response. Only ignore
  // that timestamp. Entry timestamps, file lengths, artwork and metadata matter.
  let signature;
  if (cover) {
    signature = digest(new Uint8Array(data));
  } else {
    const xml = new TextDecoder().decode(data);
    const split = xml.indexOf('<entry');
    const head = split < 0 ? xml : xml.slice(0, split);
    signature = digest(head.replace(/<updated>[^<]*<\/updated>/, '') + (split < 0 ? '' : xml.slice(split)));
  }
  return { signature, children };
}

export class OpdsMirror extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS items (
        route TEXT PRIMARY KEY, parent TEXT REFERENCES items(route) ON DELETE CASCADE,
        kind INTEGER NOT NULL, stamp TEXT NOT NULL, generation TEXT NOT NULL,
        signature TEXT, due INTEGER NOT NULL DEFAULT 0
      );
      CREATE INDEX IF NOT EXISTS children ON items(parent);
      CREATE INDEX IF NOT EXISTS queue ON items(kind, due);
      CREATE TABLE IF NOT EXISTS parts (
        route TEXT NOT NULL REFERENCES items(route) ON DELETE CASCADE,
        seq INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY(route, seq)
      );
      CREATE TABLE IF NOT EXISTS retired (id TEXT PRIMARY KEY, removed INTEGER NOT NULL);
    `);
    this.sql.exec('INSERT OR IGNORE INTO items(route,kind,stamp,generation) VALUES(?,0,?,?)',
      root, 'catalog', crypto.randomUUID());
  }

  // A pending alarm from an old deployment must not use the new origin or
  // credentials to populate a retired object.
  #active() {
    const name = mirrorName(this.env);
    return name && this.env.MANJIAN_OPDS_MIRROR_DB.idFromName(name).toString() === this.ctx.id.toString();
  }

  #item(route) {
    return this.sql.exec('SELECT * FROM items WHERE route=?', route).toArray()[0];
  }

  #body(item) {
    if (!item?.signature || !item.due) return;
    const parts = this.sql.exec('SELECT data FROM parts WHERE route=? ORDER BY seq', item.route).toArray();
    const bytes = new Uint8Array(parts.reduce((size, part) => size + part.data.byteLength, 0));
    let offset = 0;
    for (const part of parts) {
      bytes.set(new Uint8Array(part.data), offset);
      offset += part.data.byteLength;
    }
    return bytes.buffer;
  }

  #descendantCover(item) {
    const origin = publicOrigin(this.env);
    const path = new URL(item.route, origin).searchParams.get('series');
    const parent = path.includes('/') ? folderRoute(path.slice(0, path.lastIndexOf('/'))) : root;
    if (parent !== item.parent) return;
    const owner = this.#item(folderRoute(path));
    if (owner?.kind !== browse || owner.parent !== item.parent || owner.stamp !== item.stamp) return;
    const pending = [{ owner, path, depth: 0 }];
    for (const current of pending) {
      const feed = this.#body(current.owner);
      if (!feed) continue;
      const refs = coverCandidates(feed, current.path, this.env);
      if (!refs || (!current.depth && !refs.directoriesOnly)) continue;
      const children = new Map(this.sql.exec('SELECT * FROM items WHERE parent=?', current.owner.route)
        .toArray().map(row => [row.route, row]));
      const read = (ref, kind) => {
        const image = children.get(ref.image);
        if (image?.kind !== kind || image.stamp !== ref.stamp) return;
        const data = this.#body(image);
        if (data && digest(new Uint8Array(data)) === image.signature && approvedBody(data, true, origin)) return data;
      };
      for (const book of refs.books) {
        const data = read(book, volume);
        if (data) return data;
      }
      if (current.depth >= maxCoverDepth) continue;
      for (const sub of refs.directories) {
        const child = children.get(folderRoute(sub.path));
        if (child?.kind !== browse || child.stamp !== sub.stamp) continue;
        const data = read(sub, series);
        if (data) return data;
        if (pending.length < maxCoverFolders && child.signature && child.due) {
          pending.push({ owner: child, path: sub.path, depth: current.depth + 1 });
        }
      }
    }
  }

  lookup(route, refresh) {
    if (!this.#active()) return null;
    const item = this.#item(route);
    if (!item) {
      const removed = this.sql.exec('SELECT 1 FROM retired WHERE id=?', digest(route)).toArray();
      return removed.length ? { gone: true } : null;
    }
    // Never persist a borrowed image. A child edit or removal takes effect
    // immediately, and refreshes still reach the origin for the real cover.
    let data = refresh ? undefined : this.#body(item);
    if (!refresh && item.kind === series && !item.signature) data = this.#descendantCover(item);
    return { generation: item.generation, data };
  }

  #retire(route) {
    // Remove the complete subtree in the same transaction as its parent
    // update. Only temporary hashes survive, preventing stale direct hits.
    const branch = this.sql.exec(`WITH RECURSIVE tree(route) AS (
      SELECT route FROM items WHERE route=? UNION ALL
      SELECT i.route FROM items i JOIN tree t ON i.parent=t.route
    ) SELECT route FROM tree`, route).toArray();
    for (const row of branch) {
      this.sql.exec('INSERT OR REPLACE INTO retired VALUES(?,?)', digest(row.route), Date.now());
    }
    this.sql.exec('DELETE FROM items WHERE route=?', route);
  }

  #reconcile(item, children) {
    for (const old of this.sql.exec('SELECT route, stamp FROM items WHERE parent=?', item.route).toArray()) {
      const current = children.get(old.route);
      if (!current) {
        this.#retire(old.route);
      } else {
        children.delete(old.route);
        if (current.stamp !== old.stamp) {
          this.sql.exec('UPDATE items SET stamp=?, generation=?, due=0 WHERE route=?',
            current.stamp, crypto.randomUUID(), old.route);
          if (current.kind >= series) this.#invalidateImage(old.route);
        }
      }
    }
    for (const [route, child] of children) {
      this.sql.exec(`INSERT OR IGNORE INTO items(route,parent,kind,stamp,generation)
        VALUES(?,?,?,?,?)`, route, item.route, child.kind, child.stamp, crypto.randomUUID());
      this.sql.exec('DELETE FROM retired WHERE id=?', digest(route));
    }
    if (item.kind === browse && item.signature) {
      const path = new URL(item.route, publicOrigin(this.env)).searchParams.get('path');
      this.#invalidateImage('/v1/opds/cover?' + new URLSearchParams({ series: path }));
    }
  }

  #invalidateImage(route) {
    this.sql.exec('DELETE FROM parts WHERE route=?', route);
    this.sql.exec('UPDATE items SET signature=NULL, generation=?, due=0 WHERE route=?', crypto.randomUUID(), route);
  }

  #commit(item, data) {
    const parsed = inspect(data, item, this.env);
    if (!parsed) return false;
    const due = Date.now() + (item.kind === browse ? hour : 7 * 24 * hour);
    this.ctx.storage.transactionSync(() => {
      if (item.signature === parsed.signature) {
        this.sql.exec('UPDATE items SET due=? WHERE route=?', due, item.route);
        return;
      }
      if (item.kind <= browse) this.#reconcile(item, parsed.children);
      this.sql.exec('DELETE FROM parts WHERE route=?', item.route);
      // The 2 MiB body limit exceeds SQLite's safe single-row payload.
      for (let offset = 0; offset < data.byteLength; offset += chunk) {
        this.sql.exec('INSERT INTO parts VALUES(?,?,?)', item.route, offset / chunk, data.slice(offset, offset + chunk));
      }
      this.sql.exec('UPDATE items SET signature=?, generation=?, due=? WHERE route=?',
        parsed.signature, crypto.randomUUID(), due, item.route);
    });
    return true;
  }

  async save(route, generation, data) {
    if (!this.#active()) return false;
    const item = this.#item(route);
    // A delayed response cannot overwrite a newer revision or restore a removal.
    if (!item || item.generation !== generation || !this.#commit(item, data)) return false;
    if (item.kind <= browse) await this.#continueSoon();
    return true;
  }

  missing(route, generation) {
    if (!this.#active() || route === root || this.#item(route)?.generation !== generation) return;
    this.ctx.storage.transactionSync(() => {
      for (const child of this.sql.exec('SELECT route FROM items WHERE parent=?', route).toArray()) {
        this.#retire(child.route);
      }
      this.sql.exec('DELETE FROM parts WHERE route=?', route);
      this.sql.exec('UPDATE items SET signature=NULL,generation=?,due=? WHERE route=?',
        crypto.randomUUID(), Date.now() + hour, route);
    });
  }

  async #continueSoon() {
    if (!this.#next() || await this.ctx.storage.getAlarm() !== null) return;
    await this.ctx.storage.setAlarm(Date.now() + minute);
  }

  #next() {
    return this.sql.exec(`SELECT * FROM items WHERE kind>0 AND due<=?
      ORDER BY kind, due, rowid LIMIT 1`, Date.now()).toArray()[0];
  }

  async #refresh(item) {
    const showcase = this.env.MANJIAN_OPDS_SHOWCASE === '1';
    const origin = catalogOrigin(this.env);
    const url = new URL(item.route, publicOrigin(this.env));
    if (!approvedPath(url) || (!showcase && item.kind >= series) ||
        !origin.startsWith('https://') || new URL(origin).origin !== origin) return false;
    const target = origin + '/manjian-opds' + (showcase ? '/showcase' : '') +
      canonicalRoute(url).slice('/v1/opds'.length);
    const type = item.kind >= series ? 'image/jpeg' : 'application/atom+xml; charset=utf-8';
    const response = await fetch(target, {
      headers: {
        'X-Manjian-Opds-Origin': this.env.MANJIAN_OPDS_ORIGIN_KEY,
        'Accept-Encoding': 'identity',
        ...(showcase ? { 'X-Manjian-Scope': sharedScope } : { Accept: 'application/atom+xml' }),
      },
      redirect: 'manual', cache: 'no-store', signal: AbortSignal.timeout(20_000),
    });
    if (!eligible(response, showcase, type)) {
      await response.body?.cancel();
      if ([404, 410].includes(response.status)) this.missing(item.route, item.generation);
      return false;
    }
    const data = await readBounded(response);
    return this.#item(item.route)?.generation === item.generation && this.#commit(item, data);
  }

  async #run(includeRoot) {
    if (this.busy || !this.#active()) return;
    this.busy = true;
    try {
      if (includeRoot) this.sql.exec('DELETE FROM retired WHERE removed<?', Date.now() - 7 * 24 * hour);
      for (let i = 0; i < batch; i++) {
        const item = i === 0 && includeRoot ? this.#item(root) : this.#next();
        if (!item) break;
        if (i) await scheduler.wait(250);
        if (this.#item(item.route)?.generation !== item.generation) continue;
        let success = false;
        try { success = await this.#refresh(item); }
        catch { /* Keep the last verified copy on origin, validation or capacity failures. */ }
        if (!success) {
          if (item.route === root) break;
          this.sql.exec('UPDATE items SET due=? WHERE route=? AND generation=?',
            Date.now() + hour, item.route, item.generation);
        }
      }
      await this.#continueSoon();
    } finally {
      this.busy = false;
    }
  }

  async sync() { await this.#run(true); }
  async alarm() { await this.#run(false); }
}
