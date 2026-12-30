// Optional input adapter for users' existing class-based scripts. No provider
// implementation, remote registry, site-specific patches or persistent state.
const HtmlElement = Manjian.NodeView;
const HtmlDocument = Manjian.Page;
Object.defineProperty(HtmlElement.prototype, 'idInDocument', {
  get() { return this.handle; }
});
// Capture the UI language of the current call without changing a script's
// persisted chapter/translation preferences.
const APP = Object.freeze({get locale() { return sendMessage('appLocale', '{}'); }});
class Comic {
  constructor(properties) { Object.assign(this, properties); }
}
class ComicDetails extends Comic {}
class ImageLoadingConfig extends Comic {}
class ComicSource {
  static sources = Object.create(null);
  #values = new Map();
  get isLogged() { return false; }
  loadData(id) { return this.#values.get(id) ?? null; }
  saveData(id, value) { this.#values.set(id, value); }
  deleteData(id) { this.#values.delete(id); }
  loadSetting(id) { return Manjian.setting(id) ?? this.settings?.[id]?.default; }
  translate(message) { return this.translation?.[APP.locale]?.[message] ?? message; }
}
const Network = {
  sendRequest: (method, url, headers, body) => Manjian.request(url, {method, headers, body}),
  get: (url, headers) => Manjian.request(url, {headers}),
  post: (url, headers, body) => Manjian.request(url, {method: 'POST', headers, body})
};
async function fetch(address, options) {
  const {body, status} = await Manjian.request(address, options);
  return {status, ok: status >= 200 && status < 300, json: async () => JSON.parse(body), text: async () => body};
}

function registerClassSource(instance) {
  const {key, name, version, search, comic} = instance;
  const paged = typeof search?.load === 'function';
  if ((!paged && typeof search?.loadNext !== 'function') ||
      typeof comic?.loadInfo !== 'function' || typeof comic?.loadEp !== 'function') {
    throw Error('旧版书源缺少必要的阅读接口。');
  }
  ComicSource.sources[key] = instance;
  const settings = Object.create(null);
  for (const [id, input] of Object.entries(instance.settings ?? {})) {
    if (input?.type !== 'select' || !Array.isArray(input.options)) continue;
    settings[id] = {
      title: input.title, default: input.default,
      options: input.options.map(option => ({value: option?.value, label: option?.text}))
    };
  }
  function defaultFilter(filter) {
    const initial = filter.default;
    switch (filter.type) {
      case 'multi-select': return typeof initial === 'string' ? initial : JSON.stringify(initial ?? []);
      case 'dropdown': return initial ?? null;
      default: return initial ?? String(filter.options?.[0] ?? '').split('-', 1)[0];
    }
  }
  function rows(value) {
    return value instanceof Map ? value : Object.entries(value);
  }
  function* flatten(list) {
    if (list == null) {
      yield {id: null, title: APP.locale === 'ja_JP' ? '読み始める' : '开始阅读'};
      return;
    }
    for (const [label, value] of rows(list)) {
      if (typeof value === 'string') yield {id: label, title: value};
      else for (const [id, title] of rows(value)) yield {id, title, group: label};
    }
  }
  Manjian.register({
    key, name, version, settings,
    init: () => instance.init?.(),
    async search({query, page, cursor}) {
      const filters = (search.optionList ?? []).map(defaultFilter);
      const result = paged
        ? await search.load(query, filters, page)
        : await search.loadNext(query, filters, cursor);
      const comics = result.comics.map(book => ({
        id: book.id, title: book.title, subtitle: book.subtitle ?? book.subTitle,
        cover: book.cover, catalogNote: book.catalogNote
      }));
      return paged ? {comics, more: page < result.maxPage} : {comics, next: result.next};
    },
    async details(id) {
      const info = await comic.loadInfo(id);
      return {title: info.title, description: info.description, originalLanguage: info.originalLanguage,
        chapters: Array.from(flatten(info.chapters))};
    },
    async chapter(...ids) { return (await comic.loadEp(...ids)).images; },
    async image(...args) {
      const request = await comic.onImageLoad?.(...args);
      if (request?.modifyImage || request?.onResponse || (request?.method ?? 'GET').toUpperCase() !== 'GET') {
        throw Error('不支持该书源的图片处理方式。');
      }
      return request;
    }
  });
}
