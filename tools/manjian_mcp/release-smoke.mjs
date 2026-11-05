import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

import { Client } from '@modelcontextprotocol/client';
import { StdioClientTransport } from '@modelcontextprotocol/client/stdio';

const executable = process.argv[2];
assert.ok(executable, 'Pass the standalone Release smoke Runner executable.');
const app = spawn(executable, [], { stdio: ['pipe', 'pipe', 'inherit'] });
const lines = createInterface({ input: app.stdout });
const deadline = setTimeout(() => app.kill(), 30_000);
const client = new Client({ name: 'manjian-release-smoke', version: '1.0.0' });
try {
  let endpoint;
  for await (const line of lines) {
    if (line.startsWith('MANJIAN_AGENT_SMOKE_FAILED ')) throw new Error(line);
    if (line.startsWith('MANJIAN_AGENT_SMOKE_READY ')) {
      endpoint = line.split(' ').at(-1);
      break;
    }
  }
  assert.match(endpoint ?? '', /^http:\/\/127\.0\.0\.1:\d+$/);
  await client.connect(new StdioClientTransport({
    command: process.execPath,
    args: [fileURLToPath(new URL('./server.mjs', import.meta.url))],
    env: {
      MANJIAN_AGENT_URL: endpoint,
      MANJIAN_AGENT_TOKEN: 'synthetic-release-smoke-token',
    },
  }));
  const { tools } = await client.listTools();
  assert.ok(tools.some(({ name }) => name === 'get_library_info'));
  const result = await client.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(result.isError, false);
  assert.equal(result.structuredContent.libraryId, 'release-smoke');
  console.log('Release Runner: stdio tool discovery and authenticated loopback request passed.');
} finally {
  await client.close();
  lines.close();
  app.stdin.end();
  if (app.exitCode === null && app.signalCode === null) await once(app, 'exit');
  clearTimeout(deadline);
}
