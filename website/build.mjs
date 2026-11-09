import { readFile, writeFile, mkdir, rm, cp, readdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Marked, Renderer } from './vendor/marked.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(here);
const out = path.join(here, 'dist');
const repoUrl = 'https://github.com/threeyang3/ComicNotes/blob/main/';
const pages = [
  { slug: 'getting-started', title: '开始使用', summary: '测试包获取、Mac 安装、首次打开、第一本漫画、覆盖更新与反馈。' },
  { slug: 'library-and-reading', title: '书库与阅读', summary: '系列与卷册、版本、资源概览、导入、批量封面和卷名、阅读设置、快捷键。' },
  { slug: 'notes-and-export', title: '笔记与导出', summary: '画面摘录、整页笔记、标签、保存筛选、连续回顾、Markdown、Obsidian、Eagle 和回源。' },
  { slug: 'data-and-sync', title: '数据与同步', summary: '网盘账号、离线下载、队列、坚果云同步、完整备份、笔记独立备份与恢复。' },
  { slug: 'features', title: '功能地图', summary: '产品重点、已实现能力、当前边界、平台差异与代码依据。' },
  { slug: 'faq', title: '常见问题', summary: '格式支持、测试版本、iPad、更新丢库、原作失联、评分时长和反馈方法。' },
];
const escape = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
const slugify = text => text.toLowerCase().replace(/<[^>]+>/g, '').replace(/[`*_]/g, '').replace(/[^\p{L}\p{N}\s_-]/gu, '').trim().replace(/\s+/g, '-');

function rewriteUrl(href, source, isImage = false) {
  if (!href || /^[a-z][a-z\d+.-]*:/i.test(href) || href.startsWith('//') || href.startsWith('#')) return href;
  const [rawPath, anchor] = href.split('#', 2);
  const rel = path.relative(root, path.resolve(path.dirname(source), decodeURIComponent(rawPath))).split(path.sep).join('/');
  const suffix = anchor ? `#${anchor}` : '';
  if (isImage && rel.startsWith('docs/media/')) return '../assets/' + rel.slice('docs/media/'.length) + suffix;
  if (rel === 'README.md') return '../index.html' + suffix;
  if (rel === 'docs/README.md') return 'index.html' + suffix;
  const page = pages.find(p => rel === `docs/guide/${p.slug}.md`);
  if (page) return page.slug + '.html' + suffix;
  return repoUrl + rel.split('/').map(encodeURIComponent).join('/') + suffix;
}

function renderMarkdown(text, source) {
  const headings = [];
  const counts = new Map();
  const marked = new Marked({ gfm: true });
  marked.use({
    walkTokens(token) {
      if (token.type === 'link' || token.type === 'image') token.href = rewriteUrl(token.href, source, token.type === 'image');
    },
    renderer: {
      heading(token) {
        const base = slugify(token.text);
        const count = counts.get(base) || 0;
        counts.set(base, count + 1);
        const id = base + (count ? '-' + count : '');
        if (token.depth === 2) headings.push({ id, text: token.text.replace(/[`*_]/g, '') });
        return `<h${token.depth} id="${escape(id)}">${this.parser.parseInline(token.tokens)}</h${token.depth}>\n`;
      },
      table(token) { return '<div class="table-wrap">' + Renderer.prototype.table.call(this, token) + '</div>\n'; },
    },
  });
  return { html: marked.parse(text), headings };
}

function shell({ title, description, current, body, headings = [] }) {
  const nav = pages.map(p => `<a href="${p.slug}.html"${current === p.slug ? ' aria-current="page"' : ''}>${p.title}</a>`).join('');
  const toc = headings.length ? `<nav class="guide-toc" aria-label="本页目录"><strong>本页内容</strong><ul>${headings.map(h => `<li><a href="#${escape(h.id)}">${escape(h.text)}</a></li>`).join('')}</ul></nav>` : '';
  return `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="theme-color" content="#f6f5f0"><meta name="description" content="${escape(description)}"><title>${escape(title)} · 漫笺说明中心</title><link rel="icon" href="../assets/app-icon.png"><link rel="stylesheet" href="../styles.css"><script defer src="../site.js"></script></head>
<body><a class="skip-link" href="#main">跳到正文</a><header class="site-header"><div class="container header-inner"><a class="brand" href="../index.html" aria-label="漫笺首页"><img src="../assets/app-icon.png" alt="" width="42" height="42"><span>漫笺 <small>MANJIAN</small></span></a><button class="nav-toggle" aria-expanded="false" aria-controls="site-nav" hidden>菜单</button><nav id="site-nav" class="site-nav" aria-label="主导航"><a href="../index.html#experience">体验特色</a><a href="../index.html#details">细节</a><a href="index.html">使用指南</a><a href="faq.html">常见问题</a><a class="nav-cta" href="getting-started.html">开始使用 ↗</a></nav></div></header>
<main class="container guide-layout" id="main"><aside class="guide-sidebar"><h2>漫笺说明中心</h2><nav aria-label="使用指南"><a href="index.html"${current === 'index' ? ' aria-current="page"' : ''}>说明目录</a>${nav}</nav><p class="sidebar-note">说明核对：2026-11-10<br>macOS 测试分发中<br><br>页面配图为功能示意。进一步参考与源码链接可能需要开发仓库权限。</p></aside><article class="prose"><div class="breadcrumb">MANJIAN / 使用指南</div>${body.replace(/(<h1[^>]*>[\s\S]*?<\/h1>)/, '$1' + toc)}<div class="guide-end"><a href="index.html">← 返回说明中心</a><a href="../index.html">了解漫笺 ↗</a></div></article></main>
<footer class="site-footer"><div class="container footer-meta"><span>漫笺 · 阅读漫画，留下自己的注脚。</span><span>具体版本能力以测试包说明为准 · 资料库操作前请确认影响范围</span></div></footer></body></html>`;
}

await rm(out, { recursive: true, force: true });
await mkdir(path.join(out, 'guide'), { recursive: true });
await mkdir(path.join(out, 'assets'), { recursive: true });
for (const filename of ['index.html', 'styles.css', 'site.js']) await cp(path.join(here, filename), path.join(out, filename));
for (const filename of await readdir(path.join(here, 'assets'))) {
  if (!filename.endsWith('.md')) await cp(path.join(here, 'assets', filename), path.join(out, 'assets', filename));
}
for (const filename of await readdir(path.join(root, 'docs/media'))) {
  if (/\.(svg|png|webp|jpe?g)$/i.test(filename)) await cp(path.join(root, 'docs/media', filename), path.join(out, 'assets', filename));
}
await writeFile(path.join(out, '.nojekyll'), '');
for (const page of pages) {
  const source = path.join(root, 'docs/guide', page.slug + '.md');
  const { html, headings } = renderMarkdown(await readFile(source, 'utf8'), source);
  await writeFile(path.join(out, 'guide', page.slug + '.html'), shell({ title: page.title, description: page.summary, current: page.slug, body: html, headings }));
}
const indexBody = `<h1>按你想做的事，找到答案。</h1><p>从第一本本地漫画，到整理系列、保存画面、回顾笔记和管理资料。你可以从任意一篇开始。</p><div class="guide-search"><label for="guide-search">查找指南</label><input type="search" id="guide-search" placeholder="例如：安装、封面、Eagle、备份" autocomplete="off" aria-describedby="guide-search-status"><p class="guide-search-status" id="guide-search-status" aria-live="polite">按主题、关键词查找指南</p></div><div class="guide-entry-list">${pages.map(p => `<section class="guide-entry" data-guide-entry><h2><a href="${p.slug}.html">${p.title} ↗</a></h2><p>${p.summary}</p></section>`).join('')}</div><blockquote><p><strong>macOS 测试分发中。</strong>安装包由维护者提供，暂无公开 GitHub Release。主要验收环境为 Apple Silicon Mac，iPad 等平台的能力与验证状态在指南中单独说明。</p></blockquote><p class="guide-note">本组指南依据 2026-11-10 核对的主分支代码整理；实际测试包可能包含后续更改，请同时阅读随包说明。界面配图是代码制作的功能示意，并非实机截图。图中的作品、笔记和数字均为虚构样本。</p>`;
await writeFile(path.join(out, 'guide/index.html'), shell({ title: '说明目录', description: '漫笺完整使用指南：安装、书库阅读、画面笔记、导出、同步备份与常见问题。', current: 'index', body: indexBody }));
console.log(`Built ${pages.length + 2} static pages in ${path.relative(root, out)}. No network or app build required.`);
