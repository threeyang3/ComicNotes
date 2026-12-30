import { readFile, readdir, stat } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const dist = path.join(path.dirname(fileURLToPath(import.meta.url)), 'dist');
async function files(dir) {
  const result = [];
  for (const name of await readdir(dir)) {
    const p = path.join(dir, name);
    if ((await stat(p)).isDirectory()) result.push(...await files(p)); else result.push(p);
  }
  return result;
}
const pages = (await files(dist)).filter(p => p.endsWith('.html'));
const contents = new Map(await Promise.all(pages.map(async p => [p, await readFile(p, 'utf8')])));
const errors = [];
let checked = 0;
for (const [file, html] of contents) {
  const ids = [...html.matchAll(/\bid="([^"]+)"/g)].map(m => m[1]);
  if (ids.length !== new Set(ids).size) errors.push(`${path.relative(dist, file)}: duplicate id`);
  const language = file === path.join(dist, 'guide/ja.html') ? 'ja' : 'zh-CN';
  if (!html.includes(`<html lang="${language}"`)) errors.push(`${file}: missing language`);
  if (!/<meta name="viewport"/.test(html)) errors.push(`${file}: missing viewport`);
  for (const match of html.matchAll(/\b(?:href|src)="([^"]+)"/g)) {
    const url = match[1].replaceAll('&amp;', '&');
    if (/^[a-z][a-z\d+.-]*:/i.test(url) || url.startsWith('//')) continue;
    const [pathname, fragment] = url.split('#', 2);
    const target = pathname ? path.resolve(path.dirname(file), decodeURIComponent(pathname)) : file;
    checked++;
    if (!target.startsWith(dist + path.sep)) { errors.push(`${file}: outside output: ${url}`); continue; }
    try { await stat(target); } catch { errors.push(`${path.relative(dist, file)}: missing ${url}`); continue; }
    if (fragment && target.endsWith('.html')) {
      const body = contents.get(target) ?? await readFile(target, 'utf8');
      const expected = decodeURIComponent(fragment);
      if (!body.includes(`id="${expected}"`)) errors.push(`${path.relative(dist, file)}: missing anchor ${url}`);
    }
  }
}
const home = contents.get(path.join(dist, 'index.html')) ?? '';
const features = contents.get(path.join(dist, 'guide/features.html')) ?? '';
const ja = contents.get(path.join(dist, 'guide/ja.html')) ?? '';
const topicCount = [...ja.matchAll(/<section data-guide-topic>/g)].length;
if (!home.includes('href="guide/ja.html"') || !features.includes('href="ja.html"') ||
    !home.includes('location.replace("guide/ja.html")') || topicCount < 14 ||
    !ja.includes('日本語版 Wikipedia') || !ja.includes('簡体字中国語') ||
    !ja.includes('OPDS') || !ja.includes('半角カタカナ')) {
  errors.push('Missing Japanese guide topics, links or language direction');
}
const comparison = page => page.match(/<div data-platform-compare>[\s\S]*?<\/table>/)?.[0];
const table = comparison(home);
if (!table || table !== comparison(features)) errors.push('Missing or inconsistent platform table');
const headers = [...(table ?? '').matchAll(/<th scope="col">([^<]+)<\/th>/g)].map(m => m[1]);
if (headers.join('|') !== '功能|macOS|Windows|iPhone|iPad|Android') errors.push('Unexpected platform columns');
const rows = [...(table ?? '').matchAll(/<th scope="row">([^<]+)<\/th>([\s\S]*?)<\/tr>/g)];
const cells = row => [...row.matchAll(/<td>(.*?)<\/td>/g)].map(m => m[1]);
for (const [, name, row] of rows) {
  const values = cells(row);
  if (values.length !== headers.length - 1 || values.some(value => !value.trim())) errors.push(`Incomplete row: ${name}`);
}
const { build, assets, otherBuild = build } = JSON.parse(await readFile(path.resolve(dist, '../release.json'), 'utf8'));
const [version, number] = build.split('+');
const [otherVersion, otherNumber] = otherBuild.split('+');
const versions = [...new Set([version, otherVersion])];
const guide = contents.get(path.join(dist, 'guide/index.html')) ?? '';
if (![build, otherBuild].every(id => [home, features, guide].every(page => page.includes(id))) ||
    /\{\{[A-Z_]+\}\}/.test(home) || !home.includes(`/releases/tag/v${otherVersion}"`)
    || !home.includes(`/releases/tag/v${version}"`) || !home.includes(`漫笺 ${version} (${number})`)) {
  errors.push('Check the published version and unresolved template fields');
}
for (const platform of ['macOS', 'Windows', 'Android', 'iPhone + iPad']) {
  const [targetVersion, targetNumber] = platform === 'macOS' ? [version, number] : [otherVersion, otherNumber];
  const card = home.split(`class="platform-tag">${platform} · v${targetVersion}</span>`)[1]?.split('</article>')[0];
  if (!card?.includes(` · +${targetNumber}</span>`)) errors.push(`Check build label for ${platform}`);
}
const releaseRow = rows.find(([, name]) => name === '公开下载');
const packages = cells(releaseRow?.[2] ?? '');
const suffixes = ['macOS-universal.dmg', 'windows-x64-setup.exe', 'iOS-iPadOS-arm64-unsigned.ipa',
  'iOS-iPadOS-arm64-unsigned.ipa', 'android-arm64.apk'];
const releaseLinks = page => [...page.matchAll(/href="https:\/\/github\.com\/threeyang3\/ComicNotes\/releases\/download\/([^"]+)"/g)]
  .map(m => m[1]);
const downloads = releaseLinks(home);
const install = contents.get(path.join(dist, 'guide/getting-started.html')) ?? '';
const installRows = [...install.matchAll(/<tr>([\s\S]*?)<\/tr>/g)].map(m => cells(m[1]));
const installDevices = ['Mac', 'Windows 电脑', 'iPhone', 'iPad', 'Android 手机与平板'];
const metadata = ['SHA256SUMS.txt', 'release-manifest.json'];
const assetVersion = build === otherBuild ? version : `Mac ${version}`;
for (const [target, label] of [
  [`tag/v${version}`, '发行说明'],
  [`download/v${version}/SHA256SUMS.txt`, '校验值'],
  [`download/v${version}/release-manifest.json`, '构建清单'],
]) {
  if (!home.includes(`/releases/${target}">${assetVersion} ${label}`)) {
    errors.push(`Check the release label for ${target}`);
  }
}
const expected = new Set(metadata);
const updateName = `Manjian-${build}-macOS-universal.pkg`;
const update = assets.find(item => item.name === updateName);
const updateLink = `v${version}/${encodeURIComponent(updateName)}`;
if (update) {
  expected.add(updateName);
  const label = home.split(`/download/${updateLink}"`)[1]?.split('</a>')[0];
  if (!Number.isSafeInteger(update.size) || update.size < 1 ||
      !label?.includes(`未签名 PKG · ${(update.size / 1_000_000).toFixed(1)} MB`)) {
    errors.push('Check the macOS update package link and size');
  }
}
const labels = ['DMG', 'EXE', '未签名 IPA', '未签名 IPA', 'APK'];
suffixes.forEach((suffix, i) => {
  const targetBuild = i === 0 ? build : otherBuild;
  const targetVersion = targetBuild.split('+')[0];
  const file = `Manjian-${targetBuild}-${suffix}`;
  expected.add(file);
  const asset = assets.find(item => item.name === file);
  const link = `/download/v${targetVersion}/${encodeURIComponent(file)}"`;
  const row = installRows.find(([device]) => device === installDevices[i]);
  const links = releaseLinks(row?.[2] ?? '');
  const requireUpdate = i === 0 && update && otherBuild !== build;
  const updateLinkValid = i === 0 && update && links.length === 2 && links[1] === updateLink &&
    row?.[2].includes('未签名 PKG');
  if ((!updateLinkValid && (requireUpdate || links.length !== 1)) ||
      links[0] !== `v${targetVersion}/${encodeURIComponent(file)}`) {
    errors.push(`Check installation guide download for ${installDevices[i]}`);
  }
  const button = home.split(link)[1]?.split('</a>')[0];
  if (packages[i] !== `${targetVersion} ${labels[i]}` || !asset ||
      !button?.includes(`${(asset.size / 1_000_000).toFixed(1)} MB`)) {
    errors.push(`Check release links for ${headers[i + 1]}`);
  }
});
const requiredDownloads = new Set(versions.flatMap(v => metadata.map(file => `v${v}/${file}`)));
for (const file of expected) {
  if (!metadata.includes(file)) {
    const tag = file.includes('-macOS-') ? version : otherVersion;
    requiredDownloads.add(`v${tag}/${encodeURIComponent(file)}`);
  }
}
if (assets.length !== expected.size || new Set(assets.map(a => a.name)).size !== expected.size ||
    assets.some(a => !expected.has(a.name)) || new Set(downloads).size !== requiredDownloads.size ||
    [...requiredDownloads].some(link => !downloads.includes(link))) {
  errors.push('Homepage downloads must match the published release inventory');
}
const installLinks = releaseLinks(install);
if (![build, otherBuild].every(id => install.includes(id)) || versions.some(v => metadata.some(
    file => !installLinks.includes(`v${v}/${file}`))) || installLinks.some(link => !requiredDownloads.has(link))) {
  errors.push('Check the installation guide version, checksums and release manifest');
}
if (errors.length) { console.error(errors.join('\n')); process.exitCode = 1; }
else console.log(`Checked ${pages.length} pages and ${checked} local links/assets: all targets and anchors exist.`);
