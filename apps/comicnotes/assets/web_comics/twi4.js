// Venera-compatible HTML source for Seikaisha's public ツイ４ comics.
class Twi4 extends ComicSource {
  name = 'ツイ４（星海社）';
  key = 'seikaisha_twi4';
  version = '1.1.0';
  minAppVersion = '1.0.0';
  origin = 'https://sai-zen-sen.jp';

  async document(path) {
    const response = await Network.get(this.origin + path);
    if (response.status !== 200) throw Error('ツイ４ HTTP ' + response.status);
    return new HtmlDocument(response.body);
  }

  search = {
    load: async keyword => {
      if (!this.works) {
        const doc = await this.document('/comics/twi4/');
        const works = new Map();
        for (const link of doc.querySelectorAll('figure a[href][title]')) {
          const {href, title} = link.attributes;
          const id = href.match(/^\/comics\/twi4\/([\w-]+)\/$/)?.[1];
          if (!id || !title.trim()) continue;
          const src = link.querySelector('img')?.attributes.src;
          const cover = src?.startsWith('/comics/twi4/') ? this.origin + src : null;
          works.set(id, {id, title: title.trim(), cover});
        }
        this.works = [...works.values()];
      }
      return {comics: this.works.filter(work => work.title.includes(keyword.trim())), maxPage: 1};
    }
  };

  comic = {
    loadInfo: async id => {
      const doc = await this.document('/comics/twi4/' + encodeURIComponent(id) + '/');
      const chapters = new Map();
      for (const link of doc.querySelectorAll('#backnumbers li a[href]').reverse()) {
        const episode = link.attributes.href.match(/\/(\d+)\.html$/)?.[1];
        if (episode) chapters.set(episode, link.text.trim());
      }
      return {
        title: doc.querySelector('meta[property="og:title"]')?.attributes.content ?? id,
        description: doc.querySelector('meta[property="og:description"]')?.attributes.content ?? '',
        chapters
      };
    },
    loadEp: async (id, episode) => {
      const doc = await this.document('/comics/twi4/' + encodeURIComponent(id) + '/' + encodeURIComponent(episode) + '.html');
      const images = doc.querySelectorAll('article.comic .section-body img')
        .map(img => img.attributes.src)
        .filter(src => typeof src === 'string' && src.startsWith('/comics/twi4/'))
        .map(path => this.origin + path);
      if (!images.length) throw Error('本话当前未在网站公开。');
      return {images};
    }
  };
}
