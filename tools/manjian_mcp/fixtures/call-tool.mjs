import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';

import { Client } from '@modelcontextprotocol/client';
import { StdioClientTransport } from '@modelcontextprotocol/client/stdio';

const [name, json] = process.argv.slice(2);
assert.ok(name && json, 'Usage: node fixtures/call-tool.mjs TOOL JSON_ARGUMENTS');
const client = new Client({ name: 'manjian-business-smoke', version: '1.0.0' });
try {
  await client.connect(new StdioClientTransport({
    command: process.execPath,
    args: [fileURLToPath(new URL('../server.mjs', import.meta.url))],
    env: {
      MANJIAN_AGENT_URL: process.env.MANJIAN_AGENT_URL ?? '',
      MANJIAN_AGENT_TOKEN: process.env.MANJIAN_AGENT_TOKEN ?? '',
    },
  }));
  const { tools } = await client.listTools();
  assert.ok(tools.some((tool) => tool.name === name), 'Tool missing from MCP discovery.');
  const result = await client.callTool({ name, arguments: JSON.parse(json) });
  console.log(JSON.stringify({ isError: result.isError === true, result: result.structuredContent }));
} finally {
  await client.close();
}
