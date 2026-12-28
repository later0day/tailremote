// Unit tests for the Cloudflare Direct web viewer adapter (web/cloud.js).
// Node-importable: the module has no DOM dependencies at import time.

import test from 'node:test';
import assert from 'node:assert/strict';
import { directConnectivityDiagnostic, relayPath, relayIceServers, cloudStatusToHost } from '../web/cloud.js';

test('direct diagnostics count actual answer candidates without exposing addresses or confusing missing stats with missing SDP', () => {
  const pc = { iceConnectionState: 'failed', remoteDescription: { sdp:
    'a=candidate:1 1 udp 2122260223 2600::42 9000 typ host\r\n' +
    'a=candidate:s1 1 udp 1694498815 192.0.2.1 9001 typ srflx raddr 10.0.0.1 rport 9000\r\n' },
    getReceivers: () => [] };
  assert.deepEqual(directConnectivityDiagnostic(pc), { remoteDescription: true, ipv6Host: 1, ipv4Srflx: 1,
    other: 0, stage: 'candidate_checks_or_udp_unreachable' });
  pc.getReceivers = () => [{ transport: { state: 'failed' } }];
  assert.equal(directConnectivityDiagnostic(pc).stage, 'dtls_failed');
  assert.equal(directConnectivityDiagnostic({}).stage, 'remote_description_missing');
});

test('relayPath maps whitelisted native endpoints to relay endpoints', () => {
  assert.equal(relayPath('/api/status'), '/api/relay/host-status');
  assert.equal(relayPath('/api/offer'), '/api/relay/offer');
  assert.equal(relayPath('/api/sessions/abc'), '/api/relay/sessions/abc');
  assert.equal(relayPath('/api/sessions/abc/stream'), '/api/relay/sessions/abc/stream');
  assert.equal(relayPath('/api/sessions/abc/audio'), '/api/relay/sessions/abc/audio');
  assert.equal(relayPath('/api/sessions/abc/display'), '/api/relay/sessions/abc/display');
});

test('relayPath returns null for unsupported endpoints', () => {
  // Local-management endpoints must never be called in cloud mode.
  for (const path of [
    '/api/peers',
    '/api/wake',
    '/api/clipboard',
    '/api/displays',
    '/api/displays/d1/mode',
    '/api/sessions/abc/stats',
    '/api/control-state',
    '/api/auth',
    '/api/status/anything',
  ]) {
    assert.equal(relayPath(path), null, path);
  }
});

test('relayIceServers returns STUN-only configuration and rejects TURN', () => {
  const servers = relayIceServers(['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302']);
  assert.deepEqual(servers, [{ urls: ['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302'] }]);

  // Any TURN entry fails, including a mixed STUN/TURN list.
  assert.throws(() => relayIceServers(['stun:stun.cloudflare.com:3478', 'turn:turn.example.com:3478']), /TURN/);
  assert.throws(() => relayIceServers(['turns:turn.example.com:443']), /TURN/);

  // Invalid schemes/nonsense are dropped.
  const junk = relayIceServers(['http://x', 'stun:not-a-stun', '', undefined, 42]);
  assert.deepEqual(junk, []);

  assert.deepEqual(relayIceServers([]), []);
  assert.deepEqual(relayIceServers(undefined), []);
});

test('relayIceServers throws if a list consists only of TURN servers', () => {
  // A turn:-only config must fail loudly, not silently produce empty
  // (direct-only) behavior that would masquerade as success.
  assert.throws(() => relayIceServers(['turn:turn.example.com:3478']), /TURN/);
});

test('raw cloud probe resolves to native mode on a legacy 404 and is cached', async () => {
  const previousWindow = globalThis.window;
  const previousFetch = globalThis.fetch;
  let calls = 0;
  globalThis.window = {};
  globalThis.fetch = async (path, options) => {
    assert.equal(path, '/api/relay/config');
    assert.ok(options.signal instanceof AbortSignal);
    calls++;
    return new Response('{}', { status: 404 });
  };
  try {
    const { cloudMode } = await import('../web/cloud.js?legacy-probe');
    assert.equal(await cloudMode(), null);
    assert.equal(await cloudMode(), null);
    assert.equal(calls, 1);
  } finally {
    globalThis.window = previousWindow;
    globalThis.fetch = previousFetch;
  }
});


test('cloud host permission gate uses actual boolean snapshot fields without inventing a grant', () => {
  const granted = cloudStatusToHost({ screenRecording: true, accessibility: true, lan: ['private'], token: 'discard' });
  assert.equal(granted.screenRecording, true);
  assert.equal(granted.accessibility, true);
  assert.equal(granted.lan, undefined);
  assert.equal(granted.token, undefined);
  for (const value of [false, undefined, 'true', 1]) {
    assert.equal(cloudStatusToHost({ screenRecording: value, accessibility: value }).screenRecording, false);
    assert.equal(cloudStatusToHost({ screenRecording: value, accessibility: value }).accessibility, false);
  }
});
