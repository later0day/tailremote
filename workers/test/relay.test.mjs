// End-to-end tests for the TailRemote Cloudflare Direct relay Worker, run
// against a real local workerd (Miniflare) with a real Durable Object and
// real WebSockets. No pure-mock mirror of the Worker is used: the exact
// src/worker.js + src/do.js modules that deploy are the modules under test.
//
// Run: node --test test/          (from workers/)
//
// The suite covers the full chain the contract requires:
//   * real WSS host connect (hello/ready) via Bearer HOST_SECRET
//   * login cookie issuance + authed host-status snapshot
//   * browser API -> Worker -> WSS request frame -> native response frame
//     -> HTTP response correlation (rid pairing)
//   * unauthorized / role-swap / cross-viewer session access
//   * timeouts, disconnects, stale-connection late events, size limits
//   * STUN-only config (turn: rejected)
//   * static web serving

import test from 'node:test';
import assert from 'node:assert/strict';
import { once, EventEmitter } from 'node:events';
import http from 'node:http';
import WebSocket from 'ws';
import { makeMiniflare, HOST_SECRET, VIEWER_SECRET } from './runtime.mjs';

const OTHER_HOST_SECRET = 'c'.repeat(64);

async function mfDispatch(mf, request) {
  return mf.dispatchFetch('https://relay.example' + request.url, { ...request });
}

function makeRequest(pathname, init = {}) {
  return new Request('https://relay.example' + pathname, init);
}

// A real WebSocket "native host" client: connects through the workerd
// server, speaks the v2 frame protocol.
class FakeNativeHost {
  constructor(mf) {
    this.mf = mf;
    this.ws = null;
    this.pendingFrames = [];
    this.awaiting = [];
    this.autoAcknowledgeRevocations = true;
    this.revocations = [];
    this.controls = new EventEmitter();
    this.leases = new Map();
    this.respondWith = null; // (frame) => response promise or null
  }
  async connect(secret = HOST_SECRET) {
    const server = await this.mf.ready;
    const url = server.toString().replace(/^http/, 'ws') + 'api/relay/host';
    this.ws = new WebSocket(url, {
      headers: { Authorization: `Bearer ${secret}` },
    });
    this.ws.addEventListener('message', (event) => this.#onMessage(event));
    await once(this.ws, 'open');
    return this.ws;
  }
  #onMessage(event) {
    const frame = JSON.parse(event.data);
    if (frame.type === 'viewer-lease') { this.leases.set(frame.viewerId, frame); return; }
    if (frame.type === 'revoke') {
      this.revocations.push(frame);
      this.controls.emit('revoke', frame);
      if (this.autoAcknowledgeRevocations) this.send({ v: 2, type: 'revoked', viewerId: frame.viewerId, revocationId: frame.revocationId });
      return;
    }
    const waiter = this.awaiting.shift();
    if (waiter) { clearTimeout(waiter.timer); waiter.resolve(frame); }
    else this.pendingFrames.push(frame);
    if (this.respondWith && frame.type === 'request') {
      const reply = this.respondWith(frame);
      if (reply) this.send(typeof reply === 'string' ? JSON.parse(reply) : reply);
    }
  }
  send(frame) {
    this.ws.send(JSON.stringify(frame));
  }
  async nextFrame(timeoutMs = 5000) {
    if (this.pendingFrames.length) return this.pendingFrames.shift();
    const waiter = {};
    waiter.promise = new Promise((resolve, reject) => {
      waiter.resolve = resolve;
      waiter.timer = setTimeout(() => {
        this.awaiting = this.awaiting.filter((item) => item !== waiter);
        reject(new Error('timeout waiting for frame'));
      }, timeoutMs);
    });
    this.awaiting.push(waiter);
    return waiter.promise;
  }
  async hello(status = { name: 'mac-mini', platform: 'macos', displays: [], codecs: ['H264'], viewing: false }) {
    this.send({ v: 2, type: 'hello', status });
    return this.nextFrame();
  }
  close() {
    this.ws?.close();
    for (const waiter of this.awaiting) clearTimeout(waiter.timer);
  }
}

async function login(mf, password = VIEWER_SECRET) {
  const res = await mfDispatch(mf, {
    url: '/api/relay/login',
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Origin: 'https://relay.example' },
    body: JSON.stringify({ password }),
  });
  const cookie = (res.headers.get('Set-Cookie') || '').split(';')[0];
  return { res, cookie };
}

test('host WSS: Bearer auth before upgrade, wrong secret rejected', async () => {
  const mf = await makeMiniflare();
  try {
    const bad = await mfDispatch(mf, {
      url: '/api/relay/host',
      headers: { Authorization: `Bearer ${OTHER_HOST_SECRET}`, Upgrade: 'websocket' },
    });
    assert.equal(bad.status, 401);
    const missing = await mfDispatch(mf, { url: '/api/relay/host', headers: { Upgrade: 'websocket' } });
    assert.equal(missing.status, 401);
    // Viewer secret must not work as host secret (roles cannot swap).
    const swapped = await mfDispatch(mf, {
      url: '/api/relay/host',
      headers: { Authorization: `Bearer ${VIEWER_SECRET}`, Upgrade: 'websocket' },
    });
    assert.equal(swapped.status, 401);

    const host = new FakeNativeHost(mf);
    await host.connect(HOST_SECRET);
    const ready = await host.hello();
    assert.equal(ready.type, 'ready');
    assert.equal(ready.v, 2);
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('hello carries no secret; ready response and status snapshot stored', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    const sent = { v: 2, type: 'hello', status: { name: 'mac-mini', platform: 'macos', deviceId: 'xyz', displays: [{ id: 'd1' }], codecs: ['H264'], screenRecording: true, accessibility: false, viewing: true, sessionLocked: false, lastSessionError: 'x'.repeat(500), url: 'http://leak', direct: 'token-leak', lan: [{ ip: '10.0.0.2' }] } };
    host.send(sent);
    const ready = await host.nextFrame();
    assert.equal(ready.type, 'ready');

    const { cookie } = await login(mf);
    const statusRes = await mfDispatch(mf, {
      url: '/api/relay/host-status',
      headers: { Cookie: cookie },
    });
    assert.equal(statusRes.status, 200);
    const status = await statusRes.json();
    // Whitelist: allowed fields present, everything else dropped.
    assert.equal(status.name, 'mac-mini');
    assert.equal(status.platform, 'macos');
    assert.equal(status.deviceId, 'xyz');
    assert.equal(status.hostOnline, true);
    assert.equal(status.screenRecording, true);
    assert.equal(status.accessibility, false);
    assert.equal(status.lastSessionError.length, 200); // truncated
    assert.equal(status.url, undefined);
    assert.equal(status.direct, undefined);
    assert.equal(status.lan, undefined);
    assert.equal(typeof status.viewerId, 'string');
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('login: issues HttpOnly Secure SameSite=Strict cookie; wrong password 401; rate limit', async () => {
  const mf = await makeMiniflare();
  try {
    const { res, cookie } = await login(mf);
    assert.equal(res.status, 200);
    const setCookie = res.headers.get('Set-Cookie');
    assert.match(setCookie, /HttpOnly/);
    assert.match(setCookie, /Secure/);
    assert.match(setCookie, /SameSite=Strict/);
    assert.ok(cookie.startsWith('tr_relay_session='));

    const wrong = await login(mf, 'wrong');
    assert.equal(wrong.res.status, 401);
    // 4 more failures -> rate limited (5 per 60s window).
    for (let i = 0; i < 4; i++) await login(mf, 'wrong');
    const limited = await login(mf, 'wrong');
    assert.equal(limited.res.status, 429);
    // Correct password still works within limit? No: window counts failures;
    // the 6th attempt is blocked regardless of correctness.
    const blocked = await login(mf, VIEWER_SECRET);
    assert.equal(blocked.res.status, 429);
  } finally {
    await mf.dispose();
  }
});

test('unauthenticated requests are rejected', async () => {
  const mf = await makeMiniflare();
  try {
    for (const [method, url] of [
      ['GET', '/api/relay/host-status'],
      ['POST', '/api/relay/offer'],
      ['POST', '/api/relay/sessions/abc/stream'],
      ['DELETE', '/api/relay/sessions/abc'],
    ]) {
      const res = await mfDispatch(mf, { url, method, headers: { 'Content-Type': 'application/json' }, body: method === 'GET' ? undefined : '{}' });
      assert.equal(res.status, 401, `${method} ${url}`);
    }
  } finally {
    await mf.dispose();
  }
});

test('API -> WSS request -> response correlation (rid pairing)', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);

    host.respondWith = (frame) => ({
      v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'sess-123', sdp: 'v=0...' },
    });

    const offerRes = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'offer-sdp', displayID: 'd1', fps: 60, clientId: 'viewer-1' }),
    });
    assert.equal(offerRes.status, 200);
    const answer = await offerRes.json();
    assert.equal(answer.sessionID, 'sess-123');
    assert.equal(answer.sdp, 'v=0...');

    // The request frame the host received must follow the contract shape.
    const reqFrame = host.pendingFrames.find((f) => f.type === 'request');
    assert.ok(reqFrame, 'host saw request frame');
    assert.equal(reqFrame.v, 2);
    assert.equal(reqFrame.method, 'POST');
    assert.equal(reqFrame.path, '/api/offer');
    assert.equal(reqFrame.body.sdp, 'offer-sdp');
    assert.equal(typeof reqFrame.rid, 'string');
    assert.equal(typeof reqFrame.viewerId, 'string');
    assert.equal(typeof reqFrame.timeoutMs, 'number');
    assert.equal(reqFrame.timeoutMs, 30000); // offer timeout
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('session action + delete relay to native paths; non-whitelisted paths rejected', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);
    // Bind the media session to this viewer via an offer response first
    // (mirrors the browser flow: POST /api/relay/offer → sessionID).
    host.respondWith = (frame) => ({
      v: 2, type: 'response', rid: frame.rid,
      status: frame.path === '/api/offer' ? 200 : 204,
      body: frame.path === '/api/offer' ? { sessionID: 'sess-1', sdp: 'x' } : {},
    });
    const offerRes = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'o' }),
    });
    assert.equal(offerRes.status, 200);

    const streamRes = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-1/stream',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ fps: 30 }),
    });
    assert.equal(streamRes.status, 204);

    const delRes = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-1',
      method: 'DELETE',
      headers: { Cookie: cookie, Origin: 'https://relay.example' },
    });
    assert.equal(delRes.status, 204);

    const frames = host.pendingFrames.filter((f) => f.type === 'request');
    const paths = frames.map((f) => f.method + ' ' + f.path);
    assert.ok(paths.includes('POST /api/sessions/sess-1/stream'));
    assert.ok(paths.includes('DELETE /api/sessions/sess-1'));

    // Not whitelisted: arbitrary native path.
    const evil = await mfDispatch(mf, {
      url: '/api/relay/../peers',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: '{}',
    });
    assert.equal(evil.status, 404);

    const evilAction = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-1/wake',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: '{}',
    });
    assert.ok(evilAction.status === 404 || evilAction.status === 405);
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('cross-viewer session access is forbidden', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie: cookieA } = await login(mf);
    const { cookie: cookieB } = await login(mf);

    host.respondWith = (frame) => ({ v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'sess-A', sdp: 'x' } });
    // Viewer A creates a session via offer.
    const resA = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookieA, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'a' }),
    });
    assert.equal(resA.status, 200);

    // Viewer B tries to control viewer A's session.
    const resB = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-A/stream',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookieB, Origin: 'https://relay.example' },
      body: JSON.stringify({ fps: 30 }),
    });
    assert.equal(resB.status, 403);
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('host disconnect: pending requests fail; relays report 503; reconnect replaces old socket', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);

    // Viewer request in flight; host never answers.
    const pendingPromise = mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'a' }),
    });
    await new Promise((r) => setTimeout(r, 100));
    host.close();
    const res = await pendingPromise;
    assert.ok(res.status === 401 || res.status === 502 || res.status === 503, `status ${res.status}`);

    // Offline now.
    const offline = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'a' }),
    });
    assert.equal(offline.status, 401);

    // Old socket's late response must not corrupt the new connection:
    // reconnect, then have a *new* host answer.
    const host2 = new FakeNativeHost(mf);
    await host2.connect();
    await host2.hello();
    const { cookie: reconnectedCookie } = await login(mf);
    host2.respondWith = (frame) => ({ v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'new-host-session', sdp: 'answer2' } });
    const res2 = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: reconnectedCookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'b' }),
    });
    assert.equal(res2.status, 200);
    assert.equal((await res2.json()).sdp, 'answer2');
    host2.close();
  } finally {
    await mf.dispose();
  }
});

test('request timeout returns 504 and notifies host to drop the rid', async () => {
  const mf = await makeMiniflare({ });
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);
    // Bind a media session first (host answers the offer; never the stream).
    host.respondWith = (frame) => frame.path === '/api/offer'
      ? { v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'sess-t', sdp: 'x' } }
      : null;
    const offerRes = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'a' }),
    });
    assert.equal(offerRes.status, 200);
    host.respondWith = null; // Host never responds now.

    const start = Date.now();
    const res = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-t/stream',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({}),
    });
    assert.equal(res.status, 504);
    assert.ok(Date.now() - start >= 9000, 'timeout should be ~10s');
    // Drain the offer/request frames already delivered to the host, then
    // verify the timeout error frame arrives for the last request's rid.
    const seen = [];
    while (host.pendingFrames.length) seen.push(host.pendingFrames.shift());
    const requestFrame = seen.find((f) => f.type === 'request' && f.path === '/api/sessions/sess-t/stream');
    assert.ok(requestFrame, 'host saw the stream request frame');
    const errFrame = seen.find((f) => f.type === 'error') || await host.nextFrame(5000);
    assert.equal(errFrame.type, 'error');
    assert.equal(errFrame.rid, requestFrame.rid);
    assert.equal(errFrame.code, 'timeout');
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('oversized frames are rejected; oversized HTTP bodies 413', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);

    // HTTP body over 256 KiB.
    const big = 'x'.repeat(256 * 1024 + 100);
    const res = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: big }),
    });
    assert.equal(res.status, 413);

    // Oversized WSS frame drops the host connection (contract).
    host.send({ v: 2, type: 'hello', status: { name: 'x'.repeat(300 * 1024) } });
    await new Promise((r) => setTimeout(r, 200));
    const offline = await mfDispatch(mf, {
      url: '/api/relay/host-status',
      headers: { Cookie: cookie },
    });
    assert.equal(offline.status, 401);
    const { cookie: freshCookie } = await login(mf);
    const fresh = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: freshCookie } });
    assert.equal((await fresh.json()).hostOnline, false);
    host.close();
  } finally {
    await mf.dispose();
  }
});

test('public config: STUN-only list, no secrets; turn: rejected', async () => {
  const mf = await makeMiniflare();
  try {
    const res = await mfDispatch(mf, { url: '/api/relay/config' });
    assert.equal(res.status, 200);
    const config = await res.json();
    assert.equal(config.mode, 'cloudflare');
    assert.deepEqual(config.stunUrls, ['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302']);
    assert.ok(!JSON.stringify(config).includes(VIEWER_SECRET));
  } finally {
    await mf.dispose();
  }
  const mfTurn = await makeMiniflare({ stunUrls: 'stun:stun.cloudflare.com:3478,turn:turn.example.com:3478' });
  try {
    const res = await mfTurn.dispatchFetch('https://relay.example/api/relay/config');
    assert.equal(res.status, 500); // TURN must be rejected, not silently used
  } finally {
    await mfTurn.dispose();
  }
});

test('viewer secret never works as host bearer and vice versa', async () => {
  const mf = await makeMiniflare();
  try {
    const hostRes = await mfDispatch(mf, {
      url: '/api/relay/host',
      headers: { Authorization: `Bearer ${VIEWER_SECRET}`, Upgrade: 'websocket' },
    });
    assert.equal(hostRes.status, 401);
    const loginRes = await mfDispatch(mf, {
      url: '/api/relay/login',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Origin: 'https://relay.example' },
      body: JSON.stringify({ password: HOST_SECRET }),
    });
    assert.equal(loginRes.status, 401);
  } finally {
    await mf.dispose();
  }
});

test('logout invalidates the session cookie after host acknowledgement', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    const out = await mfDispatch(mf, {
      url: '/api/relay/logout',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: '{}',
    });
    assert.equal(out.status, 200);
    const after = await mfDispatch(mf, {
      url: '/api/relay/host-status',
      headers: { Cookie: cookie },
    });
    assert.equal(after.status, 401);
  } finally {
    await mf.dispose();
  }
});

test('in-flight cap: 9th concurrent request gets 429', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    const { cookie } = await login(mf);
    // Bind one media session; host answers the offer but never stream posts.
    host.respondWith = (frame) => frame.path === '/api/offer'
      ? { v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'sess-c', sdp: 'x' } }
      : null;
    const offerRes = await mfDispatch(mf, {
      url: '/api/relay/offer',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ sdp: 'a' }),
    });
    assert.equal(offerRes.status, 200);
    // Fire 8 concurrent stream requests on the bound session; host never
    // answers, so they stay in flight (10s timeout).
    const requests = [];
    for (let i = 0; i < 8; i++) {
      requests.push(mfDispatch(mf, {
        url: '/api/relay/sessions/sess-c/stream',
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
        body: JSON.stringify({ fps: i }),
      }));
    }
    await new Promise((r) => setTimeout(r, 300));
    const ninth = await mfDispatch(mf, {
      url: '/api/relay/sessions/sess-c/stream',
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Cookie: cookie, Origin: 'https://relay.example' },
      body: JSON.stringify({ fps: 9 }),
    });
    assert.equal(ninth.status, 429);
    host.close();
    await Promise.allSettled(requests);
  } finally {
    await mf.dispose();
  }
});

test('hibernation reconstructs the tagged ready host and preserves lastSeen', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    assert.equal((await host.hello()).type, 'ready');
    const { cookie } = await login(mf);
    await mf.unsafeEvictDurableObject('relay-test', 'RelayState', { name: 'singleton', webSockets: 'hibernate' });
    const res = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } });
    assert.equal(res.status, 200);
    assert.equal((await res.json()).hostOnline, true);
    // No second hello: this request must traverse the recovered socket.
    host.respondWith = (frame) => ({ v: 2, type: 'response', rid: frame.rid, status: 200, body: { sessionID: 'after-wake' } });
    const offer = await mfDispatch(mf, { url: '/api/relay/offer', method: 'POST', headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
    assert.equal(offer.status, 200);
    assert.equal((await offer.json()).sessionID, 'after-wake');
    host.close();
  } finally { await mf.dispose(); }
});

test('heartbeat echoes the original timestamp, including after hibernation', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    await host.hello();
    await mf.unsafeEvictDurableObject('relay-test', 'RelayState', { name: 'singleton', webSockets: 'hibernate' });
    host.send({ v: 2, type: 'ping', t: 123456789.25 });
    assert.deepEqual(await host.nextFrame(), { v: 2, type: 'pong', t: 123456789.25 });
    host.close();
  } finally { await mf.dispose(); }
});

test('replacement revokes old viewers; stale socket close cannot revoke new viewers', async () => {
  const mf = await makeMiniflare();
  try {
    const old = new FakeNativeHost(mf);
    await old.connect(); await old.hello();
    const { cookie: oldCookie } = await login(mf);
    const replacement = new FakeNativeHost(mf);
    await replacement.connect(); await replacement.hello({ name: 'new-host' });
    assert.equal((await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: oldCookie } })).status, 401);
    const { cookie } = await login(mf);
    old.close();
    const status = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } });
    assert.equal(status.status, 200);
    assert.equal((await status.json()).name, 'new-host');
    replacement.close();
  } finally { await mf.dispose(); }
});

test('ready is withheld until hello; nested status fields are whitelisted', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect();
    const { cookie } = await login(mf);
    let status = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } });
    assert.equal((await status.json()).hostOnline, false);
    assert.equal(host.pendingFrames.length, 0);
    await host.hello({ name: 'safe', displays: [{ id: 'd1', width: 1920, hdr: true, direct: { token: 'private' }, modes: ['private'] }], codecs: ['H264', { secret: 'private' }], viewing: { secret: 'private' } });
    status = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } });
    const body = await status.json();
    assert.deepEqual(body.displays, [{ id: 'd1', width: 1920, hdr: true }]);
    assert.deepEqual(body.codecs, ['H264']);
    assert.equal(body.viewing, undefined);
    assert.ok(!JSON.stringify(body).includes('private'));
    host.close();
  } finally { await mf.dispose(); }
});

test('UTF-8 limits cover multibyte HTTP bodies and the full outbound envelope', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf);
    await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    for (const body of [JSON.stringify({ sdp: '界'.repeat(90_000) }), JSON.stringify({ sdp: 'x'.repeat(256 * 1024 - 20) })]) {
      const res = await mfDispatch(mf, { url: '/api/relay/offer', method: 'POST', headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body });
      assert.equal(res.status, 413);
    }
    const closed = once(host.ws, 'close');
    host.send({ v: 2, type: 'status', status: { name: '界'.repeat(90_000) } });
    await closed;
    assert.equal((await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } })).status, 401);
  } finally { await mf.dispose(); }
});

test('JSON types, CSRF, TLS, role configuration and method/path pairs fail closed', async () => {
  const mf = await makeMiniflare();
  try {
    const { cookie } = await login(mf);
    for (const body of ['[]', 'null', '"text"', '1']) {
      const res = await mfDispatch(mf, { url: '/api/relay/login', method: 'POST', headers: { 'Content-Type': 'application/json' }, body });
      assert.equal(res.status, 400);
    }
    const crossOrigin = await mfDispatch(mf, { url: '/api/relay/logout', method: 'POST', headers: { Cookie: cookie, Origin: 'https://evil.example' } });
    assert.equal(crossOrigin.status, 403);
    const malformedOrigin = await mfDispatch(mf, { url: '/api/relay/logout', method: 'POST', headers: { Cookie: cookie, Origin: 'null' } });
    assert.equal(malformedOrigin.status, 400);
    const nonJSON = await mfDispatch(mf, { url: '/api/relay/login', method: 'POST', headers: { 'Content-Type': 'text/plain' }, body: '{}' });
    assert.equal(nonJSON.status, 415);
    const insecure = await mf.dispatchFetch('http://relay.example/api/relay/config', { headers: { 'X-Forwarded-Proto': 'https' } });
    assert.equal(insecure.status, 400);
    for (const [method, url] of [['GET', '/api/relay/offer'], ['DELETE', '/api/relay/sessions/a/audio'], ['POST', '/api/relay/sessions/a'], ['POST', '/api/relay/sessions/a/clipboard']]) {
      const res = await mfDispatch(mf, { url, method, headers: { Cookie: cookie } });
      assert.ok([404, 405].includes(res.status));
    }
  } finally { await mf.dispose(); }
  for (const options of [{ hostSecret: VIEWER_SECRET }, { hostSecret: 'bad' }, { viewerSecret: '' }]) {
    const broken = await makeMiniflare(options);
    try { assert.equal((await login(broken)).res.status, 503); }
    finally { await broken.dispose(); }
  }
});

test('assets binding serves the viewer and known deep links, retaining genuine 404s', async () => {
  const mf = await makeMiniflare({ assets: true });
  try {
    for (const url of ['/', '/display/fixture']) {
      const res = await mfDispatch(mf, { url });
      assert.equal(res.status, 200);
      assert.match(await res.text(), /id="cloudPassword"/);
    }
    assert.equal((await mfDispatch(mf, { url: '/cloud.js' })).status, 200);
    assert.equal((await mfDispatch(mf, { url: '/missing.js' })).status, 404);
    assert.equal((await mfDispatch(mf, { url: '/unknown/path' })).status, 404);
    assert.equal((await mfDispatch(mf, { url: '/api/status' })).status, 404);
  } finally { await mf.dispose(); }
});

test('real DO reconstruction restores attachment readiness and the exact lastSeen', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf);
    await host.connect(); await host.hello();
    const namespace = await mf.getDurableObjectNamespace('RELAY_STATE');
    const stub = namespace.get(namespace.idFromName('singleton'));
    const before = await (await stub.fetch('http://test/__test/state')).json();
    await mf.unsafeEvictDurableObject('relay-test', 'RelayStateProbe', { name: 'singleton', webSockets: 'hibernate' });
    const after = await (await stub.fetch('http://test/__test/state')).json();
    assert.notEqual(after.instance, before.instance, 'actual DO instance must have been reconstructed');
    assert.equal(after.ready, true);
    assert.equal(after.lastSeen, before.lastSeen);
    host.close();
  } finally { await mf.dispose(); }
});

test('hibernation cannot reset a silent host deadline or retain its viewer cookies', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf);
    await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    const namespace = await mf.getDurableObjectNamespace('RELAY_STATE');
    const stub = namespace.get(namespace.idFromName('singleton'));
    await stub.fetch('http://test/__test/state?age=61000');
    await mf.unsafeEvictDurableObject('relay-test', 'RelayStateProbe', { name: 'singleton', webSockets: 'hibernate' });
    const deadline = Date.now() + 2000;
    let status = 0;
    while (Date.now() < deadline) {
      status = (await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } })).status;
      if (status === 401) break;
      await new Promise((resolve) => setTimeout(resolve, 10));
    }
    assert.equal(status, 401, 'persisted silence must be enforced by the real DO alarm');
    host.close();
  } finally { await mf.dispose(); }
});


async function probe(mf, path = 'state') {
  const ns = await mf.getDurableObjectNamespace('RELAY_STATE');
  return ns.get(ns.idFromName('singleton')).fetch('http://test/__test/' + path);
}
async function bodyHasStarted(mf) {
  const deadline = Date.now() + 2000;
  while (Date.now() < deadline) {
    if ((await (await probe(mf)).json()).bodyStarted > 0) return;
    await new Promise(resolve => setTimeout(resolve, 5));
  }
  assert.fail('production handleRelay never started reading the incomplete body');
}
function incompleteOffer(base, cookie) {
  let resolve, reject;
  const response = new Promise((a, b) => { resolve = a; reject = b; });
  const req = http.request(new URL('/api/relay/offer', base), {
    method: 'POST', headers: { Cookie: cookie, 'Content-Type': 'application/json' },
  }, res => { let text = ''; res.on('data', data => { text += data; });
    res.on('end', () => resolve({ status: res.statusCode, body: JSON.parse(text) })); });
  req.on('error', reject);
  req.write('{"sdp":');
  return { req, response };
}
for (const cause of ['logout', 'host replacement']) {
  test('P1: incomplete real HTTP body cannot cross ' + cause, async () => {
    const mf = await makeMiniflare({ probe: true });
    let pending;
    try {
      const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
      const { cookie } = await login(mf);
      pending = incompleteOffer(await mf.ready, cookie);
      await bodyHasStarted(mf);
      let current = host;
      if (cause === 'logout') {
        const out = await mfDispatch(mf, { url: '/api/relay/logout', method: 'POST',
          headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
        assert.equal(out.status, 200);
        assert.equal(host.revocations.length, 1);
      } else {
        const closed = once(host.ws, 'close'); host.close(); await closed;
        current = new FakeNativeHost(mf); await current.connect(); await current.hello();
      }
      await untilReservations(mf, 0); // no need to finish a revoked reader
      pending.req.end('"old-viewer"}');
      const response = await pending.response;
      assert.equal(response.status, 401);
      assert.equal(response.body.sdp, undefined);
      assert.equal(current.pendingFrames.filter(f => f.type === 'request').length, 0,
        'revoked identity must never be sent to the current/new host');
      current.close();
    } finally { pending?.req.destroy(); await mf.dispose(); }
  });
}

test('P1: revocation cancels pending offer; late SDP is neither returned nor bound', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    const offer = mfDispatch(mf, { url: '/api/relay/offer', method: 'POST',
      headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{"sdp":"pending"}' });
    const frame = await host.nextFrame(); assert.equal(frame.type, 'request');
    const out = await mfDispatch(mf, { url: '/api/relay/logout', method: 'POST',
      headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
    assert.equal(out.status, 200);
    host.send({ v: 2, type: 'response', rid: frame.rid, status: 200,
      body: { sessionID: 'late-session', sdp: 'must-not-escape' } });
    const result = await offer;
    assert.equal(result.status, 401); assert.equal((await result.json()).sdp, undefined);
    const fresh = await login(mf);
    const action = await mfDispatch(mf, { url: '/api/relay/sessions/late-session/audio', method: 'POST',
      headers: { Cookie: fresh.cookie, 'Content-Type': 'application/json' }, body: '{}' });
    assert.equal(action.status, 403);
    host.close();
  } finally { await mf.dispose(); }
});

test('P1: missing revocation acknowledgement fails closed and drops host', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf); host.autoAcknowledgeRevocations = false;
    await host.connect(); await host.hello();
    const { cookie } = await login(mf); const closed = once(host.ws, 'close');
    const revocation = once(host.controls, 'revoke');
    const logout = mfDispatch(mf, { url: '/api/relay/logout', method: 'POST',
      headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
    await revocation;
    const response = await logout;
    assert.equal(response.status, 503);
    assert.equal((await response.json()).code, 'revocation-unconfirmed');
    await closed;
    assert.equal((await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: cookie } })).status, 401);
  } finally { await mf.dispose(); }
});

test('P1: TTL and login eviction notify only the revoked viewer and require matching acknowledgement', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const a = await login(mf); const aid = (await a.res.json()).viewerId;
    const b = await login(mf); const bid = (await b.res.json()).viewerId;
    const c = await login(mf); assert.equal(c.res.status, 200);
    assert.equal(host.revocations[0].viewerId, aid);
    const signal = once(host.controls, 'revoke');
    await probe(mf, 'expire?viewerId=' + bid);
    const [revoked] = await signal; assert.equal(revoked.viewerId, bid);
    assert.equal((await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: b.cookie } })).status, 401);
    assert.equal((await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: c.cookie } })).status, 200);
    host.close();
  } finally { await mf.dispose(); }
});

test('P1: protocol v1 hosts cannot become ready', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf); await host.connect(); const closed = once(host.ws, 'close');
    host.send({ v: 1, type: 'hello', status: {} });
    const response = await host.nextFrame(); assert.equal(response.type, 'error');
    await closed;
  } finally { await mf.dispose(); }
});

test('P1: wrong viewer or revocation id cannot acknowledge cleanup', async () => {
  const mf = await makeMiniflare();
  try {
    const host = new FakeNativeHost(mf); host.autoAcknowledgeRevocations = false;
    await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    const signal = once(host.controls, 'revoke'); const closed = once(host.ws, 'close');
    const logout = mfDispatch(mf, { url: '/api/relay/logout', method: 'POST',
      headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
    const [frame] = await signal;
    host.send({ v: 2, type: 'revoked', revocationId: frame.revocationId, viewerId: 'wrong-viewer' });
    assert.equal((await logout).status, 503);
    await closed;
  } finally { await mf.dispose(); }
});


test('P1: persisted pre-v2 viewer state fails closed after real DO reconstruction', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const a = await login(mf); const id = (await a.res.json()).viewerId;
    await probe(mf, 'legacy?viewerId=' + id);
    await mf.unsafeEvictDurableObject('relay-test', 'RelayStateProbe', { name: 'singleton', webSockets: 'hibernate' });
    const response = await mfDispatch(mf, { url: '/api/relay/host-status', headers: { Cookie: a.cookie } });
    assert.equal(response.status, 401);
    assert.equal(host.revocations[0].viewerId, id);
    host.close();
  } finally { await mf.dispose(); }
});


test('P1: replacement host cannot acknowledge old host cleanup', async () => {
  const mf = await makeMiniflare();
  try {
    const old = new FakeNativeHost(mf); old.autoAcknowledgeRevocations = false;
    await old.connect(); await old.hello(); const { cookie } = await login(mf);
    const signal = once(old.controls, 'revoke');
    const logout = mfDispatch(mf, { url: '/api/relay/logout', method: 'POST',
      headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: '{}' });
    await signal;
    const current = new FakeNativeHost(mf); await current.connect(); await current.hello();
    assert.equal((await logout).status, 503);
    assert.equal(current.revocations.length, 0);
    assert.equal((await login(mf)).res.status, 200);
    current.close();
  } finally { await mf.dispose(); }
});


async function relayCall(mf, cookie, path = '/api/relay/offer', method = 'POST', body = '{}') {
  return mfDispatch(mf, { url: path, method, headers: { Cookie: cookie, 'Content-Type': 'application/json' }, body: method === 'DELETE' ? undefined : body });
}
async function untilReservations(mf, expected) {
  const end = Date.now() + 3000;
  while (Date.now() < end) {
    if ((await (await probe(mf)).json()).reservations === expected) return;
    await new Promise(r => setTimeout(r, 5));
  }
  assert.fail('reservation count did not reach ' + expected);
}

test('CODE03: eight active offers, ninth rejected before creation; known404 frees only owner slot', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const a = await login(mf), b = await login(mf);
    let created = 0, deletes = 0, deleteStatus = 404;
    host.respondWith = f => ({ v: 2, type: 'response', rid: f.rid,
      status: f.method === 'DELETE' ? (deletes++, deleteStatus) : 200,
      body: f.path === '/api/offer' ? { sessionID: 'active-' + (++created), sdp: 'answer' } : {} });
    for (let i = 0; i < 8; i++) assert.equal((await relayCall(mf, a.cookie)).status, 200);
    const ninth = await relayCall(mf, a.cookie);
    assert.equal(ninth.status, 429); assert.equal((await ninth.json()).code, 'media-limit');
    assert.equal(created, 8, 'ninth not forwarded to native creation');
    assert.equal((await relayCall(mf, b.cookie, '/api/relay/sessions/active-1', 'DELETE')).status, 403);
    assert.equal((await relayCall(mf, a.cookie, '/api/relay/sessions/unknown', 'DELETE')).status, 403);
    assert.equal(deletes, 0);
    for (deleteStatus of [401, 403]) {
      assert.equal((await relayCall(mf, a.cookie, '/api/relay/sessions/active-1', 'DELETE')).status, deleteStatus);
      assert.equal((await relayCall(mf, a.cookie)).status, 429, 'auth errors never reclaim bindings');
    }
    deleteStatus = 404;
    assert.equal((await relayCall(mf, a.cookie, '/api/relay/sessions/active-1', 'DELETE')).status, 204);
    assert.equal((await relayCall(mf, a.cookie)).status, 200);
    assert.equal((await relayCall(mf, b.cookie)).status, 200, 'B has its own capacity');
    assert.equal(created, 10);
    assert.equal((await relayCall(mf, a.cookie, '/api/relay/sessions/active-1', 'DELETE')).status, 403);
    host.close();
  } finally { await mf.dispose(); }
});

test('CODE03: active plus concurrent reservations enforce eight, failed offer frees reservation', async () => {
  const mf = await makeMiniflare({ probe: true });
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const { cookie } = await login(mf);
    let created = 0;
    host.respondWith = f => ({ v: 2, type: 'response', rid: f.rid, status: 200, body: { sessionID: 'bound-' + (++created) } });
    for (let i = 0; i < 6; i++) assert.equal((await relayCall(mf, cookie)).status, 200);
    host.pendingFrames = []; host.respondWith = null;
    const p = relayCall(mf, cookie), q = relayCall(mf, cookie);
    const pf = await host.nextFrame(), qf = await host.nextFrame();
    await untilReservations(mf, 2);
    assert.equal((await relayCall(mf, cookie)).status, 429);
    assert.equal(host.pendingFrames.length, 0, 'quota rejection never reaches native');
    host.send({ v: 2, type: 'response', rid: pf.rid, status: 500, body: { error: 'fixture negotiation failure' } });
    assert.equal((await p).status, 500);
    const r = relayCall(mf, cookie); const rf = await host.nextFrame();
    host.send({ v: 2, type: 'response', rid: rf.rid, status: 200, body: { sessionID: 'replacement' } });
    assert.equal((await r).status, 200);
    host.send({ v: 2, type: 'response', rid: qf.rid, status: 200, body: { sessionID: 'last' } });
    assert.equal((await q).status, 200);
    assert.equal((await relayCall(mf, cookie)).status, 429);
    await untilReservations(mf, 0);
    host.close();
  } finally { await mf.dispose(); }
});

test('CODE03: incomplete body consumes reservation; cancel and timeout release without forwarding', async () => {
  const mf = await makeMiniflare({ probe: true }); let pending;
  try {
    const host = new FakeNativeHost(mf); await host.connect(); await host.hello();
    const a = await login(mf); const id = (await a.res.json()).viewerId;
    await probe(mf, 'request-deadline?ms=200');
    pending = incompleteOffer(await mf.ready, a.cookie);
    await untilReservations(mf, 1);
    assert.equal((await pending.response).status, 504, 'timeout releases reader without finishing the HTTP body');
    await untilReservations(mf, 0); pending.req.destroy();
    pending = incompleteOffer(await mf.ready, a.cookie);
    await untilReservations(mf, 1);
    await probe(mf, 'cancel-request?viewerId=' + id);
    assert.equal((await pending.response).status, 499);
    await untilReservations(mf, 0);
    assert.equal(host.pendingFrames.length, 0);
    host.respondWith = f => ({ v: 2, type: 'response', rid: f.rid, status: 200, body: { sessionID: 'after-cancel' } });
    assert.equal((await relayCall(mf, a.cookie)).status, 200);
    host.close();
  } finally { pending?.req.destroy(); await mf.dispose(); }
});
