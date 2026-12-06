// The reading subset of Venera's public source API.
const webSettings = Object.create(null);
class ComicSource {
  static sources = Object.create(null);
  #data = new Map();
  loadSetting(key) { return webSettings[key] ?? this.settings?.[key]?.default; }
  loadData(key) { return this.#data.get(key) ?? null; }
  saveData(key, value) { this.#data.set(key, value); }
  deleteData(key) { this.#data.delete(key); }
  get isLogged() { return false; }
  translate(text) { return this.translation?.[APP.locale]?.[text] ?? text; }
}
class Comic { constructor(fields) { Object.assign(this, fields); } }
class ComicDetails extends Comic {}
class ImageLoadingConfig extends Comic {}
const APP = { locale: 'zh_CN' };
const Network = {
  sendRequest(method, url, headers, data) {
    return sendMessage('request', JSON.stringify({method, url, headers, data}));
  },
  get(url, headers) { return this.sendRequest('GET', url, headers); },
  post(url, headers, data) { return this.sendRequest('POST', url, headers, data); }
};
// Request group attribution in the same MangaDex feed response as the chapters.
const webCredits = new Map();
let webMangaLanguage;
async function fetch(url, init = {}) {
  const feed = /^https:\/\/api\.mangadex\.org\/manga\/[a-f0-9-]+\/feed(?:\?|$)/i.test(url);
  if (feed && !url.includes('scanlation_group')) url += (url.includes('?') ? '&' : '?') + 'includes[]=scanlation_group';
  const r = await Network.sendRequest(init.method ?? 'GET', url, init.headers, init.body);
  return {status: r.status, ok: r.status >= 200 && r.status < 300,
    text: async () => r.body, json: async () => {
      const result = JSON.parse(r.body);
      const work = result?.data;
      if (work?.type === 'manga' && typeof work.attributes?.originalLanguage === 'string' &&
          /^https:\/\/api\.mangadex\.org\/manga\/[a-f0-9-]+(?:\?|$)/i.test(url)) {
        webMangaLanguage = {id: work.id, language: work.attributes.originalLanguage};
      }
      if (feed) for (const row of result.data ?? []) {
        const names = (row.relationships ?? []).filter(item => item.type === 'scanlation_group')
          .map(item => item.attributes?.name).filter(Boolean);
        if (names.length) webCredits.set(row.id, names.join(' / '));
      }
      return result;
    }};
}
function dom(action, node, value) {
  return sendMessage('dom', JSON.stringify({action, node, value}));
}
class HtmlElement {
  constructor(id) { this.idInDocument = id; }
  get text() { return dom('text', this.idInDocument); }
  get attributes() { return dom('attributes', this.idInDocument); }
  get innerHtml() { return dom('innerHtml', this.idInDocument); }
  get children() { return dom('children', this.idInDocument).map(id => new HtmlElement(id)); }
  querySelector(css) {
    const id = dom('first', this.idInDocument, css);
    return id == null ? null : new HtmlElement(id);
  }
  querySelectorAll(css) {
    return dom('all', this.idInDocument, css).map(id => new HtmlElement(id));
  }
}
class HtmlDocument extends HtmlElement {
  constructor(html) { super(dom('parse', null, html)); }
  dispose() { dom('dispose', this.idInDocument); }
}
function webEntries(value) {
  return value instanceof Map ? value.entries() : Object.entries(value ?? {});
}
async function webCall(source, method, args) {
  switch (method) {
    case 'describe':
      if (!source.key || !source.name || !(source.search?.load || source.search?.loadNext) ||
          !source.comic?.loadInfo || !source.comic?.loadEp)
        throw Error('此书源需要提供搜索、作品详情和章节阅读接口。');
      if (typeof source.key !== 'string' || typeof source.name !== 'string') throw Error('书源名称或标识无效。');
      return {key: source.key, name: source.name, version: String(source.version ?? ''),
        settings: Object.entries(source.settings ?? {}).filter(([_, v]) => v.type === 'select' && Array.isArray(v.options))
          .map(([key,v]) => ({key, title: String(v.title ?? key), defaultValue: v.default,
            options: v.options.filter(o => typeof o?.value === 'string').map(o => ({value: o.value, label: String(o.text ?? o.value)}))}))
          .filter(item => item.options.length)};
    case 'settings':
      for (const key of Object.keys(webSettings)) delete webSettings[key];
      for (const [key, value] of Object.entries(args[0] ?? {})) {
        if (source.settings?.[key]?.options?.some(o => o.value === value)) webSettings[key] = value;
      }
      return null;
    case 'init':
      await source.init?.(); return null;
    case 'search': {
      const options = (source.search.optionList ?? []).map(item => {
        if (item.type === 'multi-select') return typeof item.default === 'string' ? item.default : JSON.stringify(item.default ?? []);
        if (item.type === 'dropdown') return item.default ?? null;
        return item.default ?? String(item.options?.[0] ?? '').split('-')[0];
      });
      const [query, page, cursor] = args;
      const result = source.search.load ? await source.search.load(query, options, page)
        : await source.search.loadNext(query, options, cursor ?? null);
      const next = source.search.load ? null : result.next ?? null;
      return {more: source.search.load ? page < result.maxPage : next != null, next,
        comics: result.comics.filter(c => c.id != null && c.title).map(c => ({
          id: String(c.id), title: String(c.title), subtitle: String(c.subtitle ?? c.subTitle ?? ''),
          ...(typeof c.catalogNote === 'string' && c.catalogNote ? {catalogNote: c.catalogNote} : {}),
          ...(typeof c.cover === 'string' && c.cover.startsWith('https://') ? {cover: c.cover} : {})}))};
    }
    case 'details': {
      webCredits.clear();
      webMangaLanguage = null;
      const d = await source.comic.loadInfo(args[0]);
      const chapters = [];
      if (d.chapters == null) chapters.push({id: null, title: '开始阅读', group: ''});
      for (const [key, value] of webEntries(d.chapters)) {
        if (typeof value === 'string') chapters.push({id: String(key), title: value, group: ''});
        else for (const [id, title] of webEntries(value))
          chapters.push({id: String(id), title: String(title), group: String(key)});
      }
      for (const chapter of chapters) if (webCredits.has(chapter.id)) chapter.credit = webCredits.get(chapter.id);
      const originalLanguage = d.originalLanguage ??
        (webMangaLanguage?.id === args[0] ? webMangaLanguage.language : null);
      return {title: String(d.title ?? ''), description: String(d.description ?? ''),
        originalLanguage: typeof originalLanguage === 'string' ? originalLanguage : null, chapters};
    }
    case 'chapter': {
      const result = await source.comic.loadEp(...args);
      if (!Array.isArray(result.images) || !result.images.length || result.images.length > 20000 ||
          result.images.some(id => typeof id !== 'string' || !id.length))
        throw Error('这话没有可读取的页面，或页数超过上限。');
      return result.images;
    }
    case 'image': {
      const [url, comic, chapter] = args;
      const c = await source.comic.onImageLoad?.(url, comic, chapter) ?? {};
      if (c.modifyImage || c.onResponse || (c.method && c.method.toUpperCase() !== 'GET'))
        throw Error('此书源需要尚未支持的图片处理接口。');
      return {url: c.url ?? url, headers: c.headers ?? {}};
    }
  }
}
