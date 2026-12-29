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
  send(ws, frame) {
    if (frame.type === 'request' && this.nextHostDeadline) {
      frame = { ...frame, timeoutMs: this.nextHostDeadline };
      this.nextHostDeadline = null;
    }
    super.send(ws, frame);
  }
  async handleRelay(...args) {
    this.bodyStarted = (this.bodyStarted || 0) + 1;
    if (this.nextRequestDeadline) { args[2] = this.nextRequestDeadline; this.nextRequestDeadline = null; }
    return super.handleRelay(...args);
  }
  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname === '/__test/host-deadline') {
      this.nextHostDeadline = Number(url.searchParams.get('ms'));
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/request-deadline') {
      this.nextRequestDeadline = Number(url.searchParams.get('ms'));
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/cancel-request') {
      const viewerId = url.searchParams.get('viewerId');
      this.cancelRelayReservations(r => r.context.session.viewerId === viewerId, 499, 'Test client cancelled its request.');
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/expire' || url.pathname === '/__test/lease') {
      await this.loadState();
      const viewerId = url.searchParams.get('viewerId');
      for (const session of Object.values(this.sessions)) {
        if (session.viewerId !== viewerId) continue;
        session.expiresAt = Date.now() + (url.pathname.endsWith('/expire') ? -1 : Number(url.searchParams.get('ttlMs')));
        if (session.expiresAt > Date.now()) this.sendLease(session);
      }
      await this.ctx.storage.put('viewer:sessions', this.sessions);
      if (url.pathname.endsWith('/expire')) await this.alarm();
      else await this.scheduleAlarm();
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/legacy') {
      await this.loadState();
      for (const session of Object.values(this.sessions)) {
        if (session.viewerId === url.searchParams.get('viewerId')) delete session.revision;
      }
      await this.ctx.storage.put('viewer:sessions', this.sessions);
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/short-lease') {
      await this.loadState();
      for (const session of Object.values(this.sessions)) {
        if (session.viewerId === url.searchParams.get('viewerId')) {
          this.send(this.hostWs, { v: 2, type: 'viewer-lease', viewerId: session.viewerId,
            expiresAt: Date.now() + Number(url.searchParams.get('ttlMs')), ttlMs: Number(url.searchParams.get('ttlMs')) });
        }
      }
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/disconnect') {
      if (this.hostWs) this.dropHost(this.hostWs);
      return Response.json({ ok: true });
    }
    if (url.pathname === '/__test/state') {
      if (url.searchParams.has('age')) {
        this.hostLastSeen = Date.now() - Number(url.searchParams.get('age'));
        this.saveHostAttachment();
      }
      return Response.json({ instance: this.instance, ready: this.hostReady, lastSeen: this.hostLastSeen, bodyStarted: this.bodyStarted || 0,
        reservations: this.relayReservations.size, pending: this.pending.size });
    }
    return super.fetch(request);
  }
}
`;
