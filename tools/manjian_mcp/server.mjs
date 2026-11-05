import { McpServer } from '@modelcontextprotocol/server';
import { serveStdio } from '@modelcontextprotocol/server/stdio';

import { tools } from './tools.mjs';

function toolResult(payload, isError = false) {
  return {
    isError,
    content: [{ type: 'text', text: JSON.stringify(payload) }],
    structuredContent: payload,
  };
}

function toolError(code, message) {
  return toolResult({ error: { code, message, details: {} } }, true);
}

function localEndpoint() {
  try {
    const url = new URL(process.env.MANJIAN_AGENT_URL ?? '');
    if (url.protocol === 'http:' && url.hostname === '127.0.0.1' && url.port &&
        url.pathname === '/' && !url.search && !url.hash && !url.username && !url.password) {
      return url;
    }
  } catch {
    // Return a structured setup error on call so discovery still works.
  }
  return null;
}

const endpoint = localEndpoint();
const token = process.env.MANJIAN_AGENT_TOKEN;

async function forward(name, args, cancellation) {
  if (!endpoint || !token) {
    return toolError(
      'configuration_required',
      'In Manjian, open Settings → Data & Accounts → Agent Access, enable access and copy the configuration into your MCP client.',
    );
  }
  let response;
  try {
    response = await fetch(new URL(`/v1/tools/${name}`, endpoint), {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(args),
      redirect: 'error',
      signal: AbortSignal.any([cancellation, AbortSignal.timeout(165_000)]),
    });
  } catch (error) {
    if (error?.name === 'TimeoutError') {
      return toolError('request_timeout', 'Manjian did not respond in time. Use the same requestId when retrying a commit.');
    }
    return toolError(
      'app_unavailable',
      'Start Manjian and enable Agent Access in Settings → Data & Accounts, then retry.',
    );
  }
  let body;
  try {
    body = await response.json();
  } catch {
    return toolError('invalid_response', 'The local listener did not return a Manjian JSON response.');
  }
  if (response.ok && body?.result && typeof body.result === 'object' && !Array.isArray(body.result)) {
    return toolResult(body.result);
  }
  if (!response.ok && typeof body?.error?.code === 'string' && typeof body.error.message === 'string') {
    return toolResult({ error: body.error }, true);
  }
  return toolError('invalid_response', 'The local listener did not return a Manjian tool result.');
}

serveStdio(() => {
  const server = new McpServer({ name: 'manjian', version: '1.0.0' });
  for (const [name, descriptor] of Object.entries(tools)) {
    server.registerTool(name, descriptor, (args, ctx) => forward(name, args, ctx.mcpReq.signal));
  }
  return server;
});
