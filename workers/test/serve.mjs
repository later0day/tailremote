// Loopback-only workerd fixture for Swift and browser integration tests.
// It never connects to a Cloudflare account. Only synthetic test credentials.
import { makeMiniflare } from './runtime.mjs';
import http from 'node:http';
import { writeFile } from 'node:fs/promises';

const controlled = process.env.CF_TEST_CONTROL === '1';
const mf = await makeMiniflare({ assets: true, probe: controlled });
let control;
let controlURL;
if (controlled) {
  const namespace = await mf.getDurableObjectNamespace('RELAY_STATE');
  const stub = namespace.get(namespace.idFromName('singleton'));
  control = http.createServer(async (req, res) => {
    try {
      const response = await stub.fetch('http://test/__test' + req.url);
      res.writeHead(response.status, { 'Content-Type': 'application/json' });
      res.end(await response.text());
    } catch { res.writeHead(500); res.end('{}'); }
  });
  await new Promise(resolve => control.listen(0, '127.0.0.1', resolve));
  controlURL = 'http://127.0.0.1:' + control.address().port + '/';
}
const url = (await mf.ready).toString();
if (process.env.CF_TEST_READY_PATH) {
  await writeFile(process.env.CF_TEST_READY_PATH, JSON.stringify({ url, ...(controlURL ? { controlURL } : {}) }), { mode: 0o600 });
} else {
  console.log(`Local test Worker: ${url}`);
}
async function stop() { control?.close(); await mf.dispose(); process.exit(0); }
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
