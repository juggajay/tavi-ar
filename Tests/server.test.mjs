import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createTestServer, makeUSDZ } from '../Tools/tavi-double.mjs';

test('USDZ contains aligned, uncompressed, metre/Y-up geometry', () => {
  const file = makeUSDZ();
  assert.equal(file.readUInt32LE(0), 0x04034b50);
  assert.equal(file.readUInt16LE(8), 0);
  const offset = 30 + file.readUInt16LE(26) + file.readUInt16LE(28);
  assert.equal(offset % 64, 0);
  const size = file.readUInt32LE(18);
  const usd = file.subarray(offset, offset + size).toString('utf8');
  assert.match(usd, /^#usda 1.0/);
  assert.match(usd, /metersPerUnit = 1/);
  assert.match(usd, /upAxis = "Y"/);
  assert.equal((usd.match(/def Mesh/g) ?? []).length, 8);
  assert.equal(file.readUInt32LE(offset + size), 0x02014b50);
  assert.equal(file.readUInt32LE(file.length - 22), 0x06054b50);
});

test('contract double serves the manifest, USDZ, link, and diagnostics', async () => {
  const events = [];
  const server = createTestServer({onEvent: event => events.push(event)});
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    const response = await fetch(`${base}/manifest.json`);
    assert.equal(response.status, 200);
    const manifest = await response.json();
    assert.equal(manifest.version, 1);
    assert.equal(manifest.points.length, 4);
    const model = await fetch(new URL(manifest.model_url, `${base}/manifest.json`));
    assert.equal(model.status, 200);
    assert.equal(model.headers.get('content-type'), 'model/vnd.usdz+zip');
    assert.deepEqual(Buffer.from(await model.arrayBuffer()), makeUSDZ());
    const event = {at:'2026-01-01T00:00:00Z', event:'lock', detail:{}};
    assert.equal((await fetch(`${base}/log`, {method:'POST', body:JSON.stringify(event)})).status, 204);
    assert.deepEqual(events, [event]);
    assert.equal((await fetch(`${base}/log`, {method:'POST', body:'bad'})).status, 400);
    assert.equal((await fetch(`${base}/missing`)).status, 404);
    assert.match(await (await fetch(base)).text(), /taviar:\/\/open\?manifest=/);
  } finally {
    server.closeAllConnections();
    await new Promise((resolve, reject) => server.close(error => error ? reject(error) : resolve()));
  }
});
