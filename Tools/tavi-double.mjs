// A dependency-free contract double. It is for local testing, not a hosted service.
import http from 'node:http';
import https from 'node:https';
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let i = 0; i < 8; i++) crc = (crc >>> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function mesh(name, center, size) {
  const points = [];
  for (const [x, y, z] of [[-1,-1,-1],[1,-1,-1],[1,1,-1],[-1,1,-1],[-1,-1,1],[1,-1,1],[1,1,1],[-1,1,1]]) {
    points.push(`(${center[0]+x*size[0]/2}, ${center[1]+y*size[1]/2}, ${center[2]+z*size[2]/2})`);
  }
  return `def Mesh "${name}" {
    point3f[] points = [${points.join(', ')}]
    int[] faceVertexCounts = [4,4,4,4,4,4]
    int[] faceVertexIndices = [0,3,2,1,4,5,6,7,0,1,5,4,3,7,6,2,0,4,7,3,1,2,6,5]
    uniform token subdivisionScheme = "none"
    bool doubleSided = true
    color3f[] primvars:displayColor = [(0.85,0.55,0.22)]
  }`;
}

export function makeUSDZ() {
  let posts = '', rails = '', index = 0;
  for (const x of [0,3]) for (const z of [0,-2]) posts += mesh(`post_${index++}`, [x,1.2,z], [.09,2.4,.09]);
  for (const z of [0,-2]) rails += mesh(`rail_${index++}`, [1.5,2.4,z], [3.09,.14,.09]);
  for (const x of [0,3]) rails += mesh(`rail_${index++}`, [x,2.4,-1], [.09,.14,2.09]);
  const usd = Buffer.from(`#usda 1.0
(
    defaultPrim = "Frame"
    metersPerUnit = 1
    upAxis = "Y"
)
def Xform "Frame" {
    def Xform "Posts" { ${posts} }
    def Xform "Top_rails" { ${rails} }
}
`);
  // USDZ is an uncompressed ZIP; each payload starts at a 64-byte boundary.
  const name = Buffer.from('frame.usda');
  const padding = (64 - ((30 + name.length + 4) % 64)) % 64;
  const extra = Buffer.alloc(4 + padding);
  extra.writeUInt16LE(0x1986, 0); extra.writeUInt16LE(padding, 2);
  const crc = crc32(usd);
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(20, 4);
  local.writeUInt16LE(33, 12); // 1980-01-01, earliest ZIP date
  local.writeUInt32LE(crc, 14); local.writeUInt32LE(usd.length, 18); local.writeUInt32LE(usd.length, 22);
  local.writeUInt16LE(name.length, 26); local.writeUInt16LE(extra.length, 28);
  const centralOffset = local.length + name.length + extra.length + usd.length;
  const central = Buffer.alloc(46);
  central.writeUInt32LE(0x02014b50, 0); central.writeUInt16LE(20, 4); central.writeUInt16LE(20, 6);
  central.writeUInt16LE(33, 14);
  central.writeUInt32LE(crc, 16); central.writeUInt32LE(usd.length, 20); central.writeUInt32LE(usd.length, 24);
  central.writeUInt16LE(name.length, 28);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(1, 8); end.writeUInt16LE(1, 10);
  end.writeUInt32LE(central.length + name.length, 12); end.writeUInt32LE(centralOffset, 16);
  return Buffer.concat([local, name, extra, usd, central, name, end]);
}

export const manifest = {
  version: 1, title: 'Test 3 m × 2 m frame', model_url: './model.usdz', log_url: './log', units: 'm',
  points: [
    {id:'A', label:'First corner', at:[0,0,0]}, {id:'B', label:'Along the 3 m edge', at:[3,0,0]},
    {id:'C', label:'Opposite corner', at:[3,0,-2]}, {id:'D', label:'Along the 2 m edge', at:[0,0,-2]}
  ],
  outline: [[0,0,0],[3,0,0],[3,0,-2],[0,0,-2]],
  pieces: [{name:'Posts', entities:['Posts']}, {name:'Top rails', entities:['Top rails']}]
};

export function createTestServer({cert, key, origin, onEvent = () => {}} = {}) {
  if (Boolean(cert) !== Boolean(key)) throw new Error('Supply both a certificate and a key.');
  const usdz = makeUSDZ();
  const handler = (req, res) => {
    const path = new URL(req.url, 'http://localhost').pathname;
    res.setHeader('Cache-Control', 'no-store');
    if (req.method === 'GET' && path === '/manifest.json') {
      res.writeHead(200, {'Content-Type':'application/json'}); res.end(JSON.stringify(manifest));
    } else if (req.method === 'GET' && path === '/model.usdz') {
      res.writeHead(200, {'Content-Type':'model/vnd.usdz+zip', 'Content-Length':usdz.length}); res.end(usdz);
    } else if (req.method === 'POST' && path === '/log') {
      let body = '', length = 0;
      req.on('data', chunk => {
        length += chunk.length;
        if (length > 65536) { res.writeHead(413); res.end(); req.destroy(); }
        else body += chunk.toString('utf8');
      });
      req.on('end', () => {
        if (length > 65536) return;
        try {
          const event = JSON.parse(body);
          if (typeof event.at !== 'string' || typeof event.event !== 'string' || !event.detail || typeof event.detail !== 'object') throw new Error('Bad event');
          onEvent(event); res.writeHead(204); res.end();
        } catch { res.writeHead(400); res.end('Expected at, event and detail.'); }
      });
    } else if (req.method === 'GET' && path === '/') {
      const base = origin ?? `${cert ? 'https' : 'http'}://localhost:${res.socket.localPort}`;
      const link = `taviar://open?manifest=${encodeURIComponent(`${base}/manifest.json`)}`;
      const escaped = link.replaceAll('&','&amp;').replaceAll('"','&quot;');
      res.writeHead(200, {'Content-Type':'text/html; charset=utf-8'});
      res.end(`<!doctype html><meta name="viewport" content="width=device-width"><title>Tavi test</title><h1>Tavi test frame</h1><a href="${escaped}">Open in Tavi AR</a>`);
    } else { res.writeHead(404); res.end('Not found'); }
  };
  return cert ? https.createServer({cert, key}, handler) : http.createServer(handler);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const options = {};
  for (let i = 0; i < args.length; i += 2) {
    if (!['--host','--port','--cert','--key','--origin'].includes(args[i]) || !args[i+1]) throw new Error('Use --host, --port, --cert, --key, --origin with values.');
    options[args[i].slice(2)] = args[i+1];
  }
  const server = createTestServer({
    cert: options.cert ? fs.readFileSync(options.cert) : undefined,
    key: options.key ? fs.readFileSync(options.key) : undefined,
    origin: options.origin,
    onEvent: event => process.stdout.write(`${JSON.stringify(event)}\n`)
  });
  server.listen(Number(options.port ?? 8000), options.host ?? '127.0.0.1', () => {
    console.log(`Test double listening on ${options.host ?? '127.0.0.1'}:${server.address().port}`);
  });
}
