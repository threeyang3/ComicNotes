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
const build = (await readFile(path.resolve(dist, '../../apps/comicnotes/pubspec.yaml'), 'utf8'))
  .match(/^version:\s*(\S+)/m)?.[1];
if (!build || !home.includes(build) || !features.includes(build) || /\{\{[A-Z]+\}\}/.test(home)) {
  errors.push('Check the tested build number against pubspec.yaml');
}
const releaseRow = rows.find(([, name]) => name === '公开下载');
const packages = cells(releaseRow?.[2] ?? '');
const suffixes = ['macOS-universal.dmg', 'windows-x64-setup.exe', 'iOS-iPadOS-arm64-unsigned.ipa',
  'iOS-iPadOS-arm64-unsigned.ipa', 'android-arm64.apk'];
const downloads = [...home.matchAll(/href="https:\/\/github\.com\/threeyang3\/ComicNotes\/releases\/download\/([^"]+)"/g)]
  .map(m => decodeURIComponent(m[1]));
suffixes.forEach((suffix, i) => {
  const version = packages[i]?.split(' ')[0];
  const prefix = `v${version}/Manjian-${version}+`;
  if (!version || !downloads.some(url => url.startsWith(prefix) && url.endsWith('-' + suffix))
      || !downloads.includes(`v${version}/SHA256SUMS.txt`)) errors.push(`Check release links for ${headers[i + 1]}`);
});
if (errors.length) { console.error(errors.join('\n')); process.exitCode = 1; }
else console.log(`Checked ${pages.length} pages and ${checked} local links/assets: all targets and anchors exist.`);
