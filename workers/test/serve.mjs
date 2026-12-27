// Loopback-only workerd fixture for Swift and browser integration tests.
// It never connects to a Cloudflare account. Only synthetic test credentials.
import { makeMiniflare } from './runtime.mjs';
import { writeFile } from 'node:fs/promises';

const mf = await makeMiniflare({ assets: true });
const url = (await mf.ready).toString();
if (process.env.CF_TEST_READY_PATH) {
  await writeFile(process.env.CF_TEST_READY_PATH, JSON.stringify({ url }), { mode: 0o600 });
} else {
  console.log(`Local test Worker: ${url}`);
}
async function stop() { await mf.dispose(); process.exit(0); }
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
