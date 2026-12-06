// Public catalog and serialized web editions from KADOKAWA.
class ComicEssay extends ComicSource {
  name = 'コミックエッセイ劇場';
  key = 'kadokawa_comic_essay';
  version = '1.1.0';
  origin = 'https://www.comic-essay.com';

  async document(path) {
    const response = await Network.get(this.origin + path);
    if (response.status !== 200) throw Error('コミックエッセイ劇場 HTTP ' + response.status);
    return new HtmlDocument(response.body);
  }

  archiveImage(src) {
    const path = (src ?? '').replace(/^https:\/\/www\.comic-essay\.com\//, '/');
    return path.startsWith('/archives/') ? this.origin + path : null;
  }

  search = {
    load: async (keyword, options, page) => {
      const path = keyword ? '/search/keyword/' + encodeURIComponent(keyword) + '/' : '/comics/';
      const doc = await this.document(path + (page > 1 ? 'page/' + page + '/' : ''));
      const comics = [];
      for (const link of doc.querySelectorAll('a.thum-list__link, a.search-list__link')) {
        const id = link.attributes.href?.match(/^(?:https:\/\/www\.comic-essay\.com)?\/episode\/([\w-]+)\/$/)?.[1];
        if (!id) continue;
        const img = link.querySelector('img')?.attributes;
        const title = (link.querySelector('.search-list__title')?.text ?? img?.alt ?? '').trim();
        const subtitle = link.querySelector('.search-list__author, .thum-list__body--title')?.text.trim();
        if (title) {
          const status = link.querySelector('.thum-list__label--title')?.text.trim();
          const date = link.querySelector('.thum-list__body--head__date')?.text.trim();
          comics.push({id, title, subtitle, catalogNote: [status, date].filter(Boolean).join(' · '),
            cover: this.archiveImage(img?.src)});
        }
      }
      return {comics, maxPage: doc.querySelector('.pager-btn__item._next a[href]') ? page + 1 : page};
    }
  };

  comic = {
    loadInfo: async id => {
      const doc = await this.document('/episode/' + encodeURIComponent(id) + '/');
      const chapters = new Map();
      for (const link of doc.querySelectorAll('.episode-list__item--link').reverse()) {
        const match = link.attributes.href?.match(/^(?:https:\/\/www\.comic-essay\.com)?\/read\/([\w-]+)\/([\w-]+)\.html$/);
        const title = link.querySelector('.episode-list__item--title')?.text.trim();
        if (match?.[1] === id && title) chapters.set(match[2], title);
      }
      return {
        title: doc.querySelector('.episode-info__title')?.text.trim() ?? id,
        description: doc.querySelector('.episode-info__synopsis')?.text.trim() ?? '',
        chapters
      };
    },
    loadEp: async (id, episode) => {
      const doc = await this.document('/read/' + encodeURIComponent(id) + '/' + encodeURIComponent(episode) + '.html');
      const images = doc.querySelectorAll('.episode-comic__image img')
        .map(img => this.archiveImage(img.attributes.src)).filter(Boolean);
      if (!images.length) throw Error('本话当前没有公开的正文图片。');
      return {images};
    }
  };
}
