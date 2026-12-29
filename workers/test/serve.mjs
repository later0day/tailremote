// Loopback-only workerd fixture for Swift and browser integration tests.
// It never connects to a Cloudflare account. Only synthetic test credentials.
import { makeMiniflare } from './runtime.mjs';
import http from 'node:http';
import { writeFile, rename, rm } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';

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
  const readyPath = process.env.CF_TEST_READY_PATH;
  // The Swift fixtures use existence as the handshake. Publish only after the
  // complete record is closed, on the same filesystem as its final pathname.
  const pendingPath = `${readyPath}.${randomUUID()}.tmp`;
  try {
    await writeFile(pendingPath, JSON.stringify({ url, ...(controlURL ? { controlURL } : {}) }), { mode: 0o600, flag: 'wx' });
    await rename(pendingPath, readyPath);
  } finally {
    await rm(pendingPath, { force: true });
  }
} else {
  console.log(`Local test Worker: ${url}`);
}
let stopping;
function stop() {
  return stopping ??= (async () => { control?.close(); await mf.dispose(); process.exit(0); })();
}
// Native test owners can close their private stdin pipe and await disposal,
// without racing the dependency's process-wide signal exit hooks.
if (process.env.CF_TEST_SHUTDOWN_STDIN === '1') {
  process.stdin.once('end', () => { void stop(); });
  process.stdin.resume();
}
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
