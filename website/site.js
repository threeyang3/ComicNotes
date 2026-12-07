document.documentElement.classList.add('js');

const navToggle = document.querySelector('.nav-toggle');
const siteNav = document.querySelector('#site-nav');
if (navToggle && siteNav) {
  navToggle.hidden = false;
  const closeMenu = () => {
    navToggle.setAttribute('aria-expanded', 'false');
    siteNav.classList.remove('is-open');
  };
  navToggle.addEventListener('click', () => {
    const expanded = navToggle.getAttribute('aria-expanded') !== 'true';
    navToggle.setAttribute('aria-expanded', String(expanded));
    siteNav.classList.toggle('is-open', expanded);
  });
  siteNav.querySelectorAll('a').forEach(a => a.addEventListener('click', closeMenu));
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && navToggle.getAttribute('aria-expanded') === 'true') {
      closeMenu(); navToggle.focus();
    }
  });
}

const tabs = [...document.querySelectorAll('.preview-tabs [role="tab"]')];
function activateTab(tab, focus = false) {
  tabs.forEach(item => {
    const selected = item === tab;
    item.setAttribute('aria-selected', String(selected));
    item.tabIndex = selected ? 0 : -1;
    const panel = document.getElementById(item.getAttribute('aria-controls'));
    if (panel) panel.hidden = !selected;
  });
  if (focus) tab.focus();
}
tabs.forEach((tab, index) => {
  tab.addEventListener('click', () => activateTab(tab));
  tab.addEventListener('keydown', e => {
    let next;
    if (e.key === 'ArrowRight') next = (index + 1) % tabs.length;
    if (e.key === 'ArrowLeft') next = (index - 1 + tabs.length) % tabs.length;
    if (e.key === 'Home') next = 0;
    if (e.key === 'End') next = tabs.length - 1;
    if (next !== undefined) { e.preventDefault(); activateTab(tabs[next], true); }
  });
});

const filters = [...document.querySelectorAll('[data-filter]')];
const detailItems = [...document.querySelectorAll('[data-category]')];
filters.forEach(button => button.addEventListener('click', () => {
  const category = button.dataset.filter;
  filters.forEach(item => item.setAttribute('aria-pressed', String(item === button)));
  let count = 0;
  detailItems.forEach(item => {
    item.hidden = category !== 'all' && item.dataset.category !== category;
    if (!item.hidden) count++;
  });
  const status = document.getElementById('filter-status');
  if (status) status.textContent = `${button.textContent}：显示 ${count} 项细节`;
}));

const guideSearch = document.querySelector('#guide-search');
if (guideSearch) {
  guideSearch.addEventListener('input', () => {
    const query = guideSearch.value.trim().toLocaleLowerCase();
    const entries = [...document.querySelectorAll('[data-guide-entry]')];
    let count = 0;
    entries.forEach(entry => {
      entry.hidden = !entry.textContent.toLocaleLowerCase().includes(query);
      if (!entry.hidden) count++;
    });
    const status = document.querySelector('#guide-search-status');
    if (status) status.textContent = query ? `找到 ${count} 篇相关指南` : '按主题、关键词查找指南';
  });
}

// Accessible image lightbox for .screenshot-link elements
const shotLinks = [...document.querySelectorAll('a.screenshot-link')];
if (shotLinks.length) {
  const dialog = document.createElement('dialog');
  dialog.className = 'lightbox';
  dialog.setAttribute('aria-label', '原图预览');
  dialog.innerHTML = `
    <div class="lightbox-inner">
      <div class="lightbox-bar">
        <span class="lightbox-caption"></span>
        <div class="lightbox-actions">
          <a class="lightbox-raw" target="_blank" rel="noopener noreferrer">新标签打开原图 ↗</a>
          <button type="button" class="lightbox-close" aria-label="关闭预览">关闭</button>
        </div>
      </div>
      <div class="lightbox-stage"><img alt=""></div>
    </div>`;
  document.body.appendChild(dialog);
  const lbImg = dialog.querySelector('img');
  const lbCaption = dialog.querySelector('.lightbox-caption');
  const lbRaw = dialog.querySelector('.lightbox-raw');
  const lbClose = dialog.querySelector('.lightbox-close');

  const closeLightbox = () => { if (dialog.open) dialog.close(); };
  lbClose.addEventListener('click', closeLightbox);
  dialog.addEventListener('click', e => {
    if (e.target === dialog) closeLightbox();
  });

  shotLinks.forEach(link => {
    link.addEventListener('click', e => {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      e.preventDefault();
      const img = link.querySelector('img');
      lbImg.src = link.href;
      lbImg.alt = img?.alt ?? '';
      lbCaption.textContent = img?.alt?.replace(/^放大查看/, '') ?? '应用界面实拍';
      lbRaw.href = link.href;
      dialog.showModal();
    });
  });
}
