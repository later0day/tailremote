// RelayState Durable Object — the single coordination point for one
// TailRemote Cloudflare Direct deployment (one host Mac, its WSS uplink,
// and the authenticated viewer sessions).
//
// State layout:
//   storage: host status snapshot (sanitized), viewer sessions, login
//            rate-limit windows. Survives DO hibernation/restart.
//   memory:  the live host WebSocket (hibernatable), pending request map.
//   WebSocket attachment: { role: 'host' } so a DO reconstruct can tell
//            which socket is the host after hibernation.
//
// Invariants:
//  * A late event from a replaced (old) host socket can never corrupt new
//    state — every inbound frame is matched against the socket that is
//    *currently* registered as the host.
//  * hostReady only becomes true after a valid hello frame is received on
//    the connected socket (the Mac always sends hello first and waits for
//    the Worker's ready frame — contract §4.1).
//  * On host disconnect, per the contract (§4.1), viewer sessions are
//    revoked: pending viewer requests fail, and subsequent authenticated
//    viewer requests receive 401 authRequired so the web UI shows the
//    auth overlay again.
//  * Session memory lives in DO storage, never in Worker instance memory.

import { DurableObject } from 'cloudflare:workers';
import {
  PROTOCOL_VERSION,
  MAX_FRAME_BYTES,
  MAX_IN_FLIGHT,
  DEFAULT_TIMEOUT_MS,
  OFFER_TIMEOUT_MS,
  HEARTBEAT_INTERVAL_MS,
  HEARTBEAT_DEADLINE_MS,
  VIEWER_SESSION_TTL_MS,
  VIEWER_LEASE_MS,
  REVOCATION_TIMEOUT_MS,
  VIEWER_SESSION_RENEW_MS,
  MAX_VIEWER_SESSIONS,
  LOGIN_WINDOW_MS,
  MAX_LOGIN_FAILURES,
  MAX_LOGIN_TRACKED_IPS,
  COOKIE_NAME,
  DEFAULT_STUN_URLS,
  jsonError,
  jsonResponse,
  randomToken,
  sha256Hex,
  timingSafeEqualHex,
  sanitizeStatusSnapshot,
  isRelayablePath,
  byteLength,
} from './shared.js';

const STORE_KEY_STATUS = 'host:status';
const STORE_KEY_SESSIONS = 'viewer:sessions';
const STORE_KEY_LOGINS = 'viewer:logins';
const HOST_TAG = 'host';

export class RelayState extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.ctx = ctx;
    this.env = env;
    // Hibernation-safe host socket recovery: getWebSockets('host') returns
    // sockets tagged 'host' (attachWebSocket tags, not a wildcard — the
    // contract review item). The attachment records { role: 'host' }.
    this.hostWs = null;
    this.hostEpoch = null;
    this.revocations = new Map();
    this.hostReady = false;
    this.hostLastSeen = Date.now();
    for (const ws of this.ctx.getWebSockets(HOST_TAG)) {
      let attachment;
      try {
        attachment = ws.deserializeAttachment();
      } catch { /* not ours */ }
      if (attachment?.role === 'host' && attachment.active === true && attachment.protocol === PROTOCOL_VERSION && typeof attachment.epoch === 'string') {
        this.hostWs = ws;
        this.hostEpoch = attachment.epoch;
        this.hostReady = attachment.ready === true;
        this.hostLastSeen = attachment.lastSeen;
        break;
      }
    }
    this.pending = new Map(); // rid -> { resolve, timer, ws }
    // Count body reads and negotiating offers before the first await.
    this.relayReservations = new Map();
    this.sessions = null;
    this.loginFailures = null;
    this.hostStatus = undefined;
    this.ctx.blockConcurrencyWhile(async () => {
      await this.loadState();
      await this.scheduleAlarm();
    });
  }

  // Sessions/login state lives in DO storage (survives hibernation and
  // restarts); memory copies are only a cache.
  async loadState() {
    if (this.sessions) return;
    const [sessions, logins, status] = await Promise.all([
      this.ctx.storage.get(STORE_KEY_SESSIONS),
      this.ctx.storage.get(STORE_KEY_LOGINS),
      this.ctx.storage.get(STORE_KEY_STATUS),
    ]);
    this.sessions = sessions || {};
    this.loginFailures = logins || {};
    this.hostStatus = status ?? null;
  }

  // ------------------------------------------------------------------ HTTP

  async fetch(request) {
    const url = new URL(request.url);
    const clientIP = request.headers.get('x-relay-client-ip') || '127.0.0.1';
    await this.loadState();

    if (url.pathname === '/api/relay/host') {
      return this.handleHostUpgrade(request);
    }
    if (url.pathname === '/api/relay/config') {
      // Public: web-mode / STUN-only configuration. Contains no secrets.
      let stunUrls = DEFAULT_STUN_URLS;
      if (typeof this.env.STUN_URLS === 'string' && this.env.STUN_URLS.trim()) {
        const parsed = this.env.STUN_URLS.split(',').map((s) => s.trim()).filter(Boolean);
        // STUN-only: reject turn/turns BEFORE any filtering (contract §8).
        if (parsed.some((u) => /^turns?:/i.test(u))) {
          return jsonError('TURN is not allowed in Cloudflare Direct mode.', 500);
        }
        if (parsed.length) stunUrls = parsed;
      }
      return jsonResponse({ mode: 'cloudflare', stunUrls });
    }
    if (url.pathname === '/api/relay/login') {
      return this.handleLogin(request, clientIP);
    }
    if (url.pathname === '/api/relay/logout') {
      return this.requireSession(request, () => this.handleLogout(request));
    }
    if (url.pathname === '/api/relay/host-status') {
      return this.requireSession(request, (session) =>
        jsonResponse(this.hostStatusSnapshot(session.viewerId)));
    }
    if (url.pathname === '/api/relay/offer') {
      return this.requireSession(request, (session, context) =>
        this.handleRelay(request, session, OFFER_TIMEOUT_MS, undefined, context));
    }
    if (url.pathname.startsWith('/api/relay/sessions/')) {
      const native = '/api/sessions' + url.pathname.slice('/api/relay/sessions'.length);
      if (!isRelayablePath(native)) return jsonError('Not found.', 404);
      if (request.method === 'POST' || request.method === 'DELETE') {
        return this.requireSession(request, (session, context) =>
          this.handleRelay(request, session, DEFAULT_TIMEOUT_MS, native, context));
      }
      return jsonError('Method not allowed.', 405);
    }
    return jsonError('Not found.', 404);
  }

  // ----------------------------------------------------------- host (WSS)

  async handleHostUpgrade(request) {
    // The Worker already verified the Bearer HOST_SECRET digest before
    // forwarding the upgrade here; roles can never swap because the viewer
    // secret only works on /api/relay/login.
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    this.attachHost(server);
    return new Response(null, { status: 101, webSocket: client });
  }

  attachHost(ws) {
    // Replace any previous host connection: fail its pending requests and
    // drop it FIRST, so a late event from the old socket can never touch
    // the new state.
    if (this.hostWs && this.hostWs !== ws) this.dropHost(this.hostWs);
    this.hostWs = ws;
    this.hostEpoch = crypto.randomUUID();
    this.hostReady = false; // until a valid hello arrives on this socket
    this.hostLastSeen = Date.now();
    this.ctx.acceptWebSocket(ws, [HOST_TAG]);
    this.saveHostAttachment();
    this.ctx.waitUntil(this.scheduleAlarm());
  }

  saveHostAttachment() {
    this.hostWs?.serializeAttachment({
      role: 'host', active: true, protocol: PROTOCOL_VERSION, epoch: this.hostEpoch, ready: this.hostReady, lastSeen: this.hostLastSeen,
    });
  }

  dropHost(ws, revokeViewers = true) {
    if (ws !== this.hostWs) return; // stale callbacks cannot revoke a new host
    this.cancelRelayReservations(r => r.context.ws === ws, 503, 'Host disconnected.');
    try { ws.serializeAttachment({ role: 'host', active: false }); } catch { /* closed */ }
    this.pending.forEach((entry, rid) => {
      if (entry.ws === ws) this.failPending(rid, 502, 'Host disconnected.');
    });
    if (this.hostWs === ws) {
      this.hostWs = null;
      this.hostEpoch = null;
      this.hostReady = false;
    }
    try { ws.close(1000, 'host disconnected'); } catch { /* already closed */ }
    this.failRevocations(ws);
    if (revokeViewers) this.ctx.waitUntil(this.revokeViewerSessions());
  }

  // Contract §4.1: when the host drops, viewer sessions are terminated —
  // the web UI receives 401 authRequired on its next request and shows the
  // auth overlay (the doc's showAuth path). Media sessions die with the
  // host anyway; the viewer must re-authenticate and reconnect.
  async revokeViewerSessions() {
    this.cancelRelayReservations(() => true, 401, 'Viewer authorization revoked.');
    if (!this.sessions) await this.loadState();
    if (!this.sessions || Object.keys(this.sessions).length === 0) return;
    this.sessions = {};
    await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
  }

  hostStatusSnapshot(viewerId) {
    const base = this.hostStatus || {};
    return { ...base, hostOnline: this.hostReady, viewerId };
  }

  async handleHostFrame(ws, obj) {
    if (ws !== this.hostWs) return; // late event from a replaced socket
    this.hostLastSeen = Date.now();
    this.saveHostAttachment();
    switch (obj.type) {
      case 'hello': {
        // hello must never contain a secret; the upgrade already
        // authenticated the host. Respond ready and store the snapshot.
        // hello is what flips hostReady — until then the host is connected
        // but not "online" for viewers.
        const snapshot = sanitizeStatusSnapshot(obj.status);
        this.hostStatus = { ...snapshot, hostOnline: true };
        await this.ctx.storage.put(STORE_KEY_STATUS, this.hostStatus);
        if (ws !== this.hostWs) return;
        this.hostReady = true;
        this.saveHostAttachment();
        this.send(ws, { v: PROTOCOL_VERSION, type: 'ready' });
        return;
      }
      case 'status': {
        if (!this.hostReady) return; // status before hello is out of contract
        this.hostStatus = { ...sanitizeStatusSnapshot(obj.status), hostOnline: true };
        await this.ctx.storage.put(STORE_KEY_STATUS, this.hostStatus);
        return;
      }
      case 'revoked': {
        const entry = this.revocations.get(obj.revocationId);
        if (!entry || entry.ws !== ws || entry.epoch !== this.hostEpoch || entry.viewerId !== obj.viewerId) {
          this.dropHost(ws);
          return;
        }
        clearTimeout(entry.timer);
        this.revocations.delete(obj.revocationId);
        entry.resolve(true);
        return;
      }
      case 'response': {
        const entry = this.pending.get(obj.rid);
        if (!entry || entry.ws !== ws) return; // unknown or stale rid
        if (!this.isActive(entry.context)) {
          this.failPending(obj.rid, 401, 'Viewer authorization expired.');
          return;
        }
        clearTimeout(entry.timer);
        this.pending.delete(obj.rid);
        entry.resolve({
          status: Number.isInteger(obj.status) && obj.status >= 200 && obj.status < 600 ? obj.status : 502,
          body: obj.body,
        });
        return;
      }
      case 'error': {
        const entry = obj.rid ? this.pending.get(obj.rid) : null;
        if (entry && entry.ws === ws) {
          clearTimeout(entry.timer);
          this.pending.delete(obj.rid);
          entry.resolve({ status: 502, body: { error: sanitizeMessage(obj.message), code: obj.code } });
        }
        return;
      }
      case 'pong': {
        return;
      }
      case 'ping': {
        this.send(ws, { v: PROTOCOL_VERSION, type: 'pong', t: obj.t });
        return;
      }
      default:
        this.send(ws, {
          v: PROTOCOL_VERSION, type: 'error',
          code: 'unknown-type', message: 'Unknown frame type.',
        });
        this.dropHost(ws);
    }
  }

  // -------------------------------------------------------- viewer APIs

  async handleLogin(request, clientIP) {
    const failures = this.pruneLoginWindow(clientIP, Date.now());
    if (failures.count >= MAX_LOGIN_FAILURES) {
      return jsonError('Too many attempts. Try again in a minute.', 429, 'rate-limited');
    }
    let body;
    try {
      body = await readJsonBody(request);
    } catch (err) {
      if (err.status) return jsonError(err.message, err.status);
      return jsonError('Invalid JSON body.', 400);
    }
    const password = typeof body?.password === 'string' ? body.password : '';
    if (!this.env.VIEWER_SECRET || !password) {
      await this.recordLoginFailure(clientIP, failures, Date.now());
      return jsonError('Incorrect access key.', 401, 'authRequired');
    }
    // Digest-then-constant-time compare; partial or full credentials never
    // enter URLs or logs.
    const ok = timingSafeEqualHex(await sha256Hex(password), await sha256Hex(this.env.VIEWER_SECRET));
    if (!ok) {
      await this.recordLoginFailure(clientIP, failures, Date.now());
      return jsonError('Incorrect access key.', 401, 'authRequired');
    }
    delete this.loginFailures[clientIP];
    await this.ctx.storage.put(STORE_KEY_LOGINS, this.loginFailures);

    const now = Date.now();
    const viewerId = randomToken(16);
    const token = randomToken(32);
    this.sessions[token] = {
      viewerId,
      revision: crypto.randomUUID(),
      ip: clientIP,
      createdAt: now,
      expiresAt: now + VIEWER_SESSION_TTL_MS,
      sessionIds: [],
    };
    // Enforce the concurrent viewer session cap (oldest first).
    const tokens = Object.keys(this.sessions)
      .sort((a, b) => this.sessions[a].createdAt - this.sessions[b].createdAt);
    while (tokens.length > MAX_VIEWER_SESSIONS) {
      const evict = tokens.shift();
      if (!await this.revokeSession(evict)) {
        delete this.sessions[token];
        await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
        return jsonError('Host revocation was not confirmed. Reconnect and try again.', 503, 'revocation-unconfirmed');
      }
    }
    await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
    return jsonResponse({ viewerId }, 200, {
      'Set-Cookie': `${COOKIE_NAME}=${token}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=${Math.floor(VIEWER_SESSION_TTL_MS / 1000)}`,
    });
  }

  pruneLoginWindow(clientIP, now) {
    const entry = this.loginFailures[clientIP];
    if (!entry) return { count: 0 };
    if (now - entry.windowStart > LOGIN_WINDOW_MS) {
      delete this.loginFailures[clientIP];
      return { count: 0 };
    }
    return entry;
  }

  async recordLoginFailure(clientIP, entry, now) {
    if (!entry.windowStart || now - entry.windowStart > LOGIN_WINDOW_MS) {
      entry = { count: 0, windowStart: now };
    }
    entry.count += 1;
    this.loginFailures[clientIP] = entry;
    // Bound the tracked-IP table so it cannot grow unbounded.
    if (Object.keys(this.loginFailures).length > MAX_LOGIN_TRACKED_IPS) {
      const keys = Object.keys(this.loginFailures)
        .sort((a, b) => (this.loginFailures[a].windowStart || 0) - (this.loginFailures[b].windowStart || 0));
      for (const k of keys.slice(0, Math.ceil(MAX_LOGIN_TRACKED_IPS / 4))) delete this.loginFailures[k];
    }
    await this.ctx.storage.put(STORE_KEY_LOGINS, this.loginFailures);
  }

  async handleLogout(request) {
    try { await readJsonBody(request); }
    catch (err) { return jsonError(err.message, err.status || 400); }
    const token = sessionTokenFrom(request);
    if (!token) return jsonResponse({ ok: true });
    const confirmed = await this.revokeSession(token);
    return jsonResponse(confirmed ? { ok: true } : { error: 'Host revocation was not confirmed.', code: 'revocation-unconfirmed' }, confirmed ? 200 : 503, {
      'Set-Cookie': `${COOKIE_NAME}=; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=0`,
    });
  }

  async requireSession(request, handler) {
    const token = sessionTokenFrom(request);
    if (!token) return jsonError('Authentication required.', 401, 'authRequired');
    const session = this.sessions[token];
    if (!session) return jsonError('Authentication required.', 401, 'authRequired');
    const now = Date.now();
    if (typeof session.revision !== 'string' || session.expiresAt <= now) {
      await this.revokeSession(token);
      return jsonError('Session expired.', 401, 'authRequired');
    }
    const context = { token, session, revision: session.revision, ws: this.hostWs, epoch: this.hostEpoch };
    // Renew both the server-side expiry and the browser cookie together.
    let renew = false;
    if (session.expiresAt - now < VIEWER_SESSION_RENEW_MS) {
      session.expiresAt = now + VIEWER_SESSION_TTL_MS;
      await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
      renew = true;
    }
    if (!this.isActive(context, false)) return jsonError('Authentication required.', 401, 'authRequired');
    if (this.isActive(context)) this.sendLease(session, context.ws);
    const response = await handler(session, context);
    if (renew && this.sessions[token] === session) {
      response.headers.set('Set-Cookie', `${COOKIE_NAME}=${token}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=${Math.floor(VIEWER_SESSION_TTL_MS / 1000)}`);
    }
    return response;
  }

  // Relay a whitelisted request to the host over its WSS uplink.
  async handleRelay(request, session, timeoutMs, nativePathOverride, context) {
    if (!this.hostReady || !this.hostWs) {
      return jsonError('Host is not connected.', 503, 'host-offline');
    }
    if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
    if (this.relayReservations.size >= MAX_IN_FLIGHT) {
      return jsonError('Too many requests in flight.', 429, 'busy');
    }
    const url = new URL(request.url);
    let path = nativePathOverride || url.pathname.replace(/^\/api\/relay(?=\/api\/|$)/, '');
    if (path === '/api/relay/offer') path = '/api/offer';
    if (!isRelayablePath(path, request.method)) return jsonError('Not relayable.', 400);
    const sessionMatch = /^\/api\/sessions\/([^/]+)(?:\/(audio|stream|display))?$/.exec(path);
    const sessionId = sessionMatch ? decodeURIComponent(sessionMatch[1]) : null;
    if (sessionMatch && !this.ownsMediaSession(session, sessionId)) {
      return jsonError('Session belongs to another viewer.', 403, 'session-forbidden');
    }
    const offer = path === '/api/offer';
    const reservedOffers = [...this.relayReservations.values()].filter(r => r.offer && r.context.session === session).length;
    if (offer && (session.sessionIds.length + reservedOffers >= 8)) {
      return jsonError('Too many media sessions for this viewer.', 429, 'media-limit');
    }
    const rid = crypto.randomUUID();
    const reservation = { context, offer, abort: new AbortController() };
    this.relayReservations.set(rid, reservation);
    const cancel = (status, message) => {
      if (reservation.abort.signal.aborted) return;
      reservation.abort.abort(Object.assign(new Error(message), { status }));
      if (this.pending.has(rid)) {
        this.failPending(rid, status, message);
        if (this.isActive(context)) this.send(context.ws,
          { v: PROTOCOL_VERSION, type: 'error', rid, code: 'timeout', message: 'Viewer request cancelled.' });
      }
    };
    reservation.cancel = cancel;
    const timer = setTimeout(() => cancel(504, 'Timed out waiting for host.'), timeoutMs);
    const onAbort = () => cancel(499, 'Viewer request cancelled.');
    request.signal.addEventListener('abort', onAbort, { once: true });
    if (request.signal.aborted) onAbort();
    try {
      let body;
      try {
        body = await readJsonBody(request, reservation.abort.signal);
      } catch (err) {
        if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
        if (err.status) return jsonError(err.message, err.status);
        return jsonError('Invalid JSON body.', 400);
      }
      if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');

      // Media session ownership: a session id is usable ONLY by the viewer
      // whose successful /api/offer response created it (bound below). A
      // fresh viewer with no bound sessions gets 403 and the request is
      // NEVER forwarded to the host — no first-use adoption.
      if (sessionMatch && !this.ownsMediaSession(session, sessionId)) {
        return jsonError('Session belongs to another viewer.', 403, 'session-forbidden');
      }

      const frame = {
        v: PROTOCOL_VERSION,
        type: 'request',
        rid,
        viewerId: session.viewerId,
        method: request.method,
        path,
        timeoutMs,
      };
      if (body !== undefined) frame.body = body;

      if (byteLength(JSON.stringify(frame)) > MAX_FRAME_BYTES) return jsonError('Request frame too large.', 413);
      // Body reads yield: keep the original authorization and host epoch fence.
      if (!this.hostWs || !this.hostReady) return jsonError('Host is not connected.', 503, 'host-offline');
      if (reservation.abort.signal.aborted) return jsonError('Viewer request cancelled.', reservation.abort.signal.reason.status);

      if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
      const ws = context.ws;
      this.sendLease(session, ws);
      const result = await new Promise((resolve) => {
        this.pending.set(rid, { resolve, ws, viewerId: session.viewerId, context });
        this.send(ws, frame);
      });
      if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
      if (result.status >= 200 && result.status < 300 && ws === this.hostWs) {
        if (offer) {
          if (!this.bindMediaSession(session, result.body?.sessionID, reservation)) {
            this.dropHost(ws); // never leave a successful unmanageable RTC
            return jsonError('Invalid host offer response.', 502);
          }
          await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
        }
      }
      if (sessionMatch && request.method === 'DELETE' &&
          ((result.status >= 200 && result.status < 300) || result.status === 404)) {
        // Only this viewer's already-bound ID can reach the native DELETE.
        session.sessionIds = session.sessionIds.filter((id) => id !== sessionId);
        await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
        if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
        if (result.status === 404) return new Response(null, { status: 204, headers: { 'Cache-Control': 'no-store' } });
      }
      if (result.status === 502 && !this.hostWs) {
        return jsonError('Host is not connected.', 503, 'host-offline');
      }
      if (!this.isActive(context)) return jsonError('Authentication required.', 401, 'authRequired');
      // 204/304 responses must not carry a body.
      if (result.status === 204 || result.status === 304) {
        return new Response(null, { status: result.status, headers: { 'Cache-Control': 'no-store' } });
      }
      return jsonResponse(result.body ?? {}, result.status);
    } finally {
      clearTimeout(timer);
      request.signal.removeEventListener('abort', onAbort);
      this.relayReservations.delete(rid);
    }
  }

  cancelRelayReservations(predicate, status, message) {
    for (const [rid, reservation] of this.relayReservations) {
      if (!predicate(reservation)) continue;
      reservation.cancel(status, message);
      this.relayReservations.delete(rid);
    }
  }

  isActive(context, requireHost = true) {
    return !!context && this.sessions[context.token] === context.session &&
      context.session.revision === context.revision && context.session.expiresAt > Date.now() &&
      (!requireHost || (this.hostReady && context.ws === this.hostWs && context.epoch === this.hostEpoch));
  }

  sendLease(session, ws = this.hostWs) {
    const now = Date.now();
    const ttlMs = Math.min(VIEWER_LEASE_MS, Math.floor(session.expiresAt - now));
    if (ws && ws === this.hostWs && this.hostReady && ttlMs > 0) {
      this.send(ws, { v: PROTOCOL_VERSION, type: 'viewer-lease', viewerId: session.viewerId,
        expiresAt: now + ttlMs, ttlMs });
    }
  }

  async revokeSession(token) {
    const session = this.sessions[token];
    if (!session) return true;
    const ws = this.hostWs, epoch = this.hostEpoch;
    // Invalidate immediately, before any storage/network await.
    delete this.sessions[token];
    this.cancelRelayReservations(r => r.context.session === session, 401, 'Viewer authorization revoked.');
    for (const [rid, entry] of this.pending) {
      if (entry.viewerId === session.viewerId) this.failPending(rid, 401, 'Viewer authorization revoked.');
    }
    await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
    if (!ws || !this.hostReady || ws !== this.hostWs || epoch !== this.hostEpoch) return false;
    // A new host cannot acknowledge cleanup of the old host's P2P media.
    if (this.revocations.size >= MAX_VIEWER_SESSIONS) { this.dropHost(ws); return false; }
    const id = crypto.randomUUID();
    const confirmed = await new Promise(resolve => {
      const timer = setTimeout(() => {
        this.revocations.delete(id);
        resolve(false);
      }, REVOCATION_TIMEOUT_MS);
      this.revocations.set(id, { viewerId: session.viewerId, ws, epoch, resolve, timer });
      this.send(ws, { v: PROTOCOL_VERSION, type: 'revoke', revocationId: id, viewerId: session.viewerId });
    });
    if (!confirmed && ws === this.hostWs) this.dropHost(ws);
    return confirmed;
  }

  failRevocations(ws) {
    for (const [id, entry] of this.revocations) {
      if (entry.ws !== ws) continue;
      clearTimeout(entry.timer);
      this.revocations.delete(id);
      entry.resolve(false);
    }
  }

  ownsMediaSession(session, sessionId) {
    // Strict: only sessions created by this viewer's successful offer.
    // No fallback adoption of unknown ids (contract review item 2).
    return Array.isArray(session.sessionIds) && session.sessionIds.includes(sessionId);
  }

  bindMediaSession(session, sessionId, reservation) {
    if (!reservation.offer || !this.isActive(reservation.context) || reservation.abort.signal.aborted ||
        typeof sessionId !== 'string' || !sessionId || sessionId.length > 128 ||
        session.sessionIds.includes(sessionId) || session.sessionIds.length >= 8) return false;
    reservation.offer = false;
    session.sessionIds.push(sessionId);
    return true;
  }

  // ---------------------------------------------------- WebSocket events

  async webSocketMessage(ws, message) {
    if (ws !== this.hostWs) return;
    if (typeof message !== 'string' && !(message instanceof ArrayBuffer)) {
      this.dropHost(ws);
      return;
    }
    const text = typeof message === 'string' ? message : new TextDecoder().decode(message);
    // Frame limit is measured in UTF-8 BYTES, including the request
    // envelope — not string length (contract review item 5).
    if (byteLength(text) > MAX_FRAME_BYTES) {
      // Oversized frame: drop the connection per contract.
      this.dropHost(ws);
      return;
    }
    let obj;
    try {
      obj = JSON.parse(text);
    } catch {
      this.send(ws, { v: PROTOCOL_VERSION, type: 'error', code: 'bad-json', message: 'Malformed frame.' });
      this.dropHost(ws);
      return;
    }
    if (obj?.v !== PROTOCOL_VERSION || typeof obj.type !== 'string') {
      this.send(ws, { v: PROTOCOL_VERSION, type: 'error', code: 'bad-version', message: 'Unsupported protocol version.' });
      this.dropHost(ws);
      return;
    }
    if ((obj.type === 'revoked' && (typeof obj.revocationId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(obj.revocationId) || typeof obj.viewerId !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(obj.viewerId))) ||
        (['hello', 'status'].includes(obj.type) && !isObject(obj.status)) ||
        (['ping', 'pong'].includes(obj.type) && !Number.isFinite(obj.t)) ||
        (obj.type === 'response' && (typeof obj.rid !== 'string' ||
          !Number.isInteger(obj.status) || obj.status < 200 || obj.status > 599 ||
          (obj.body !== undefined && !isObject(obj.body))))) {
      this.send(ws, { v: PROTOCOL_VERSION, type: 'error', code: 'bad-frame', message: 'Malformed frame.' });
      this.dropHost(ws);
      return;
    }
    await this.loadState();
    await this.handleHostFrame(ws, obj);
  }

  async webSocketClose(ws) {
    if (ws === this.hostWs) {
      this.pending.forEach((entry, rid) => {
        if (entry.ws === ws) this.failPending(rid, 502, 'Host disconnected.');
      });
      this.hostWs = null;
      this.hostEpoch = null;
      this.hostReady = false;
      this.failRevocations(ws);
      // Contract §4.1: host down → viewer sessions revoked (see
      // revokeViewerSessions). Media sessions die with the host; viewers
      // re-authenticate when the host returns.
      try { ws.serializeAttachment({ role: 'host', active: false }); } catch { /* closed */ }
      await this.revokeViewerSessions();
    }
    try { ws.close(); } catch { /* already closed */ }
  }

  async webSocketError(ws) {
    await this.webSocketClose(ws);
  }

  failPending(rid, status, message) {
    const entry = this.pending.get(rid);
    if (!entry) return;
    clearTimeout(entry.timer);
    this.pending.delete(rid);
    const code = status === 401 ? 'authRequired' : status === 504 ? 'host-timeout' :
      status === 499 ? 'request-cancelled' : 'host-disconnected';
    entry.resolve({ status, body: { error: message, code } });
  }

  send(ws, obj) {
    try { ws.send(JSON.stringify(obj)); } catch { /* socket gone; close handler cleans up */ }
  }

  // Alarm sweeps: heartbeat deadline, viewer session expiry, login windows.
  // Alarms survive DO eviction/restart, so the heartbeat deadline is
  // enforced even across hibernation.
  async alarm() {
    await this.loadState();
    const now = Date.now();
    if (this.hostWs && now - this.hostLastSeen > HEARTBEAT_DEADLINE_MS) {
      this.dropHost(this.hostWs);
    } else if (this.hostWs) {
      this.send(this.hostWs, { v: PROTOCOL_VERSION, type: 'ping', t: now });
    }
    let changed = false;
    for (const token of Object.keys(this.sessions)) {
      const session = this.sessions[token];
      if (!session) continue;
      if (session.expiresAt <= now) {
        await this.revokeSession(token);
        changed = true;
      } else {
        this.sendLease(session);
      }
    }
    for (const ip of Object.keys(this.loginFailures)) {
      if (now - (this.loginFailures[ip].windowStart || 0) > LOGIN_WINDOW_MS) {
        delete this.loginFailures[ip];
        changed = true;
      }
    }
    if (changed) {
      await this.ctx.storage.put(STORE_KEY_SESSIONS, this.sessions);
      await this.ctx.storage.put(STORE_KEY_LOGINS, this.loginFailures);
    }
    await this.scheduleAlarm();
  }

  async scheduleAlarm() {
    const candidates = [
      Date.now() + HEARTBEAT_INTERVAL_MS,
      this.hostWs ? this.hostLastSeen + HEARTBEAT_DEADLINE_MS : Infinity,
      ...Object.values(this.sessions || {}).map((s) => s.expiresAt),
      Date.now() + HEARTBEAT_DEADLINE_MS,
    ];
    const next = Math.max(Date.now() + 1, Math.min(...candidates.filter((t) => Number.isFinite(t))));
    const scheduled = await this.ctx.storage.getAlarm();
    // Reconstructing a hibernated DO must not postpone an existing sweep.
    if (scheduled !== null && scheduled <= next) return;
    await this.ctx.storage.setAlarm(next);
  }
}

function sessionTokenFrom(request) {
  const header = request.headers.get('Cookie') || '';
  for (const part of header.split(';')) {
    const eq = part.indexOf('=');
    if (eq > 0 && part.slice(0, eq).trim() === COOKIE_NAME) {
      const value = part.slice(eq + 1).trim();
      return /^[A-Za-z0-9_-]{16,128}$/.test(value) ? value : null;
    }
  }
  return null;
}

function sanitizeMessage(message) {
  const text = typeof message === 'string' ? message : '';
  return text.slice(0, 200);
}

async function readJsonBody(request, signal) {
  if (signal?.aborted) throw signal.reason;
  const reader = request.body?.getReader();
  if (!reader) return undefined;
  let rejectAbort;
  const aborted = new Promise((_, reject) => { rejectAbort = reject; });
  const onAbort = () => {
    void reader.cancel().catch(() => {});
    rejectAbort(signal.reason);
  };
  signal?.addEventListener('abort', onAbort, { once: true });
  if (signal?.aborted) onAbort();
  const chunks = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await Promise.race([reader.read(), aborted]);
      if (signal?.aborted) throw signal.reason;
      if (done) break;
      size += value.byteLength;
      if (size > MAX_FRAME_BYTES) {
        await reader.cancel();
        const err = new Error('Request body too large.');
        err.status = 413;
        throw err;
      }
      chunks.push(value);
    }
  } finally {
    signal?.removeEventListener('abort', onAbort);
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  const text = new TextDecoder().decode(bytes);
  // UTF-8 byte limit, not character length.
  if (byteLength(text) > MAX_FRAME_BYTES) {
    const err = new Error('Request body too large.');
    err.status = 413;
    throw err;
  }
  if (!text) return undefined;
  const contentType = (request.headers.get('Content-Type') || '').split(';')[0].trim().toLowerCase();
  if (contentType !== 'application/json') {
    const err = new Error('JSON content type required.');
    err.status = 415;
    throw err;
  }
  try {
    const body = JSON.parse(text);
    if (!isObject(body)) throw new Error('Expected a JSON object.');
    return body;
  } catch {
    const err = new Error('Invalid JSON body.');
    err.status = 400;
    throw err;
  }
}

function isObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}
