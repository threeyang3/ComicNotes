import { Buffer } from 'node:buffer';
import { localInviteExpiry } from './local_invites.mjs';
import { validEmail } from './brevo.mjs';
import { randomBytes, randomUUID, createHash, scryptSync, timingSafeEqual } from 'node:crypto';

export class Rejection extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
  }
}

export function exactFields(body, keys) {
  if (!body || typeof body !== 'object' || Array.isArray(body) ||
      Object.keys(body).length !== keys.length || !keys.every(k => Object.hasOwn(body, k))) {
    throw new Rejection(400, 'invalid');
  }
}

const digest = input => createHash('sha256').update(input).digest('hex');
const sessionMs = 30 * 86400_000;

function password(value) {
  if (typeof value === 'string') {
    const text = value.normalize('NFC');
    const length = Array.from(text).length;
    if (length >= 12 && length <= 128 && text.trim()) return text;
  }
  throw new Rejection(400, 'invalid');
}

function address(value) {
  if (typeof value !== 'string' || !validEmail(value.trim())) throw new Rejection(400, 'invalidEmail');
  return value.trim().toLowerCase();
}

const platforms = new Set(['macos', 'ios', 'windows', 'android', 'linux']);
const deviceId = hash => digest('device/v1:' + hash).slice(0, 32);

function credentials(body) {
  if (typeof body.username !== 'string' || !/^[a-zA-Z0-9][a-zA-Z0-9_-]{2,31}$/.test(body.username)) {
    throw new Rejection(400, 'invalid');
  }
  return [body.username.toLowerCase(), password(body.password)];
}

// scrypt-v1. Account creation and verification use the same fixed parameters.
// Only the verifier and a random, per-account salt are stored in SQLite.
function derive(secret, salt) {
  return scryptSync(secret, Buffer.from(salt, 'hex'), 32, { N: 1 << 14, r: 8, p: 5 });
}

export class Accounts {
  constructor(storage, invites, codes = null, localInviteKey = null) {
    this.codes = codes;
    this.storage = storage;
    this.sql = storage.sql;
    this.invites = invites;
    this.localInviteKey = localInviteKey;
  }

  first(query, ...values) {
    return this.sql.exec(query, ...values).toArray()[0];
  }

  invitation(value) {
    if (this.codes?.options.inviteRequired === false) {
      if (value !== '') throw new Rejection(400, 'invalid');
      return { key: 'open' };
    }
    const code = typeof value === 'string' ? value.trim().toLowerCase() : '';
    const key = digest(code);
    const deadline = this.invites?.[key] ?? localInviteExpiry(this.localInviteKey, code);
    if (!/^[0-9a-f]{32}$/.test(code) || !Number.isSafeInteger(deadline) ||
        deadline <= Date.now() || this.first('SELECT 1 FROM redeemed WHERE digest=?', key)) {
      throw new Rejection(403, 'invalidInvite');
    }
    return { key, deadline };
  }

  requireEmail() {
    if (!this.codes?.options.emailEnabled) throw new Rejection(503, 'emailUnavailable');
  }

  byEmail(email) {
    return this.first(`SELECT a.id, a.username FROM account_emails e
      JOIN accounts a ON a.id=e.account_id WHERE e.email=?`, email);
  }

  checkCode(challenge, code) {
    if (!this.codes.check(challenge, code)) throw new Rejection(400, 'invalidCode');
  }

  register(body, platform) {
    const fields = ['username', 'password', 'invite'];
    const withEmail = body?.email !== undefined || body?.code !== undefined;
    exactFields(body, withEmail ? [...fields, 'email', 'code'] : fields);
    const [username, secret] = credentials(body);
    const { key, deadline } = this.invitation(body.invite);
    let email;
    if (withEmail) {
      this.requireEmail();
      email = address(body.email);
      this.checkCode({ email, purpose: 'register', subject: key }, body.code);
      if (this.byEmail(email)) {
        this.codes.consume(email, 'register');
        throw new Rejection(409, 'emailTaken');
      }
    } else if (key === 'open') {
      throw new Rejection(400, 'emailRequired');
    }
    if (this.first('SELECT 1 FROM accounts WHERE username=?', username)) {
      throw new Rejection(409, 'usernameTaken');
    }
    const id = randomUUID();
    const salt = randomBytes(16).toString('hex');
    const hash = derive(secret, salt).toString('hex');
    return this.storage.transactionSync(() => {
      this.sql.exec('DELETE FROM redeemed WHERE expires_at<=?', Date.now());
      if (key !== 'open') this.sql.exec('INSERT INTO redeemed VALUES (?,?)', key, deadline);
      this.sql.exec('INSERT INTO accounts(id, username, salt, verifier) VALUES (?,?,?,?)',
        id, username, salt, hash);
      if (email) {
        this.codes.invalidate(id, email);
        this.sql.exec('INSERT INTO account_emails VALUES (?,?)', id, email);
      }
      return this.issue(id, username, platform);
    });
  }

  login(body, platform) {
    exactFields(body, ['username', 'password']);
    const usingEmail = typeof body.username === 'string' && body.username.includes('@');
    const [username, secret] = usingEmail
      ? [this.byEmail(address(body.username))?.username ?? '', password(body.password)]
      : credentials(body);
    const user = this.verify(username, secret);
    return this.storage.transactionSync(() => this.issue(user.id, user.username, platform));
  }

  requestCode(body, header) {
    this.requireEmail();
    const purpose = body?.purpose;
    const fields = ['purpose', 'email'];
    if (purpose === 'register') fields.push('invite');
    if (purpose === 'bind') fields.push('password');
    exactFields(body, fields);
    const email = address(body.email);
    let owner = null;
    let subject;
    if (purpose === 'register') {
      subject = this.invitation(body.invite).key;
    } else if (purpose === 'bind') {
      const user = this.session(header);
      this.verify(user.username, password(body.password));
      owner = user.accountId;
      subject = digest(header.slice(7));
    } else if (purpose === 'login' || purpose === 'reset') {
      const user = this.byEmail(email);
      if (!user) return { ok: true };
      owner = subject = user.id;
    } else {
      throw new Rejection(400, 'invalid');
    }
    this.codes.request({ email, purpose, owner, subject });
    return { ok: true };
  }

  emailProof(body, purpose) {
    this.requireEmail();
    exactFields(body, purpose === 'login' ? ['email', 'code'] : ['email', 'code', 'password']);
    const email = address(body.email);
    const user = this.byEmail(email);
    if (!user) throw new Rejection(400, 'invalidCode');
    this.checkCode({ email, purpose, subject: user.id }, body.code);
    return { ...user, email };
  }

  loginByCode(body, platform) {
    const user = this.emailProof(body, 'login');
    return this.storage.transactionSync(() => {
      this.codes.consume(user.email, 'login');
      return this.issue(user.id, user.username, platform);
    });
  }

  reset(body) {
    const user = this.emailProof(body, 'reset');
    const salt = randomBytes(16).toString('hex');
    const hash = derive(password(body.password), salt).toString('hex');
    return this.storage.transactionSync(() => {
      this.codes.invalidate(user.id, user.email);
      this.sql.exec('UPDATE accounts SET salt=?,verifier=?,failures=0,retry_at=0 WHERE id=?',
        salt, hash, user.id);
      this.sql.exec('DELETE FROM sessions WHERE account_id=?', user.id);
      return { ok: true };
    });
  }

  bind(header, body) {
    this.requireEmail();
    exactFields(body, ['email', 'code', 'password']);
    const user = this.session(header);
    const email = address(body.email);
    const current = digest(header.slice(7));
    this.verify(user.username, password(body.password));
    this.checkCode({ email, purpose: 'bind', subject: current }, body.code);
    const claimed = this.byEmail(email);
    if (claimed && claimed.id !== user.accountId) {
      this.codes.consume(email, 'bind');
      throw new Rejection(409, 'emailTaken');
    }
    return this.storage.transactionSync(() => {
      this.codes.invalidate(user.accountId, email);
      this.sql.exec(`INSERT INTO account_emails VALUES (?,?)
        ON CONFLICT(account_id) DO UPDATE SET email=excluded.email`, user.accountId, email);
      this.sql.exec('DELETE FROM sessions WHERE account_id=? AND digest<>?', user.accountId, current);
      this.sql.exec('UPDATE accounts SET failures=0, retry_at=0 WHERE id=?', user.accountId);
      return { ok: true };
    });
  }

  verify(username, secret) {
    const user = this.first('SELECT * FROM accounts WHERE username=?', username);
    if (user && user.retry_at > Date.now()) throw new Rejection(429, 'limited');
    const actual = derive(secret, user?.salt ?? '00'.repeat(16));
    const expected = user ? Buffer.from(user.verifier, 'hex') : Buffer.alloc(32);
    if (!timingSafeEqual(actual, expected) || !user) {
      if (user) {
        const failures = Math.min(10, user.failures + 1);
        const delay = failures < 5 ? 0 : Math.min(900, 30 * 2 ** (failures - 5));
        this.sql.exec('UPDATE accounts SET failures=?, retry_at=? WHERE id=?',
          failures, Date.now() + delay * 1000, user.id);
      }
      throw new Rejection(401, 'invalidCredentials');
    }
    return user;
  }

  issue(id, username, platform) {
    this.sql.exec('UPDATE accounts SET failures=0, retry_at=0 WHERE id=?', id);
    this.sql.exec('DELETE FROM sessions WHERE expires_at<=?', Date.now());
    this.sql.exec(`DELETE FROM sessions WHERE digest IN (
      SELECT digest FROM sessions WHERE account_id=? ORDER BY expires_at DESC, rowid DESC
      LIMIT -1 OFFSET 11)`, id);
    const token = randomBytes(32).toString('hex');
    const expiresAt = Date.now() + sessionMs;
    const hash = digest(token);
    this.sql.exec('INSERT INTO sessions VALUES (?,?,?)', hash, id, expiresAt);
    if (platforms.has(platform)) this.sql.exec('INSERT INTO session_platform VALUES (?,?)', hash, platform);
    return { accountId: id, username, token, expiresAt };
  }

  session(header) {
    const token = /^Bearer ([a-f0-9]{64})$/.exec(header ?? '')?.[1];
    const row = token && this.first(`SELECT a.id AS accountId, a.username, s.expires_at AS expiresAt
      FROM sessions s JOIN accounts a ON a.id=s.account_id
      WHERE s.digest=? AND s.expires_at>?`, digest(token), Date.now());
    if (!row) throw new Rejection(401, 'expired');
    return row;
  }

  activeSessions(id) {
    return this.sql.exec(`SELECT s.digest, s.expires_at, COALESCE(p.platform,'unknown') AS platform
      FROM sessions s LEFT JOIN session_platform p ON p.digest=s.digest
      WHERE s.account_id=? AND s.expires_at>? ORDER BY s.expires_at DESC, s.rowid DESC`,
      id, Date.now()).toArray();
  }

  security(user, header) {
    const current = digest(header.slice(7));
    const email = this.first('SELECT email FROM account_emails WHERE account_id=?', user.accountId);
    const devices = this.activeSessions(user.accountId).map(row => ({
      id: deviceId(row.digest), platform: row.platform, current: row.digest === current,
      createdAt: row.expires_at - sessionMs, expiresAt: row.expires_at,
    }));
    return { email: email?.email ?? null, devices };
  }

  revoke(user, header, body) {
    exactFields(body, ['id']);
    const session = this.activeSessions(user.accountId).find(s => deviceId(s.digest) === body.id);
    if (!session || session.digest === digest(header.slice(7))) throw new Rejection(400, 'invalid');
    this.sql.exec('DELETE FROM sessions WHERE account_id=? AND digest=?', user.accountId, session.digest);
    return { ok: true };
  }

  signOut(header, body) {
    exactFields(body, []);
    this.sql.exec('DELETE FROM sessions WHERE digest=?', digest(header.slice(7)));
    return { ok: true };
  }

  remove(user, body) {
    exactFields(body, ['password']);
    this.verify(user.username, password(body.password));
    this.sql.exec('DELETE FROM accounts WHERE id=?', user.accountId);
    return { ok: true };
  }
}
