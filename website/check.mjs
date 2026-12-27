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
  if (!/<html lang="zh-CN"/.test(html)) errors.push(`${file}: missing language`);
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
const { build, assets } = JSON.parse(await readFile(path.resolve(dist, '../release.json'), 'utf8'));
const [version, number] = build.split('+');
if (!home.includes(build) || !features.includes(build) || /\{\{[A-Z_]+\}\}/.test(home)
    || !home.includes(`/releases/tag/v${version}"`) || !home.includes(`漫笺 ${version} (${number})`)) {
  errors.push('Check the published version and unresolved template fields');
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
const expected = new Set(['SHA256SUMS.txt', 'release-manifest.json']);
const labels = ['DMG', 'EXE', '未签名 IPA', '未签名 IPA', 'APK'];
suffixes.forEach((suffix, i) => {
  const file = `Manjian-${build}-${suffix}`;
  expected.add(file);
  const asset = assets.find(item => item.name === file);
  const link = `/download/v${version}/${encodeURIComponent(file)}"`;
  const row = installRows.find(([device]) => device === installDevices[i]);
  const links = releaseLinks(row?.[2] ?? '');
  if (links.length !== 1 || links[0] !== `v${version}/${encodeURIComponent(file)}`) {
    errors.push(`Check installation guide download for ${installDevices[i]}`);
  }
  const button = home.split(link)[1]?.split('</a>')[0];
  if (packages[i] !== `${version} ${labels[i]}` || !asset ||
      !button?.includes(`${(asset.size / 1_000_000).toFixed(1)} MB`)) {
    errors.push(`Check release links for ${headers[i + 1]}`);
  }
});
if (assets.length !== expected.size || assets.some(a => !expected.has(a.name))
    || new Set(downloads).size !== expected.size
    || [...expected].some(file => !downloads.includes(`v${version}/${encodeURIComponent(file)}`))) {
  errors.push('Homepage downloads must match the published release inventory');
}
const installLinks = releaseLinks(install);
if (!install.includes(build) || ['SHA256SUMS.txt', 'release-manifest.json'].some(
    file => !installLinks.includes(`v${version}/${file}`))) {
  errors.push('Check the installation guide version, checksums and release manifest');
}
if (errors.length) { console.error(errors.join('\n')); process.exitCode = 1; }
else console.log(`Checked ${pages.length} pages and ${checked} local links/assets: all targets and anchors exist.`);
