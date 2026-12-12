const purposes = {
  register: '注册账号',
  login: '登录账号',
  bind: '绑定邮箱',
  reset: '重置密码',
};

export function validEmail(email) {
  if (typeof email !== 'string' || email.length > 254) return false;
  const at = email.indexOf('@');
  if (at < 1 || at > 64) return false;
  const local = email.slice(0, at);
  const labels = email.slice(at + 1).split('.');
  return /^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+$/i.test(local) &&
    !local.startsWith('.') && !local.endsWith('.') && !local.includes('..') &&
    labels.length >= 2 && labels.every(label =>
      /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(label));
}

export function mailConfigured(env) {
  return typeof env?.BREVO_API_KEY === 'string' &&
    /^[!-~]+$/.test(env.BREVO_API_KEY) && validEmail(env.BREVO_SENDER_EMAIL);
}

export async function sendCode(env, { email, purpose, code }, transport = fetch) {
  if (!mailConfigured(env) || !validEmail(email) ||
      typeof purpose !== 'string' || !Object.hasOwn(purposes, purpose) ||
      typeof code !== 'string' || !/^[0-9]{6}$/.test(code)) return false;

  const action = purposes[purpose];
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 5000);
  try {
    const response = await transport('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      // Workers supports manual redirects. Never forward the API key on a 3xx.
      redirect: 'manual',
      signal: controller.signal,
      headers: {
        'api-key': env.BREVO_API_KEY,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify({
        sender: { name: '漫笺', email: env.BREVO_SENDER_EMAIL },
        to: [{ email }],
        subject: `漫笺 · ${action}验证码`,
        textContent: [
          `你正在漫笺中${action}，验证码为 ${code}。`,
          '验证码 10 分钟内有效，请勿转发或透露给他人。',
          '如果你没有发起此操作，请忽略这封邮件。',
        ].join('\n\n'),
      }),
    });
    if (response.status !== 201) {
      await response.body?.cancel();
      return false;
    }
    const result = await response.json();
    return typeof result?.messageId === 'string' && result.messageId.trim().length > 0;
  } catch {
    // Provider errors may include personal data. Never expose them to clients or logs.
    return false;
  } finally {
    clearTimeout(timer);
  }
}
