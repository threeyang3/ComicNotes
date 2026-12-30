import { readFile, writeFile, mkdir, rm, cp, readdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Marked, Renderer } from './vendor/marked.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(here);
const out = path.join(here, 'dist');
const repoUrl = 'https://github.com/threeyang3/ComicNotes/blob/main/';
// Keep the public downloads pinned even when main moves to the next development build.
const release = JSON.parse(await readFile(path.join(here, 'release.json'), 'utf8'));
const { build, assets, otherBuild = build } = release;
if (![build, otherBuild].every(id => typeof id === 'string' && /^\d+\.\d+\.\d+\+[1-9]\d*$/.test(id))) {
  throw new Error('Invalid published build');
}
const [version, number] = build.split('+');
const releases = 'https://github.com/threeyang3/ComicNotes/releases';
const [otherVersion, otherNumber] = otherBuild.split('+');
const splitRelease = otherBuild !== build;
if (splitRelease && otherVersion === version) throw new Error('Separate releases need distinct version tags');
const fields = {
  OTHER_VERSION: otherVersion, OTHER_NUMBER: otherNumber, BUILD: build, VERSION: version, NUMBER: number,
  RELEASE: `${releases}/tag/v${version}`,
  VERSION_LABEL: splitRelease ? `Mac ${version} · 其他平台 ${otherVersion}` : `${version} 正式版`,
  BUILD_LABEL: splitRelease ? `Mac ${build} · 其他平台 ${otherBuild}` : `${build} 正式版`,
  ASSET_VERSION: splitRelease ? `Mac ${version}` : version,
  DOWNLOAD_NOTE: splitRelease
    ? `Mac 更新至 ${version}。<a href="${releases}/tag/v${otherVersion}">其他平台保留 ${otherVersion}</a>，请核对 <a href="${releases}/download/v${otherVersion}/SHA256SUMS.txt">${otherVersion} 校验值</a>和<a href="${releases}/download/v${otherVersion}/release-manifest.json">发行清单</a>。`
    : `五个平台均为 ${version}，iPhone 和 iPad 共用一个 IPA。`,
};
for (const [key, suffix] of Object.entries({
  MAC: 'macOS-universal.dmg', WINDOWS: 'windows-x64-setup.exe',
  ANDROID: 'android-arm64.apk', IOS: 'iOS-iPadOS-arm64-unsigned.ipa',
  SUMS: 'SHA256SUMS.txt', MANIFEST: 'release-manifest.json',
})) {
  const packageBuild = ['ANDROID', 'IOS', 'WINDOWS'].includes(key) ? otherBuild : build;
  const name = ['SUMS', 'MANIFEST'].includes(key) ? suffix : `Manjian-${packageBuild}-${suffix}`;
  const asset = assets.find(item => item.name === name);
  if (!asset || !Number.isSafeInteger(asset.size) || asset.size < 1) throw new Error(`Missing release asset: ${name}`);
  fields[key] = `${releases}/download/v${packageBuild.split('+')[0]}/${encodeURIComponent(name)}`;
  fields[key + '_SIZE'] = `${(asset.size / 1_000_000).toFixed(1)} MB`;
}
// Older releases shipped only a DMG. Keep the optional package separate
// from the primary download used for a fresh macOS installation.
fields.MAC_UPDATE_LINK = '';
const update = assets.find(item => item.name === `Manjian-${build}-macOS-universal.pkg`);
if (update) {
  if (!Number.isSafeInteger(update.size) || update.size < 1) throw new Error('Invalid macOS update size');
  const link = `${releases}/download/v${version}/${encodeURIComponent(update.name)}`;
  fields.MAC_UPDATE_LINK = `<a class="text-link" href="${link}">覆盖更新 · 未签名 PKG · ${(update.size / 1_000_000).toFixed(1)} MB</a>`;
}
const pages = [
  { slug: 'getting-started', title: '开始使用', summary: 'macOS、Windows、iPhone、iPad、Android 公开版本下载、签名与覆盖更新。' },
  { slug: 'features', title: '平台功能对照与功能地图', summary: '按设备查看阅读、在线漫画、翻译、同步、导出与桌面书库管理的差异。' },
  { slug: 'ipad-private-testing', title: 'iPhone 与 iPad', summary: 'iOS / iPadOS 通用 IPA 签名、文件授权、手机底栏与平板分栏、局域网接收。' },
  { slug: 'windows-desktop-preview', title: 'Windows 桌面说明', summary: 'Windows 10/11 x64 安装包、WebView2/OCR/PDF 支持与覆盖升级说明。' },
  { slug: 'android-tablet-testing', title: 'Android 手机与平板', summary: 'Android 8.0+ ARM64 安装、文件导入、阅读与日语 OCR 翻译说明。' },
  { slug: 'library-and-reading', title: '书库与阅读', summary: '系列与卷册、从目录识别版别、主页布局、批量封面和卷名、在 iPhone 或 iPad 直接读取原件。' },
  { slug: 'media-library-and-cinematic-detail', title: '媒体库与作品详情', summary: '完整封面、四页作品工作区、背景选择与本地馆藏筛选。' },
  { slug: 'epub-reading', title: '文字 EPUB 阅读', summary: '重排、字体、精确位置、文字书签、脚注与插图。' },
  { slug: 'light-novel-module', title: '轻小说模块', summary: '可选工作区、译本、原文摘录与文字笔记。' },
  { slug: 'japanese-translation', title: '日语阅读辅助', summary: '按需翻译、查词、正文出处与本机生词本。' },
  { slug: 'content-search', title: '正文搜索', summary: '主动开启后收录已加载 EPUB 章节与识别原文，核对本机覆盖范围和原文件版本。' },
  { slug: 'online-catalogs', title: '在线书库', summary: '浏览云端系列、按需阅读、调整画质、连接自己的 OPDS 目录和下载完整文件。' },
  { slug: 'notes-and-export', title: '笔记与导出', summary: '画面摘录、点批注、整页笔记、笔记布局、连续回顾、Markdown、Obsidian、Eagle 和回源。' },
  { slug: 'data-and-sync', title: '数据与同步', summary: '漫笺账号、网盘离线下载、坚果云同步与 Apple 设备上的 iCloud Drive、资料文件夹、完整备份及笔记恢复。' },
  { slug: 'metadata-and-chapters', title: '聚合目录与卷册元数据', summary: '浏览系列聚合目录、核对章节起始页、编辑并匹配卷册元数据。' },
  { slug: 'manjian-agent', source: 'docs/manjian-agent.md', title: '本机 MCP', summary: '在 Mac 或 Windows 上让 Codex 连接漫笺，查询书库和笔记，预览导入，整理卷册与目录。' },
  { slug: 'project-status', source: 'docs/project-status.md', title: '当前开发状态', summary: '分别查看源码能力、主分支集成、自动检查、实机验收与发行状态。' },
  { slug: 'third-party-notices', source: 'docs/third-party-notices.md', title: '第三方许可与来源', summary: '应用内许可入口、已有声明及素材来源的边界。' },
  { slug: 'faq', title: '常见问题', summary: '格式支持、公开版本、iPhone 与 iPad、更新丢库、原作失联、评分时长和反馈方法。' },
];
const guideSource = page => page.source ?? `docs/guide/${page.slug}.md`;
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
  const page = pages.find(p => rel === guideSource(p));
  if (page) return page.slug + '.html' + suffix;
  return repoUrl + rel.split('/').map(encodeURIComponent).join('/') + suffix;
}

function renderMarkdown(text, source) {
  const headings = [];
  let platformTable;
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
      image(token) {
        const html = Renderer.prototype.image.call(this, token);
        return html.replace('<img ', '<img loading="lazy" decoding="async" ');
      },
      table(token) {
        const table = Renderer.prototype.table.call(this, token);
        if (path.basename(source) !== 'features.md' || token.header[0].text !== '功能') {
          return '<div class="table-wrap">' + table + '</div>\n';
        }
        if (platformTable) throw new Error('Duplicate platform table');
        const scoped = table.replaceAll('<th>', '<th scope="col">')
          .replace(/(<tr>\s*)<td>(.*?)<\/td>/g, '$1<th scope="row">$2</th>');
        platformTable = `<div data-platform-compare>
  <div class="platform-picker" role="group" aria-label="按设备查看功能" hidden></div>
  <div class="table-wrap" tabindex="0" role="region" aria-label="平台功能对照">${scoped}</div>
</div>`;
        return platformTable;
      },
    },
  });
  return { html: marked.parse(text), headings, platformTable };
}

function shell({ title, description, current, body, headings = [] }) {
  const nav = pages.map(p => `<a href="${p.slug}.html"${current === p.slug ? ' aria-current="page"' : ''}>${p.title}</a>`).join('');
  const toc = headings.length ? `<nav class="guide-toc" aria-label="本页目录"><strong>本页内容</strong><ul>${headings.map(h => `<li><a href="#${escape(h.id)}">${escape(h.text)}</a></li>`).join('')}</ul></nav>` : '';
  return `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="theme-color" content="#fafbfd"><meta name="description" content="${escape(description)}"><title>${escape(title)} · 漫笺说明中心</title><link rel="icon" href="../assets/app-icon.png"><link rel="stylesheet" href="../styles.css"><script>(function(){try{var t=localStorage.getItem('manjian-theme');if(t!=='dark'&&t!=='light'){t=window.matchMedia&&window.matchMedia('(prefers-color-scheme: dark)').matches?'dark':'light';}document.documentElement.setAttribute('data-theme',t);}catch(e){}})();</script><script defer src="../site.js"></script></head>
<body><a class="skip-link" href="#main">跳到正文</a><header class="site-header"><div class="container header-inner"><a class="brand" href="../index.html" aria-label="漫笺首页"><img src="../assets/app-icon.png" alt="" width="34" height="34"><span>漫笺 <small>MANJIAN · ${version}</small></span></a><button class="nav-toggle" aria-expanded="false" aria-controls="site-nav" hidden>菜单</button><nav id="site-nav" class="site-nav" aria-label="主导航"><a href="ja.html" lang="ja" hreflang="ja">日本語</a><a href="../index.html#highlights">核心亮点</a><a href="../index.html#library">沉浸书库</a><a href="../index.html#reader">阅读笔记</a><a href="../index.html#power">翻译与 MCP</a><a href="index.html">使用指南</a><button type="button" class="theme-toggle" id="theme-toggle" aria-label="切换浅色或深色暗房主题" title="切换浅色 / 暗房风格"><span class="theme-icon" aria-hidden="true">◐</span><span class="theme-label">暗房</span></button><a class="nav-cta" href="../index.html#downloads">下载漫笺 ↓</a></nav></div><div class="scroll-progress" aria-hidden="true"><span class="scroll-progress-bar"></span></div></header>
<main class="container guide-layout" id="main"><aside class="guide-sidebar"><h2>漫笺说明中心</h2><nav aria-label="使用指南"><a href="index.html"${current === 'index' ? ' aria-current="page"' : ''}>说明目录</a>${nav}</nav><p class="sidebar-note">漫笺使用指南<br>Mac · Windows · iPhone · iPad · Android</p></aside><article class="prose"><div class="breadcrumb">MANJIAN / 使用指南</div>${body.replace(/(<h1[^>]*>[\s\S]*?<\/h1>)/, '$1' + toc)}<div class="guide-end"><a href="index.html">← 返回说明中心</a><a href="../index.html">返回漫笺首页 ↗</a></div></article></main>
<footer class="site-footer"><div class="container footer-meta"><span>漫笺 · 阅读漫画，留下自己的注脚。</span><span>macOS · Windows · iOS · iPadOS · Android · 资料库操作前建议先备份</span></div></footer></body></html>`;
}

await rm(out, { recursive: true, force: true });
await mkdir(path.join(out, 'guide'), { recursive: true });
await mkdir(path.join(out, 'assets'), { recursive: true });
for (const filename of ['styles.css', 'site.js']) await cp(path.join(here, filename), path.join(out, filename));
for (const filename of await readdir(path.join(here, 'assets'))) {
  if (!filename.endsWith('.md')) await cp(path.join(here, 'assets', filename), path.join(out, 'assets', filename));
}
for (const filename of await readdir(path.join(root, 'docs/media'))) {
  if (/\.(svg|png|webp|jpe?g)$/i.test(filename)) await cp(path.join(root, 'docs/media', filename), path.join(out, 'assets', filename));
}
await writeFile(path.join(out, '.nojekyll'), '');
let comparison;
for (const page of pages) {
  const source = path.join(root, guideSource(page));
  const { html, headings, platformTable } = renderMarkdown(await readFile(source, 'utf8'), source);
  if (page.slug === 'features') comparison = platformTable;
  await writeFile(path.join(out, 'guide', page.slug + '.html'), shell({ title: page.title, description: page.summary, current: page.slug, body: html, headings }));
}
if (!comparison) throw new Error('Missing platform table in docs/guide/features.md');
const home = await readFile(path.join(here, 'index.html'), 'utf8');
await writeFile(path.join(out, 'index.html'), home
  .replaceAll('{{GUIDES}}', String(pages.length))
  .replace(/\{\{([A-Z_]+)\}\}/g, (token, key) => fields[key] ?? token)
  .replace('<!-- PLATFORM_TABLE -->', () => comparison));
const indexBody = `<h1>按你想做的事，找到答案。</h1><p>先看<a href="features.html#平台功能对照">平台功能对照</a>，或直接查看<a href="getting-started.html">各平台公开下载版本</a>。本指南对应漫笺 ${fields.BUILD_LABEL}。</p><div class="guide-search"><label for="guide-search">查找指南</label><input type="search" id="guide-search" placeholder="例如：iPhone、Windows、Android、在线漫画、翻译、备份" autocomplete="off" aria-describedby="guide-search-status"><p class="guide-search-status" id="guide-search-status" aria-live="polite">按主题、关键词查找指南</p></div><div class="guide-entry-list">${pages.map(p => `<section class="guide-entry" data-guide-entry><h2><a href="${p.slug}.html">${p.title} ↗</a></h2><p>${p.summary}</p></section>`).join('')}</div><blockquote><p>iPhone 和 iPad 共用一个未签名 IPA。安装前请看<a href="ipad-private-testing.html">签名和文件授权说明</a>。</p></blockquote><p class="guide-note">各平台的功能以对应安装包的发行说明为准。实拍图使用演示书库，关系图和流程图各有图注。</p>`;
await writeFile(path.join(out, 'guide/index.html'), shell({ title: '说明目录', description: '漫笺使用指南，涵盖安装、系列书库、画面笔记、聚合目录、元数据、本机 MCP 和同步备份。', current: 'index', body: indexBody }));
const japaneseTopics = JSON.parse(await readFile(path.join(here, 'ja-guide.json'), 'utf8'));
const japaneseToc = japaneseTopics.map(({ title }, i) =>
  `<a href="#topic-${i + 1}">${escape(title)}</a>`).join('');
const japaneseBody = japaneseTopics.map(({ title, summary, sections }, i) => `
  <section data-guide-topic>
    <h2 id="topic-${i + 1}">${escape(title)}</h2>
    <p>${escape(summary)}</p>
    ${sections.map(section => `<h3>${escape(section.title)}</h3>
      ${section.paragraphs.map(text => `<p>${escape(text)}</p>`).join('')}`).join('')}
    <a href="#topics">目次に戻る ↑</a>
  </section>`).join('');
await writeFile(path.join(out, 'guide/ja.html'), `<!doctype html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>漫箋の使い方 · MANJIAN</title>
<meta name="description" content="マンガや電子書籍の読み込み、作品情報の取得、翻訳、ノートや読書位置の同期について。">
<link rel="icon" href="../assets/app-icon.png">
<link rel="stylesheet" href="../styles.css">
<script defer src="../site.js"></script>
</head>
<body>
<a class="skip-link" href="#main">本文へ移動</a>
<header class="site-header"><div class="container header-inner">
  <a class="brand" href="#main"><img src="../assets/app-icon.png" alt="" width="34" height="34"><span>漫箋 <small>MANJIAN</small></span></a>
  <a href="index.html" lang="zh-CN" hreflang="zh-CN">简体中文</a>
</div></header>
<main class="container guide-layout" id="main">
  <aside class="guide-sidebar"><h2 id="topics">目次</h2>
    <nav aria-label="目次"><a href="#start">はじめに</a>${japaneseToc}</nav>
  </aside>
  <article class="prose">
    <h1 id="start">漫箋の使い方</h1>
    <p>漫箋（Manjian）は、マンガやライトノベルを読みながら、気になったコマや文章にノートを残せるアプリです。日本語で使うには「設定」の「表示言語」で「日本語」を選んでください。</p>
    <p><a href="../index.html#downloads">ダウンロードと対応端末（中国語）</a> · <a href="getting-started.html">インストール方法（中国語）</a></p>
    ${japaneseBody}
  </article>
</main>
</body>
</html>`);
console.log(`Built ${pages.length + 3} static pages in ${path.relative(root, out)}. No network or app build required.`);
