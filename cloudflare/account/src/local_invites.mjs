import { Buffer } from 'node:buffer';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

const day = 86_400_000;
const epoch = Date.UTC(2026, 0, 1);
const context = 'manjian-local-invite/v1\0';
const payloadBytes = 7;
const keyOk = key => typeof key === 'string' && /^[0-9a-f]{64}$/.test(key);

function tag(key, payload) {
  return createHmac('sha256', Buffer.from(key, 'hex'))
    .update(context).update(payload).digest().subarray(0, 16 - payloadBytes);
}

export function mintLocalInvite(key, now = Date.now()) {
  if (!keyOk(key)) throw new Error('Missing or invalid local invitation signing key.');
  const payload = randomBytes(payloadBytes);
  payload.writeUInt16BE(Math.floor((now - epoch) / day) + 14);
  return Buffer.concat([payload, tag(key, payload)]).toString('hex');
}

export function localInviteExpiry(key, code, now = Date.now()) {
  if (!keyOk(key) || !/^[0-9a-f]{32}$/.test(code)) return undefined;
  const bytes = Buffer.from(code, 'hex');
  const deadline = epoch + bytes.readUInt16BE() * day;
  if (deadline <= now || deadline - now > 14 * day) return undefined;
  const payload = bytes.subarray(0, payloadBytes);
  return timingSafeEqual(tag(key, payload), bytes.subarray(payloadBytes)) ? deadline : undefined;
}
