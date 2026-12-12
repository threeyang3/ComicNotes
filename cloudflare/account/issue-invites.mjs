// Usage: node issue-invites.mjs --replace /absolute/private/path.txt [count]
import { randomBytes, createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { writeFileSync, realpathSync } from 'node:fs';
import { dirname, isAbsolute, relative, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const [action, output, n = '5'] = process.argv.slice(2);
const count = Number(n);
if (action !== '--replace' || !output || !isAbsolute(output) ||
    !Number.isInteger(count) || count < 1 || count > 50) {
  throw Error('Use --replace /absolute/private/path.txt [1..50]. Unused older invites will stop working.');
}
const root = fileURLToPath(new URL('.', import.meta.url));
const wrangler = resolve(dirname(createRequire(import.meta.url).resolve('wrangler/package.json')), 'bin/wrangler.js');
const location = relative(realpathSync(resolve(root, '../..')), realpathSync(dirname(output)));
if (location !== '..' && !location.startsWith('..' + sep)) {
  throw Error('Save invitation codes outside the repository.');
}

const codes = Array.from({ length: count }, () => randomBytes(16).toString('hex'));
const expiry = Date.now() + 14 * 86400_000;
const deadline = new Date(expiry).toISOString();
const hashes = Object.fromEntries(codes.map(code => [
  createHash('sha256').update(code).digest('hex'), expiry,
]));
// Refuse to overwrite existing files. Only the digest list goes to Wrangler.
writeFileSync(output, [
  '漫笺一次性邀请码 · 每行一个', '有效期至 ' + deadline + ' (UTC)', '', ...codes, '',
].join('\n'), { flag: 'wx', mode: 0o600 });
const result = spawnSync(process.execPath, [
  wrangler,
  'secret', 'put', 'INVITE_HASHES',
], { cwd: root, input: JSON.stringify(hashes), stdio: ['pipe', 'inherit', 'inherit'] });
if (result.status !== 0) {
  throw Error('Invitation activation was not confirmed. Check the Worker before distributing.');
}
console.log('Activated', count, 'single-use invitations until', deadline);
