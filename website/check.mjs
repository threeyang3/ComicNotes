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
if (errors.length) { console.error(errors.join('\n')); process.exitCode = 1; }
else console.log(`Checked ${pages.length} pages and ${checked} local links/assets: all targets and anchors exist.`);
