import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { request } from 'node:http';
import { createInterface } from 'node:readline';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { Client } from '@modelcontextprotocol/client';
import { StdioClientTransport } from '@modelcontextprotocol/client/stdio';

const serverPath = fileURLToPath(new URL('../server.mjs', import.meta.url));
const fixturePath = fileURLToPath(new URL('./http_fixture.dart', import.meta.url));

async function startClient(t, endpoint, token) {
  const client = new Client({ name: 'manjian-transport-test', version: '1.0.0' });
  t.after(() => client.close());
  await client.connect(new StdioClientTransport({
    command: process.execPath,
    args: [serverPath],
    env: {
      MANJIAN_AGENT_URL: endpoint,
      MANJIAN_AGENT_TOKEN: token,
    },
  }));
  return client;
}

function post(endpoint, { headers, body = '{}' } = {}) {
  return new Promise((resolve, reject) => {
    const req = request(new URL('/v1/tools/get_library_info', endpoint), {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(body),
        Authorization: 'Bearer fixture-before',
        ...headers,
      },
    }, async (res) => {
      try {
        let data = '';
        for await (const chunk of res) data += chunk;
        resolve({ status: res.statusCode, payload: JSON.parse(data) });
      } catch (error) {
        reject(error);
      }
    });
    req.on('error', reject);
    req.end(body);
  });
}

test('SDK stdio discovery and calls through the production loopback transport', { timeout: 20_000 }, async (t) => {
  const app = spawn(process.env.DART ?? 'dart', [fixturePath], {
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  const lines = createInterface({ input: app.stdout });
  const messages = lines[Symbol.asyncIterator]();
  async function readFixtureLine() {
    const { value, done } = await messages.next();
    assert.equal(done, false, 'The Dart HTTP fixture exited before replying.');
    return value;
  }
  t.after(() => {
    lines.close();
    app.stdin.end();
    app.kill();
  });
  const endpoint = await readFixtureLine();
  assert.match(endpoint, /^http:\/\/127\.0\.0\.1:\d+$/);
  const client = await startClient(t, endpoint, 'fixture-before');
  const { tools } = await client.listTools();
  assert.equal(tools.length, 51);
  assert.ok(tools.some(({ name }) => name === 'commit_imports'));
  assert.ok(tools.some(({ name }) => name === 'undo_operation'));
  assert.equal(tools.find(({ name }) => name === 'list_annotations')?.annotations.readOnlyHint, true);
  for (const name of ['get_personal_review', 'get_reading_statistics']) {
    assert.equal(tools.find((tool) => tool.name === name)?.annotations.readOnlyHint, true);
  }
  const info = await client.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(info.isError, false);
  assert.equal(info.structuredContent.libraryId, 'fixture-library');
  assert.equal(info.structuredContent.capabilityVersion, 5);
  const workflowInput = { workflow: 'kindleSend', documentId: 'stable-document' };
  const workflow = await client.callTool({ name: 'open_workflow', arguments: workflowInput });
  assert.deepEqual(workflow.structuredContent.verifiedInput, workflowInput);
  const invalidWorkflow = await client.callTool({
    name: 'open_workflow', arguments: { workflow: 'kindleSend' },
  });
  assert.equal(invalidWorkflow.isError, true);
  const staleInput = await client.callTool({
    name: 'change_annotation', arguments: { action: 'trash', annotationId: 'note' },
  });
  assert.equal(staleInput.isError, true);

  const reviewInput = {
    targetType: 'publication', targetId: 'stable-volume', libraryId: 'fixture-library',
  };
  const review = await client.callTool({ name: 'get_personal_review', arguments: reviewInput });
  assert.deepEqual(review.structuredContent.verifiedInput, reviewInput);
  const statisticsInput = { seriesId: 'stable-series', libraryId: 'fixture-library' };
  const statistics = await client.callTool({ name: 'get_reading_statistics', arguments: statisticsInput });
  assert.deepEqual(statistics.structuredContent.verifiedInput, statisticsInput);
  const unsupportedTarget = await client.callTool({
    name: 'get_personal_review', arguments: { ...reviewInput, targetType: 'document' },
  });
  assert.equal(unsupportedTarget.isError, true);
  const attemptedWrite = await client.callTool({
    name: 'get_personal_review', arguments: { ...reviewInput, rating: 9 },
  });
  assert.equal(attemptedWrite.isError, true);

  const arguments_ = {
    sourceId: 'fixture-source',
    accountId: 'fixture-account',
    files: [{ fsid: '9223372036854775807', volumeNumber: 1 }],
  };
  const preview = await client.callTool({ name: 'preview_imports', arguments: arguments_ });
  assert.equal(preview.isError, false);
  assert.deepEqual(preview.structuredContent.verifiedInput, arguments_);
  const artbooks = {
    ...arguments_,
    defaults: { publicationType: 'artbook', title: 'Verified artbook', sortOrder: 7 },
    files: [
      { fsid: '101', publicationGroup: 'same-artbook', edition: '台版' },
      { fsid: '102', publicationGroup: 'same-artbook', edition: '日版' },
    ],
  };
  const artworkPreview = await client.callTool({ name: 'preview_imports', arguments: artbooks });
  assert.equal(artworkPreview.isError, false);
  assert.deepEqual(artworkPreview.structuredContent.verifiedInput, artbooks);
  const invalid = await client.callTool({
    name: 'preview_imports',
    arguments: { ...arguments_, files: [{ fsid: 123 }] },
  });
  assert.equal(invalid.isError, true);
  const failure = await client.callTool({ name: 'get_series', arguments: { seriesId: 'missing' } });
  assert.equal(failure.isError, true);
  assert.equal(failure.structuredContent.error.code, 'not_found');

  assert.equal((await post(endpoint, { headers: { Host: 'rebind.example' } })).status, 403);
  assert.equal((await post(endpoint, { headers: { Origin: 'http://127.0.0.1' } })).status, 403);
  assert.equal((await post(endpoint, { headers: { Authorization: 'Bearer wrong' } })).status, 401);
  assert.equal((await post(endpoint, { body: '[]' })).status, 400);

  app.stdin.write('revoke\n');
  assert.equal(await readFixtureLine(), 'revoked');
  const revoked = await client.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(revoked.structuredContent.error.code, 'unauthorized');
  const refreshed = await startClient(t, endpoint, 'fixture-after');
  const valid = await refreshed.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(valid.structuredContent.libraryId, 'fixture-library');

  app.stdin.write('close\n');
  assert.equal(await readFixtureLine(), 'closed');
  const closed = await refreshed.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(closed.structuredContent.error.code, 'app_unavailable');
});

test('invalid endpoint config can discover tools and reports setup guidance', async (t) => {
  const client = await startClient(t, 'http://example.invalid:17383', 'unused');
  const { tools } = await client.listTools();
  assert.equal(tools.length, 51);
  const result = await client.callTool({ name: 'get_library_info', arguments: {} });
  assert.equal(result.structuredContent.error.code, 'configuration_required');
});
