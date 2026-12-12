// One runtime per explicitly imported script. The native catalogs never load it.
const Manjian = (() => {
  let provider, metadata;
  const choices = new Map();
  const bridge = (channel, data) => sendMessage(channel, JSON.stringify(data));

  class NodeView {
    constructor(handle) { this.handle = handle; }
    read(action, value) { return bridge('dom', {node: this.handle, action, value}); }
    get text() { return this.read('text'); }
    get innerHtml() { return this.read('innerHtml'); }
    get attributes() { return this.read('attributes'); }
    get children() { return this.read('children').map(handle => new NodeView(handle)); }
    querySelectorAll(css) { return this.read('all', css).map(handle => new NodeView(handle)); }
    querySelector(css) {
      const match = this.read('first', css);
      return match == null ? null : new NodeView(match);
    }
  }
  class Page extends NodeView {
    constructor(value) { super(bridge('dom', {action: 'parse', value})); }
    dispose() { this.read('dispose'); }
  }

  function describe() {
    // Reuse the exact schema presented by the settings dialog. Reading
    // a provider's getters again can change the available choices.
    if (metadata) return metadata;
    const {key, name, version, settings = {}} = provider ?? {};
    if (![key, name].every(s => typeof s === 'string' && s.trim())) {
      throw Error('书源需要提供标识和名称。');
    }
    if (!['search', 'details', 'chapter'].every(k => typeof provider[k] === 'function')) {
      throw Error('书源缺少搜索、目录或章节接口。');
    }
    const fields = [];
    for (const [id, field] of Object.entries(settings)) {
      const labels = new Map();
      for (const item of field.options ?? []) {
        if (typeof item?.value === 'string') labels.set(item.value, String(item.label ?? item.value));
      }
      if (labels.size) fields.push({
        key: id, title: String(field.title ?? id), defaultValue: field.default,
        options: Array.from(labels, ([value, label]) => ({value, label}))
      });
    }
    metadata = {key, name, version: String(version ?? ''), settings: fields};
    return metadata;
  }

  const actions = {
    describe,
    settings(values = {}) {
      choices.clear();
      for (const field of describe().settings) {
        const value = values[field.key];
        choices.set(field.key, field.options.some(o => o.value === value) ? value : field.defaultValue);
      }
    },
    async init() { await provider.init?.(); },
    async search(query, page, cursor) {
      const result = await provider.search({query, page, cursor: cursor ?? null});
      if (!Array.isArray(result?.comics)) throw Error('书源返回的数据格式无效。');
      const comics = [];
      for (const book of result.comics) {
        if (book?.id == null || !book.title) continue;
        const row = {id: String(book.id), title: String(book.title), subtitle: String(book.subtitle ?? '')};
        if (typeof book.catalogNote === 'string') row.catalogNote = book.catalogNote;
        if (typeof book.cover === 'string' && book.cover.startsWith('https://')) row.cover = book.cover;
        comics.push(row);
      }
      const next = result.next ?? null;
      return {comics, next, more: result.more ?? (next != null)};
    },
    async details(id) {
      const work = await provider.details(id);
      if (!Array.isArray(work?.chapters)) throw Error('书源返回的数据格式无效。');
      const chapters = work.chapters.map(c => ({
        id: c.id == null ? null : String(c.id), title: String(c.title ?? ''),
        group: String(c.group ?? ''), ...(c.credit ? {credit: String(c.credit)} : {})
      }));
      return {
        chapters, title: String(work.title ?? ''), description: String(work.description ?? ''),
        originalLanguage: typeof work.originalLanguage === 'string' ? work.originalLanguage : null
      };
    },
    async chapter(book, episode) {
      const pages = await provider.chapter(book, episode);
      if (!Array.isArray(pages) || !pages.length || pages.length > 20000 ||
          !pages.every(page => typeof page === 'string' && page.length)) {
        throw Error('章节页图无效或超出阅读上限。');
      }
      return pages;
    },
    async image(page, book, episode) {
      const config = await provider.image?.(page, book, episode);
      return {url: config?.url ?? page, headers: config?.headers ?? {}};
    }
  };

  return Object.freeze({
    register(source) {
      if (provider) throw Error('一个文件只能注册一个书源。');
      provider = source;
    },
    setting(id) { return choices.has(id) ? choices.get(id) : provider?.settings?.[id]?.default; },
    request(url, {method = 'GET', headers, body} = {}) {
      return bridge('request', {url, method, headers, data: body});
    },
    Page, NodeView,
    async run(method, args) {
      if (!Object.prototype.hasOwnProperty.call(actions, method)) throw Error('无法识别书源操作。');
      return JSON.stringify((await actions[method](...args)) ?? null);
    }
  });
})();
