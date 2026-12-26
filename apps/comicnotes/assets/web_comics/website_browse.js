// Read the same public cards, chapter links and controls as the website visitor.
(() => {
  if (document.readyState === 'loading') return null;
  const text = node => (node?.textContent || '').replace(/\s+/g, ' ').trim();
  const src = image => image?.getAttribute('data-src') || image?.getAttribute('src');
  const url = location.href;
  if (location.pathname.replace(/\/$/, '') === '/search') {
    const copy = document.querySelector('#comic');
    const summary = [...document.querySelectorAll('.text-body')].find(e => /搜[尋索]結果|搜索结果/.test(text(e)));
    if (!copy && !summary) return null;
    const cards = document.querySelectorAll(copy ? '#comic .exemptComic_Item' : '.comics-card');
    const items = Array.from(cards, card => {
      const link = card.querySelector(copy ? '.exemptComicItem-txt a' : '.comics-card__poster');
      const title = text(card.querySelector(copy ? '.twoLines' : 'h3'));
      const update = text(card.querySelector(copy ? '.exemptComicItem-txt-span' : '.comics-card__info small'));
      const tags = [...card.querySelectorAll('.tabs .tab')].map(text).join(' · ');
      const author = copy ? '' : text(card.querySelector('.comics-card__info small.tags'));
      return {url:link?.href,title,update,tags,author,cover:src(card.querySelector(copy ? 'img' : 'amp-img:not([placeholder])'))};
    }).filter(c => c.url && c.title);
    if (!items.length) {
      // CopyManga's template already shows zero results and an active page 1.
      // The website sets the pagination total to /0 only after an empty response.
      const empty = copy
        ? [...copy.querySelectorAll('.page-total')].some(node => /^\/\s*0$/.test(text(node)))
        : /[（(]\s*0\s*[)）]/.test(text(summary));
      if (!empty) return null;
    }
    const controls = [...document.querySelectorAll('#comic .page-all li:not(.page-total)')]
      .filter(li => li.getClientRects().length && getComputedStyle(li).visibility !== 'hidden').map(li => ({
      id: li.classList.contains('page-all-item') ? text(li) : li.classList[0],
      active:li.classList.contains('active'), disabled:li.classList.contains('pageDisabled') || li.classList.contains('disabled')
    })).filter(p => /^(\d+|prev|next|prev-all|next-all)$/.test(p.id));
    const nav = [];
    for (const a of document.querySelectorAll('a.queryType')) {
      const match = /^setQueryType\('([a-z]*)'\)/.exec(a.getAttribute('onclick') || '');
      if (match) {
        const dest = new URL(url); dest.searchParams.set('q_type', match[1]);
        nav.push({label:text(a),url:dest.href});
      }
    }
    for (const a of document.querySelectorAll('a[href]')) {
      if (a.pathname === location.pathname && a.search && a.search !== location.search &&
          /^(?:[上下](?:一?[页頁]|一)|[0-9]+)$/.test(text(a))) nav.push({label:text(a),url:a.href});
    }
    const title = text(copy ? document.querySelector('#searchKey')?.parentElement : summary?.parentElement) || '搜索结果';
    return JSON.stringify({url,nav,controls,search:url,param:'q',sections:[{title,items}]});
  }
  const title = document.querySelector('h1.comics-detail__title, .comicParticulars-right h6, h6[title]');
  if (!title) return null;
  const copy = title.tagName === 'H6';
  const groups = [];
  const add = (node, label) => {
    const links = Array.from(node.querySelectorAll(copy ? 'a[href]' : 'a.comics-chapters__item'), a =>
      [a.href, text(a) || a.title]).filter(row => row[1]);
    if (links.length) groups.push({label,links});
  };
  if (copy) {
    for (const pane of document.querySelectorAll('.tab-pane[id]')) {
      const tab = [...(pane.closest('.table-default')?.querySelectorAll('a[href^="#"]') || [])].find(a => a.hash === '#' + pane.id || a.getAttribute('href') === '#' + pane.id);
      const category = text(tab) || pane.id.match(/(全部|話|话|卷|番外)$/)?.[1] || '';
      const edition = pane.closest('.table-default')?.previousElementSibling;
      add(pane,[edition?.tagName === 'SPAN' ? text(edition) : '',category].filter(Boolean).join(' · '));
    }
  } else {
    const containers = document.querySelectorAll('#chapter-items, #chapters_other_list');
    for (const list of containers) add(list,'');
  }
  if (!groups.length) return null;
  const metadata = copy ? [...title.closest('ul').querySelectorAll('li')].filter(li => li.querySelector('.comicParticulars-right-txt,.comicParticulars-tag')).map(text) :
    [...document.querySelectorAll('.comics-detail__author, .comics-detail__info .tab')].map(text);
  const image = document.querySelector(copy ? '.comicParticulars-left-img img' : 'amp-img[src*="/cover/"]:not([placeholder]):not([fallback])');
  return JSON.stringify({url,title:text(title),author:copy ? undefined : text(document.querySelector('.comics-detail__author')),cover:src(image) || document.querySelector('meta[property="og:image"]')?.content,metadata,description:text(document.querySelector(copy ? '.intro' : '.comics-detail__desc')),groups});
})()
