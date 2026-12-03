// Project the reading links and cards published in the current homepage.
(() => {
  if (document.readyState === 'loading') return null;
  const baozi = !!document.querySelector('.catalog-head');
  const heads = document.querySelectorAll(baozi ? '.catalog-head' : '.index-all-icon');
  if (!heads.length) return null;
  const clean = value => (value || '').replace(/\s+/g, ' ').trim();
  const text = node => clean(node?.textContent);
  const link = a => a && ({label: text(a), url: a.href});
  const nav = Array.from(document.querySelectorAll(baozi ? '.pure-menu-item>a' : '.log-txt>a'))
    .filter(a => !['/download','/app_gb'].includes(a.pathname)).map(link);
  const input = document.querySelector(baozi ? 'form[action] input[name=q]' : 'input[url]');
  const action = input && (baozi ? input.form?.action : input.getAttribute('url'));
  const search = action ? new URL(action, document.baseURI) : null;
  if (search && input.hasAttribute('q_type')) {
    search.searchParams.set('q_type', input.getAttribute('q_type'));
  }
  const sections = [];
  for (const head of heads) {
    const title = text(head.querySelector('h2,h4'));
    const body = head.nextElementSibling;
    if (!title || !body) continue;
    const more = link(head.querySelector('a[href]'));
    const panes = Array.from(body.querySelectorAll('.tab-pane[id]'));
    const groups = panes.length ? panes.map(pane => {
      const nav = pane.closest('.col-6')?.querySelector('.comicRank-title');
      const period = text(nav?.querySelector('span'));
      const channel = text(Array.from(nav?.querySelectorAll('a') || []).find(a => a.hash === '#' + pane.id));
      return [pane, [title,period,channel].filter(Boolean).join(' · ')];
    }) : [[body,title]];
    for (const [group,label] of groups) {
      const items = [], seen = new Map();
      for (const a of group.querySelectorAll(baozi ? 'a.comics-card__poster' : 'a[href*="/comic/"]')) {
        const cell = baozi ? a.closest('.comics-card') : a;
        if (!cell) continue;
        const img = cell.querySelector('amp-img:not([placeholder]),img');
        const cover = img?.getAttribute('data-src') || img?.getAttribute('src');
        const name = baozi ? clean(a.title) || text(cell.querySelector('h3')) :
          text(a.querySelector('.edit-txt')) || clean(a.title) || text(a);
        // Ranking lists sometimes publish the image and label in separate anchors.
        let card = seen.get(a.href);
        if (!card) {
          card = {url:a.href}; seen.set(a.href,card); items.push(card);
        }
        if (name && !card.title) card.title = name;
        if (cover && !card.cover) card.cover = cover;
        if (baozi) {
          card.update = text(cell.querySelector('.comics-card__info small'));
          card.tags = Array.from(a.querySelectorAll('.tabs .tab')).map(text).join(' · ');
        }
      }
      if (items.some(c => c.title)) sections.push({title:label,more,items:items.filter(c => c.title)});
    }
  }
  return sections.length ? JSON.stringify({url:location.href, nav, sections, search:search?.href,
    hint:input?.placeholder, param:input?.name || 'q'}) : null;
})()
