import { Buffer } from 'node:buffer';
import { createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { mailConfigured, sendCode } from './brevo.mjs';

export function optionsFor(env) {
  const emailEnabled = mailConfigured(env) && typeof env.EMAIL_CODE_SECRET === 'string' &&
    /^[0-9a-f]{64}$/i.test(env.EMAIL_CODE_SECRET);
  return { emailEnabled, inviteRequired: !emailEnabled || env.REGISTRATION_MODE !== 'open' };
}

const minute = 60_000;

// All decisions and claims run synchronously on the same SQLite Durable Object.
// Only delivery yields, and can complete after a resend, reset or account deletion.
export class EmailCodes {
  constructor(ctx, env, deliver = sendCode) {
    this.ctx = ctx;
    this.sql = ctx.storage.sql;
    this.env = env;
    this.options = optionsFor(env);
    this.deliver = deliver;
  }

  key(...parts) {
    return createHmac('sha256', Buffer.from(this.env.EMAIL_CODE_SECRET, 'hex'))
      .update(JSON.stringify(parts)).digest('hex');
  }

  request({ email, purpose, owner, subject }) {
    const now = Date.now();
    const address = this.key('address', email);
    const scope = this.key('scope', subject);
    const sender = this.key('sender', owner ?? subject);
    this.sql.exec('DELETE FROM email_sends WHERE sent_at<=?', now - 1440 * minute);
    this.sql.exec('DELETE FROM email_codes WHERE expires_at<=?', now);
    // Bound both per-address and per-inviter/account use, even across purposes.
    // Suppression looks the same as an unregistered address on public endpoints.
    const usage = this.sql.exec(`SELECT COUNT(*) AS total,
      COUNT(*) FILTER (WHERE address_key=? AND sent_at>?) AS recent,
      COUNT(*) FILTER (WHERE address_key=? AND sent_at>?) AS hourly,
      COUNT(*) FILTER (WHERE sender_key=? AND sent_at>?) AS sender
      FROM email_sends`, address, now - minute, address, now - 60 * minute,
      sender, now - 60 * minute).one();
    if (usage.total >= 270 || usage.recent || usage.hourly >= 5 ||
        (subject !== 'open' && usage.sender >= 10)) return;

    const code = randomInt(1_000_000).toString().padStart(6, '0');
    const nonce = randomBytes(16).toString('hex');
    const proof = this.key('proof', address, purpose, scope, nonce, code);
    this.ctx.storage.transactionSync(() => {
      this.sql.exec('INSERT INTO email_sends VALUES (?,?,?)', address, sender, now);
      this.sql.exec(`INSERT OR REPLACE INTO email_codes
        (address_key,purpose,owner_id,scope,nonce,proof,expires_at,remaining)
        VALUES (?,?,?,?,?,?,?,5)`, address, purpose, owner, scope, nonce, proof, now + 10 * minute);
    });
    this.ctx.waitUntil(this.send({ email, purpose, code }, address, nonce));
  }

  async send(message, address, nonce) {
    const accepted = await this.deliver(this.env, message).catch(() => false);
    this.sql.exec((accepted ? 'UPDATE email_codes SET ready=1' : 'DELETE FROM email_codes') +
      ' WHERE address_key=? AND purpose=? AND nonce=?', address, message.purpose, nonce);
  }

  // Failed guesses must persist even when the caller rejects the operation.
  // The caller consumes a successful proof inside its own transaction, without yielding.
  check({ email, purpose, subject }, code) {
    if (typeof code !== 'string' || !/^[0-9]{6}$/.test(code)) return false;
    const address = this.key('address', email);
    const scope = this.key('scope', subject);
    const row = this.sql.exec(`SELECT nonce, proof FROM email_codes
      WHERE address_key=? AND purpose=? AND scope=? AND ready=1 AND remaining>0 AND expires_at>?`,
      address, purpose, scope, Date.now()).toArray()[0];
    if (!row) return false;
    const actual = this.key('proof', address, purpose, scope, row.nonce, code);
    if (timingSafeEqual(Buffer.from(actual, 'hex'), Buffer.from(row.proof, 'hex'))) return true;
    this.sql.exec('UPDATE email_codes SET remaining=remaining-1 WHERE address_key=? AND purpose=?',
      address, purpose);
    return false;
  }

  consume(email, purpose) {
    this.sql.exec('DELETE FROM email_codes WHERE address_key=? AND purpose=?',
      this.key('address', email), purpose);
  }

  invalidate(id, email) {
    this.sql.exec('DELETE FROM email_codes WHERE owner_id=? OR address_key=?',
      id, this.key('address', email));
  }
}
