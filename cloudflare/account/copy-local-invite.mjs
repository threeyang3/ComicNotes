import { constants, openSync, fstatSync, readFileSync, closeSync } from 'node:fs';
import { resolve } from 'node:path';
import { homedir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { localInviteExpiry, mintLocalInvite } from './src/local_invites.mjs';

const filename = resolve(homedir(), '.config/manjian/local-invite-signing-key');
try {
  const file = openSync(filename, constants.O_RDONLY | constants.O_NOFOLLOW);
  let key;
  try {
    const info = fstatSync(file);
    if (!info.isFile() || info.uid !== process.getuid() || (info.mode & 0o077) !== 0 || info.size > 128) {
      throw new Error('Unexpected signing key permissions or owner.');
    }
    key = readFileSync(file, 'utf8').trim();
  } finally {
    closeSync(file);
  }
  const now = Date.now();
  const code = mintLocalInvite(key, now);
  const expiry = localInviteExpiry(key, code, now);
  if (!expiry) throw new Error('Invalid signing key or clock.');
  const text = '送你一个漫笺邀请码：' + code + '\n' +
    '下载漫笺：https://github.com/threeyang3/ComicNotes/releases/latest\n' +
    '打开「设置 → 数据 → 同步与迁移 → 管理漫笺账号 → 注册新账号」，粘贴邀请码。\n' +
    '仅限一次，' + new Date(expiry).toLocaleString('zh-CN', { timeZone: 'Asia/Shanghai' }) + '（北京时间）到期。';
  execFileSync('/usr/bin/pbcopy', { input: text, encoding: 'utf8', stdio: ['pipe', 'ignore', 'ignore'] });
  console.log('邀请已复制。请只私发给你要邀请的人。');
} catch {
  console.error('没有生成邀请。请检查签发功能是否已启用，以及本机签发密钥权限。');
  process.exitCode = 1;
}
