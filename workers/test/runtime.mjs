// Real local workerd using the production modules. Credentials are synthetic
// and scoped to disposable test instances; no settings or account access.
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const HOST_SECRET = 'a'.repeat(64);
export const VIEWER_SECRET = 'b'.repeat(64);

export async function makeMiniflare({ hostSecret = HOST_SECRET, viewerSecret = VIEWER_SECRET, stunUrls, assets = false, port = 0, probe = false } = {}) {
  const options = convertV4MiniflareOptions({
    name: 'relay-test',
    host: '127.0.0.1', port,
    modules: await Promise.all(['worker', 'do', 'shared'].map(async (name) => ({
      type: 'ESModule', path: path.join(ROOT, `src/${name}.js`),
      contents: await readFile(path.join(ROOT, `src/${name}.js`), 'utf8') +
        (probe && name === 'worker' ? PROBE_CLASS : ''),
    }))),
    modulesRoot: ROOT,
    compatibilityDate: '2026-04-07',
    bindings: { HOST_SECRET: hostSecret, VIEWER_SECRET: viewerSecret,
      ...(stunUrls !== undefined ? { STUN_URLS: stunUrls } : {}) },
    durableObjects: { RELAY_STATE: { className: probe ? 'RelayStateProbe' : 'RelayState', useSQLite: true } },
    durableObjectsPersist: false,
    ...(assets ? { assets: { directory: path.resolve(ROOT, '../web'), binding: 'ASSETS',
      routerConfig: { has_user_worker: true, invoke_user_worker_ahead_of_assets: true } } } : {}),
  });
  return new Miniflare(options);
}

// Test-only observation/clock seam. Never included by Wrangler, and never
// reachable through the production Worker's HTTP route whitelist.
const PROBE_CLASS = `
export class RelayStateProbe extends RelayState {
  constructor(ctx, env) { super(ctx, env); this.instance = crypto.randomUUID(); }
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === '/__test/state') {
      if (url.searchParams.has('age')) {
        this.hostLastSeen = Date.now() - Number(url.searchParams.get('age'));
        this.saveHostAttachment();
      }
      return Response.json({ instance: this.instance, ready: this.hostReady, lastSeen: this.hostLastSeen });
    }
    return super.fetch(request);
  }
}
`;
