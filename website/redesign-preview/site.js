(() => {
  const header = document.querySelector('.site-header');
  const toggle = document.querySelector('#menu-toggle');
  const nav = document.querySelector('#top-nav');
  const progress = document.querySelector('#read-progress');
  if (toggle && nav) {
    toggle.addEventListener('click', () => {
      const open = toggle.getAttribute('aria-expanded') !== 'true';
      toggle.setAttribute('aria-expanded', String(open));
      nav.classList.toggle('open', open);
      toggle.setAttribute('aria-label', open ? '收起菜单' : '展开菜单');
    });
    for (const a of nav.querySelectorAll('a')) a.addEventListener('click', () => {
      toggle.setAttribute('aria-expanded','false'); nav.classList.remove('open');
    });
  }
  const tabs = [...document.querySelectorAll('[data-tab]')];
  const panels = [...document.querySelectorAll('[data-panel]')];
  function activate(name) {
    tabs.forEach(t => { const active=t.dataset.tab===name; t.classList.toggle('active',active); t.setAttribute('aria-selected',String(active)); t.tabIndex=active?0:-1; });
    panels.forEach(p => {p.hidden=p.dataset.panel!==name;});
  }
  tabs.forEach((tab,index) => {
    tab.addEventListener('click', () => activate(tab.dataset.tab));
    tab.addEventListener('keydown', e => {
      if (!['ArrowLeft','ArrowRight','Home','End'].includes(e.key)) return;
      e.preventDefault();
      let next=e.key==='Home'?0:e.key==='End'?tabs.length-1:(index+(e.key==='ArrowRight'?1:-1)+tabs.length)%tabs.length;
      activate(tabs[next].dataset.tab); tabs[next].focus();
    });
  });
  let ticking=false;
  const update=()=>{
    const distance=Math.max(1, document.documentElement.scrollHeight-innerHeight);
    progress.style.transform=`scaleX(${Math.min(1,Math.max(0,scrollY/distance))})`;
    header.classList.toggle('scrolled', scrollY>18);
    ticking=false;
  };
  addEventListener('scroll',()=>{if(!ticking){requestAnimationFrame(update);ticking=true;}},{passive:true});
  update();
})();