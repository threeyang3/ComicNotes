document.documentElement.classList.add('js');
const prefersReduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

// 1. Theme toggle (Light Precision <-> BrainToken Void-Dark)
const themeBtn = document.querySelector('#theme-toggle');
const themeMeta = document.querySelector('meta[name="theme-color"]');
const systemDarkQuery = window.matchMedia('(prefers-color-scheme: dark)');
const applyThemeUI = theme => {
  const isDark = theme === 'dark';
  document.documentElement.setAttribute('data-theme', isDark ? 'dark' : 'light');
  if (themeMeta) themeMeta.setAttribute('content', isDark ? '#000000' : '#fafbfd');
  if (themeBtn) {
    const label = themeBtn.querySelector('.theme-label');
    if (label) label.textContent = isDark ? '浅色' : '暗房';
    themeBtn.setAttribute('aria-pressed', String(isDark));
  }
};
const resolveInitialTheme = () => {
  const attr = document.documentElement.getAttribute('data-theme');
  if (attr === 'dark' || attr === 'light') return attr;
  return systemDarkQuery.matches ? 'dark' : 'light';
};
applyThemeUI(resolveInitialTheme());
systemDarkQuery.addEventListener?.('change', e => {
  try {
    const stored = localStorage.getItem('manjian-theme');
    if (stored === 'dark' || stored === 'light') return;
  } catch {}
  applyThemeUI(e.matches ? 'dark' : 'light');
});
if (themeBtn) {
  themeBtn.addEventListener('click', () => {
    const next = document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
    applyThemeUI(next);
    try { localStorage.setItem('manjian-theme', next); } catch {}
  });
}

// 2. Mobile navigation toggle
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

// 3. Hero Interactive Particle Field (Canvas) + Subtle Pointer Spotlight
const heroWrap = document.querySelector('.hero-wrap');
const heroCanvas = document.querySelector('#hero-canvas');
if (heroWrap && !prefersReduced) {
  let pointerX = -999, pointerY = -999;
  heroWrap.addEventListener('pointermove', e => {
    const rect = heroWrap.getBoundingClientRect();
    pointerX = e.clientX - rect.left;
    pointerY = e.clientY - rect.top;
    heroWrap.style.setProperty('--mx', `${((pointerX / rect.width) * 100).toFixed(1)}%`);
    heroWrap.style.setProperty('--my', `${((pointerY / rect.height) * 100).toFixed(1)}%`);
  }, { passive: true });
  heroWrap.addEventListener('pointerleave', () => { pointerX = -999; pointerY = -999; });

  if (heroCanvas && heroCanvas.getContext) {
    const ctx = heroCanvas.getContext('2d');
    let width = 0, height = 0, rafId = null, running = true;
    const count = 42;
    const particles = [];

    const resize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      width = heroWrap.clientWidth;
      height = heroWrap.clientHeight;
      heroCanvas.width = Math.max(1, Math.floor(width * dpr));
      heroCanvas.height = Math.max(1, Math.floor(height * dpr));
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      if (!particles.length) {
        for (let i = 0; i < count; i++) {
          particles.push({
            x: Math.random() * width,
            y: Math.random() * height,
            vx: (Math.random() - 0.5) * 0.34,
            vy: (Math.random() - 0.5) * 0.34,
            r: 1.3 + Math.random() * 1.5,
            hue: i % 4
          });
        }
      }
    };
    resize();
    window.addEventListener('resize', resize, { passive: true });

    const lightPalette = ['#2563eb', '#0891b2', '#059669', '#d98a14'];
    const darkPalette = ['#6192ff', '#1ec8eb', '#78ecb6', '#f2ea98'];

    const draw = () => {
      if (!running) return;
      ctx.clearRect(0, 0, width, height);
      const isDark = document.documentElement.getAttribute('data-theme') === 'dark';
      const colors = isDark ? darkPalette : lightPalette;
      const lineBase = isDark ? '127, 220, 255' : '24, 100, 171';

      for (let i = 0; i < particles.length; i++) {
        const p = particles[i];
        p.x += p.vx;
        p.y += p.vy;
        if (p.x < -20) p.x = width + 20;
        if (p.x > width + 20) p.x = -20;
        if (p.y < -20) p.y = height + 20;
        if (p.y > height + 20) p.y = -20;

        // Gentle pointer attraction/connection
        const dxm = pointerX - p.x;
        const dym = pointerY - p.y;
        const dm = Math.hypot(dxm, dym);
        if (dm < 170 && dm > 1) {
          ctx.beginPath();
          ctx.moveTo(p.x, p.y);
          ctx.lineTo(pointerX, pointerY);
          ctx.strokeStyle = `rgba(${lineBase}, ${(1 - dm / 170) * (isDark ? 0.28 : 0.16)})`;
          ctx.lineWidth = 0.8;
          ctx.stroke();
        }

        // Neighbor links
        for (let j = i + 1; j < particles.length; j++) {
          const q = particles[j];
          const d = Math.hypot(p.x - q.x, p.y - q.y);
          if (d < 135) {
            ctx.beginPath();
            ctx.moveTo(p.x, p.y);
            ctx.lineTo(q.x, q.y);
            ctx.strokeStyle = `rgba(${lineBase}, ${(1 - d / 135) * (isDark ? 0.15 : 0.09)})`;
            ctx.lineWidth = 0.7;
            ctx.stroke();
          }
        }

        // Square voxel-like particle dot
        ctx.fillStyle = colors[p.hue];
        ctx.globalAlpha = isDark ? 0.65 : 0.42;
        ctx.fillRect(p.x - p.r * 0.5, p.y - p.r * 0.5, p.r * 1.4, p.r * 1.4);
        ctx.globalAlpha = 1;
      }
      rafId = requestAnimationFrame(draw);
    };

    if ('IntersectionObserver' in window) {
      const heroObs = new IntersectionObserver(entries => {
        running = entries[0].isIntersecting;
        if (running && !rafId) rafId = requestAnimationFrame(draw);
        if (!running && rafId) { cancelAnimationFrame(rafId); rafId = null; }
      }, { threshold: 0.02 });
      heroObs.observe(heroWrap);
    } else {
      rafId = requestAnimationFrame(draw);
    }
  }
}

// 4. 2px spectrum scroll progress bar + Release Rail + Active Section Scroll Spy
const progressBar = document.querySelector('.scroll-progress-bar');
const releaseRail = document.querySelector('[data-rail]');
const railSteps = releaseRail ? [...releaseRail.querySelectorAll('[data-rail-step]')] : [];
const navLinks = [...document.querySelectorAll('.site-nav a[href^="#"]')];
const spySections = navLinks
  .map(a => ({ link: a, target: document.querySelector(a.getAttribute('href')) }))
  .filter(item => item.target);

if (progressBar || releaseRail || spySections.length) {
  let ticking = false;
  const updateScroll = () => {
    if (progressBar) {
      const max = document.documentElement.scrollHeight - window.innerHeight;
      const ratio = max > 0 ? Math.min(1, Math.max(0, window.scrollY / max)) : 0;
      progressBar.style.transform = `scaleX(${ratio})`;
    }
    if (releaseRail) {
      const rect = releaseRail.getBoundingClientRect();
      const vh = window.innerHeight;
      const prog = Math.min(1, Math.max(0, (vh * 0.92 - rect.top) / (vh * 0.56)));
      releaseRail.style.setProperty('--rail-prog', prog.toFixed(3));
      railSteps.forEach(step => {
        const threshold = Number(step.dataset.railStep || 0.2);
        step.classList.toggle('is-lit', prog >= threshold);
      });
    }
    if (spySections.length) {
      const probe = window.scrollY + 140;
      let active = null;
      for (const item of spySections) {
        if (item.target.offsetTop <= probe) active = item;
      }
      spySections.forEach(item => item.link.classList.toggle('is-current', item === active));
    }
    ticking = false;
  };
  const onScroll = () => {
    if (!ticking) {
      ticking = true;
      requestAnimationFrame(updateScroll);
    }
  };
  window.addEventListener('scroll', onScroll, { passive: true });
  window.addEventListener('resize', onScroll, { passive: true });
  updateScroll();
}

// 5. Scroll-triggered staggered reveals, laser scan-pass & telemetry counter roll-up
const revealTargets = [...document.querySelectorAll('[data-reveal]')];
const scanTargets = [...document.querySelectorAll('[data-scan]')];
const countTargets = [...document.querySelectorAll('[data-count]')];
document.querySelectorAll('[data-stagger]').forEach(group => {
  [...group.querySelectorAll('[data-reveal]')].forEach((el, idx) => {
    el.style.setProperty('--reveal-delay', `${idx * 85}ms`);
  });
});

if (!prefersReduced && 'IntersectionObserver' in window) {
  const revealObserver = new IntersectionObserver(entries => {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return;
      entry.target.classList.add('is-visible');
      revealObserver.unobserve(entry.target);
    });
  }, { threshold: 0.12, rootMargin: '0px 0px -40px 0px' });
  revealTargets.forEach(el => revealObserver.observe(el));

  const scanObserver = new IntersectionObserver(entries => {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return;
      entry.target.classList.add('is-scanned');
      scanObserver.unobserve(entry.target);
    });
  }, { threshold: 0.25 });
  scanTargets.forEach(el => scanObserver.observe(el));

  const countObserver = new IntersectionObserver(entries => {
    entries.forEach(entry => {
      if (!entry.isIntersecting) return;
      const el = entry.target;
      countObserver.unobserve(el);
      const end = Number(el.dataset.count || 0);
      const pad = Number(el.dataset.pad || 0);
      const suffix = el.dataset.suffix || '';
      const start = performance.now();
      const dur = 900;
      const step = now => {
        const t = Math.min(1, (now - start) / dur);
        const eased = 1 - Math.pow(1 - t, 3);
        const val = Math.round(end * eased);
        el.textContent = (pad ? String(val).padStart(pad, '0') : String(val)) + suffix;
        if (t < 1) requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    });
  }, { threshold: 0.4 });
  countTargets.forEach(el => countObserver.observe(el));
} else {
  revealTargets.forEach(el => el.classList.add('is-visible'));
}

// 6. 3D Magnetic Tilt + Pointer Glare on Bento & Download Cards
if (!prefersReduced) {
  document.querySelectorAll('[data-tilt]').forEach(card => {
    card.addEventListener('pointermove', e => {
      const r = card.getBoundingClientRect();
      const px = (e.clientX - r.left) / r.width;
      const py = (e.clientY - r.top) / r.height;
      const rx = (0.5 - py) * 5;
      const ry = (px - 0.5) * 5;
      card.style.setProperty('--gx', `${(px * 100).toFixed(1)}%`);
      card.style.setProperty('--gy', `${(py * 100).toFixed(1)}%`);
      card.style.transform = `perspective(900px) rotateX(${rx.toFixed(2)}deg) rotateY(${ry.toFixed(2)}deg) translateY(-2px)`;
    });
    card.addEventListener('pointerleave', () => {
      card.style.transform = '';
    });
  });
}

// 7. Live OCR translation cycle in Bento Card 03 (pauses off-screen)
const ocrOut = document.querySelector('[data-ocr-cycle]');
if (ocrOut && !prefersReduced) {
  const pairs = [
    ['葬送のフリーレン', '葬送的芙莉莲'],
    ['チ。―地球の運動について―', '地。－关于地球的运动'],
    ['薫る花は凛と咲く', '薰香花朵凛然绽放']
  ];
  const ocrIn = ocrOut.parentElement?.querySelector('.ocr-chip:first-child');
  let idx = 0;
  let ocrTimer = null;
  const tickOcr = () => {
    idx = (idx + 1) % pairs.length;
    ocrOut.style.opacity = '0.25';
    setTimeout(() => {
      if (ocrIn) ocrIn.textContent = pairs[idx][0];
      ocrOut.textContent = pairs[idx][1];
      ocrOut.style.opacity = '1';
    }, 180);
  };
  const startOcr = () => {
    if (!ocrTimer) ocrTimer = setInterval(tickOcr, 3400);
  };
  const stopOcr = () => {
    if (ocrTimer) { clearInterval(ocrTimer); ocrTimer = null; }
  };
  if ('IntersectionObserver' in window) {
    const ocrObs = new IntersectionObserver(entries => {
      if (entries[0].isIntersecting) startOcr();
      else stopOcr();
    }, { threshold: 0.1 });
    ocrObs.observe(ocrOut);
  } else {
    startOcr();
  }
}

// 8. Hero preview tabs with auto-advancing progress bar
const previewTabsWrap = document.querySelector('.preview-tabs');
if (previewTabsWrap) {
  const tabs = [...previewTabsWrap.querySelectorAll('[role="tab"]')];
  const stageWrap = document.querySelector('.hero-product');
  const dur = Number(previewTabsWrap.dataset.autoplay || 5200);
  previewTabsWrap.style.setProperty('--tab-dur', `${dur}ms`);
  let timer = null;
  let manual = prefersReduced;

  const activateHeroTab = (tab, focus = false, userInitiated = false) => {
    tabs.forEach(item => {
      const selected = item === tab;
      item.setAttribute('aria-selected', String(selected));
      item.tabIndex = selected ? 0 : -1;
      const panel = document.getElementById(item.getAttribute('aria-controls'));
      if (panel) panel.hidden = !selected;
    });
    if (focus) tab.focus();
    if (userInitiated) {
      manual = true;
      previewTabsWrap.classList.add('is-manual');
      clearTimeout(timer);
    } else if (!manual) {
      scheduleNext();
    }
  };

  const scheduleNext = () => {
    clearTimeout(timer);
    if (manual) return;
    timer = setTimeout(() => {
      const currentIdx = tabs.findIndex(t => t.getAttribute('aria-selected') === 'true');
      const nextTab = tabs[(currentIdx + 1) % tabs.length];
      activateHeroTab(nextTab, false, false);
    }, dur);
  };

  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => activateHeroTab(tab, false, true));
    tab.addEventListener('keydown', e => {
      let next;
      if (e.key === 'ArrowRight') next = (index + 1) % tabs.length;
      if (e.key === 'ArrowLeft') next = (index - 1 + tabs.length) % tabs.length;
      if (e.key === 'Home') next = 0;
      if (e.key === 'End') next = tabs.length - 1;
      if (next !== undefined) { e.preventDefault(); activateHeroTab(tabs[next], true, true); }
    });
  });

  if (!manual && stageWrap) {
    const pauseAuto = () => {
      previewTabsWrap.classList.add('is-paused');
      clearTimeout(timer);
    };
    const resumeAuto = () => {
      if (manual) return;
      if (stageWrap.matches(':hover') || stageWrap.contains(document.activeElement)) return;
      previewTabsWrap.classList.remove('is-paused');
      scheduleNext();
    };
    stageWrap.addEventListener('pointerenter', pauseAuto);
    stageWrap.addEventListener('pointerleave', resumeAuto);
    stageWrap.addEventListener('focusin', pauseAuto);
    stageWrap.addEventListener('focusout', () => setTimeout(resumeAuto, 0));
    scheduleNext();
  } else {
    previewTabsWrap.classList.add('is-manual');
  }
}

// 9. MCP terminal deck with staggered replay animation
const mcpTabsWrap = document.querySelector('.mcp-tabs');
if (mcpTabsWrap) {
  const tabs = [...mcpTabsWrap.querySelectorAll('[role="tab"]')];
  const triggerReplay = panel => {
    if (!panel || prefersReduced) return;
    panel.classList.remove('is-animating');
    void panel.offsetWidth;
    panel.classList.add('is-animating');
  };
  const activateMcp = (tab, focus = false) => {
    tabs.forEach(item => {
      const selected = item === tab;
      item.setAttribute('aria-selected', String(selected));
      item.tabIndex = selected ? 0 : -1;
      const panel = document.getElementById(item.getAttribute('aria-controls'));
      if (panel) {
        panel.hidden = !selected;
        if (selected) triggerReplay(panel);
      }
    });
    if (focus) tab.focus();
  };
  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => activateMcp(tab));
    tab.addEventListener('keydown', e => {
      let next;
      if (e.key === 'ArrowRight') next = (index + 1) % tabs.length;
      if (e.key === 'ArrowLeft') next = (index - 1 + tabs.length) % tabs.length;
      if (e.key === 'Home') next = 0;
      if (e.key === 'End') next = tabs.length - 1;
      if (next !== undefined) { e.preventDefault(); activateMcp(tabs[next], true); }
    });
  });

  const mcpDeck = document.querySelector('.mcp-deck');
  if (mcpDeck && !prefersReduced && 'IntersectionObserver' in window) {
    const mcpObs = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (!entry.isIntersecting) return;
        const activePanel = mcpDeck.querySelector('.mcp-panel:not([hidden])');
        triggerReplay(activePanel);
        mcpObs.unobserve(mcpDeck);
      });
    }, { threshold: 0.3 });
    mcpObs.observe(mcpDeck);
  }
}

// 10. Interactive split-screen translation compare slider + first-view demo sweep
const compareStage = document.querySelector('[data-compare]');
if (compareStage) {
  const range = compareStage.querySelector('.compare-range');
  const presets = [...document.querySelectorAll('[data-compare-pos]')];
  let userTouched = false;
  let sweepFrame = null;

  const setPos = value => {
    const clamped = Math.min(96, Math.max(4, Number(value) || 50));
    compareStage.style.setProperty('--pos', `${clamped}%`);
    if (range) range.value = String(Math.round(clamped));
    presets.forEach(btn => {
      btn.classList.toggle('is-active', Math.abs(Number(btn.dataset.comparePos) - clamped) < 6);
    });
  };

  const stopSweep = () => {
    userTouched = true;
    if (sweepFrame) cancelAnimationFrame(sweepFrame);
  };

  if (range) {
    range.addEventListener('pointerdown', stopSweep);
    range.addEventListener('input', () => { stopSweep(); setPos(range.value); });
  }
  presets.forEach(btn => {
    btn.addEventListener('click', () => { stopSweep(); setPos(btn.dataset.comparePos); });
  });

  if (!prefersReduced && 'IntersectionObserver' in window) {
    const sweepObs = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (!entry.isIntersecting || userTouched) return;
        sweepObs.unobserve(compareStage);
        const start = performance.now();
        const duration = 2200;
        const animate = now => {
          if (userTouched) return;
          const t = Math.min(1, (now - start) / duration);
          const pos = 50 + Math.sin(t * Math.PI * 2) * 26 * (1 - t * 0.2);
          setPos(t >= 1 ? 50 : pos);
          if (t < 1) sweepFrame = requestAnimationFrame(animate);
        };
        sweepFrame = requestAnimationFrame(animate);
      });
    }, { threshold: 0.45 });
    sweepObs.observe(compareStage);
  }
}

// 11. BrainToken Section 07-inspired Two-Act Decode Next Gate
const decodeGate = document.querySelector('[data-decode-gate]');
const decodeBtn = document.querySelector('#decode-btn');
const decodePanel = document.querySelector('#decode-reveal');
if (decodeGate && decodeBtn && decodePanel) {
  const titleEl = decodePanel.querySelector('[data-decode-title]');
  const finalTitle = titleEl?.dataset.decodeTitle || '';
  const btnText = decodeBtn.querySelector('.decode-btn-text');
  const glyphs = '0123456789ABCDEF#@%*';

  const scrambleText = () => {
    if (!titleEl || prefersReduced) {
      if (titleEl) titleEl.textContent = finalTitle;
      return;
    }
    let frame = 0;
    const total = 18;
    const run = () => {
      frame++;
      const settled = Math.floor((frame / total) * finalTitle.length);
      let out = '';
      for (let i = 0; i < finalTitle.length; i++) {
        out += i < settled ? finalTitle[i] : glyphs[(i + frame * 3) % glyphs.length];
      }
      titleEl.textContent = out;
      if (frame < total) requestAnimationFrame(run);
      else titleEl.textContent = finalTitle;
    };
    requestAnimationFrame(run);
  };

  decodeBtn.addEventListener('click', () => {
    const isOpen = decodeBtn.getAttribute('aria-expanded') === 'true';
    if (isOpen) {
      decodeBtn.setAttribute('aria-expanded', 'false');
      if (btnText) btnText.textContent = '展开本版更新';
      decodeGate.classList.remove('is-beaming', 'is-decoded');
      decodePanel.hidden = true;
    } else {
      decodeBtn.setAttribute('aria-expanded', 'true');
      if (btnText) btnText.textContent = '收起本版更新';
      decodePanel.hidden = false;
      decodeGate.classList.remove('is-beaming', 'is-decoded');
      void decodeGate.offsetWidth;
      decodeGate.classList.add('is-beaming');
      setTimeout(() => {
        decodeGate.classList.add('is-decoded');
        scrambleText();
      }, prefersReduced ? 0 : 180);
    }
  });
}

// 12. Craft & reliability category filters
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

// Build the controls from the same headers as the no-script comparison.
for (const compare of document.querySelectorAll('[data-platform-compare]')) {
  const table = compare.querySelector('table');
  const picker = compare.querySelector('.platform-picker');
  const headers = [...table.tHead.rows[0].cells];
  headers.forEach((header, index) => {
    const button = document.createElement('button');
    button.type = 'button';
    button.textContent = index ? header.textContent : '全部';
    button.setAttribute('aria-pressed', String(index === 0));
    button.addEventListener('click', () => {
      for (const option of picker.children) {
        option.setAttribute('aria-pressed', String(option === button));
      }
      for (const row of table.rows) {
        for (const cell of row.cells) {
          cell.hidden = index !== 0 && cell.cellIndex !== 0 && cell.cellIndex !== index;
        }
      }
      compare.classList.toggle('single-platform', index !== 0);
      table.parentElement.scrollLeft = 0;
    });
    picker.append(button);
  });
  picker.hidden = false;
}

// 13. Guide index search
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

// 14. Accessible image lightbox for .screenshot-link elements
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
