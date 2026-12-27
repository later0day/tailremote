// TailRemote Cloudflare Direct relay Worker — signaling & auth only.
//
// Contract: docs/CLOUDFLARE-DIRECT.md §3/§4/§5 (WSS v2). Media (WebRTC) never
// flows through this Worker; it only relays pairing/auth/whitelisted APIs
// and SDP signaling between the browser viewer and the Mac host's single
// outbound WSS connection.
//
// Secrets (set via `wrangler secret put`, never in code or URLs):
//   HOST_SECRET   — 32-byte random, 64 lowercase hex chars, used by the Mac
//                   as `Authorization: Bearer <HOST_SECRET>` on the WSS
//                   upgrade. Validated BEFORE any WebSocket upgrade.
//   VIEWER_SECRET — 32-byte random, 64 lowercase hex chars, posted as
//                   JSON {password} to /api/relay/login.
//
// Both secrets must be configured, distinct, and well-formed; otherwise the
// Worker fails closed (503) for everything except the public config probe.
//
// Durable Object `RelayState` is the single coordination point (one named
// instance per deployment). Ordinary Worker instance memory is never used
// as shared session storage.

import { RelayState } from './do.js';
import { isHex64, jsonError, sha256Hex, timingSafeEqualHex } from './shared.js';

// workerd requires Durable Object classes to be exported from the entry
// module (the class registered in wrangler config).
export { RelayState };

const LOOPBACK_HOSTS = new Set(['127.0.0.1', '[::1]', 'localhost']);
const MAX_BODY_BYTES = 256 * 1024;

// Relay paths routed to the Durable Object. Method+path pairs are enforced
// exactly — a GET must never reach a POST-only action, and unsupported
// session actions (wake, stats, ...) are rejected here as 404/405 before
// the DO ever sees them.
function relayRoute(method, pathname) {
  if (pathname === '/api/relay/config') return method === 'GET' ? 'config' : null;
  if (pathname === '/api/relay/host-status') return method === 'GET' ? 'host-status' : null;
  if (pathname === '/api/relay/login' || pathname === '/api/relay/logout') {
    return method === 'POST' ? pathname.slice('/api/relay/'.length) : null;
  }
  if (pathname === '/api/relay/offer') return method === 'POST' ? 'offer' : null;
  if (pathname === '/api/relay/host') return method === 'GET' ? 'host-wss' : null;
  const m = /^\/api\/relay\/sessions\/([A-Za-z0-9_-]{1,128})(\/(audio|stream|display))?$/.exec(pathname);
  if (!m) return null;
  if (m[2]) return method === 'POST' ? 'session-action' : null;
  return method === 'DELETE' ? 'session-delete' : null;
}

// Fail-closed secret gate: both secrets must be independent, valid
// 64-char lowercase hex values. Equal or malformed secrets refuse all
// authenticated traffic (the public config probe still works so the web
// UI can render its error state).
function secretsConfig(env) {
  if (!isHex64(env.HOST_SECRET) || !isHex64(env.VIEWER_SECRET)) return null;
  if (env.HOST_SECRET === env.VIEWER_SECRET) return null;
  return { hostSecret: env.HOST_SECRET, viewerSecret: env.VIEWER_SECRET };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    // TLS enforcement is based on the trusted request URL the runtime
    // constructed (workers.dev and custom domains are always HTTPS in
    // production; miniflare/wrangler local dev is http://127.0.0.1 which
    // we allow). A client-supplied X-Forwarded-Proto header is never
    // consulted — it is trivially forgeable.
    const isLoopback = LOOPBACK_HOSTS.has(url.hostname);
    if (url.protocol !== 'https:' && !isLoopback) {
      return jsonError('TLS required.', 400, 'tls-required');
    }

    const route = relayRoute(request.method, url.pathname);

    // Public, unauthenticated config probe: no secrets involved.
    if (route === 'config') {
      return relaySingleton(env).fetch(cloneWithClientIP(request, clientIP(request, isLoopback)));
    }

    // Everything else (including unknown /api/* and /api/relay/* routes
    // with wrong methods) fails closed when secrets are not validly
    // configured.
    const secrets = secretsConfig(env);
    if (!secrets) {
      return jsonError('Relay is not configured.', 503, 'relay-unconfigured');
    }

    if (route === null) {
      // Wrong method on a known relay path → 405; unknown path under
      // /api/relay/ → 404. Other /api/* paths are not ours.
      if (url.pathname.startsWith('/api/relay/')) {
        const anyMethod = ['GET', 'POST', 'DELETE'].some(
          (m) => m !== request.method && relayRoute(m, url.pathname) !== null,
        );
        return jsonError(anyMethod ? 'Method not allowed.' : 'Not found.', anyMethod ? 405 : 404);
      }
      if (url.pathname.startsWith('/api/')) return jsonError('Not found.', 404);
      // Non-API paths fall through to static assets below.
    }

    if (route === 'host-wss') {
      // Authenticate BEFORE the upgrade. The secret travels only in the
      // Authorization header (never URLs/logs), compared as SHA-256
      // digests with a constant-time equality over the hex digests.
      if (request.headers.get('Upgrade') !== 'websocket') {
        return jsonError('WebSocket upgrade required.', 426);
      }
      const auth = request.headers.get('Authorization') || '';
      const m = /^Bearer ([0-9a-f]{64})$/.exec(auth);
      if (!m) return jsonError('Unauthorized.', 401, 'authRequired');
      const ok = timingSafeEqualHex(await sha256Hex(m[1]), await sha256Hex(secrets.hostSecret));
      // Roles cannot be swapped: the viewer secret is a distinct secret and
      // is only accepted by /api/relay/login; a viewer secret used as a
      // bearer token fails this digest comparison.
      if (!ok) return jsonError('Unauthorized.', 401, 'authRequired');
      return relaySingleton(env).fetch(request);
    }

    if (route) {
      // CSRF/origin validation for state-changing requests.
      if (request.method !== 'GET' && request.method !== 'HEAD') {
        const originCheck = validateOrigin(request, url);
        if (originCheck) return originCheck;
        // Requests with a body must be JSON; bodyless DELETEs carry no
        // content-type. Body presence is checked without consuming it.
        const hasBody = request.body !== null && request.headers.get('Content-Length') !== '0';
        const type = (request.headers.get('Content-Type') || '').split(';')[0].trim().toLowerCase();
        if (hasBody && type !== 'application/json') {
          return jsonError('JSON content type required.', 415);
        }
      }
      const length = Number(request.headers.get('Content-Length') || '0');
      if (length > MAX_BODY_BYTES) {
        return jsonError('Request body too large.', 413);
      }
      const ip = clientIP(request, isLoopback);
      if (!ip) return jsonError('Missing client IP.', 400);
      return relaySingleton(env).fetch(cloneWithClientIP(request, ip));
    }

    // Everything else: static web assets (reuses the repository's web/ via
    // the ASSETS binding with run_worker_first so /api/relay/* is always
    // handled by this Worker above).
    if (!env.ASSETS) {
      return jsonError('Static assets not configured.', 501);
    }
    // Only the viewer's known display deep link falls back to the shell.
    // Missing scripts and unknown paths keep a genuine 404.
    if (request.method === 'GET' && /^\/display\/[^/]+\/?$/.test(url.pathname)) {
      url.pathname = '/';
      return env.ASSETS.fetch(new Request(url, request));
    }
    return env.ASSETS.fetch(request);
  },
};

// Trusted client IP: only the platform-provided CF-Connecting-IP header
// (set by Cloudflare's edge, not forwardable by clients in production) or
// loopback in local development. The x-relay-client-ip header itself is
// never trusted from the client — it is set here on the cloned request.
function clientIP(request, isLoopback) {
  const cfIP = request.headers.get('CF-Connecting-IP');
  if (cfIP) return cfIP;
  return isLoopback ? '127.0.0.1' : null;
}

// Clone the request explicitly, preserving method/body/headers, and set
// the internal client-IP tag the DO reads. We do NOT rely on
// stub.fetch(request, { headers }) merge semantics; the DO-facing request
// is fully constructed here.
function cloneWithClientIP(request, ip) {
  const headers = new Headers(request.headers);
  headers.set('x-relay-client-ip', ip);
  return new Request(request, { headers });
}

// Origin validation: same-origin or absent (same-origin browsers send
// Origin on POST; non-browser tools may omit it — the session cookie +
// SameSite=Strict still gate those). Malformed Origin values are rejected
// with 400, never 5xx.
function validateOrigin(request, url) {
  const origin = request.headers.get('Origin');
  if (!origin) return null;
  let parsed;
  try {
    parsed = new URL(origin);
  } catch {
    return jsonError('Malformed Origin header.', 400);
  }
  if (parsed.origin !== url.origin) {
    return jsonError('Cross-origin request rejected.', 403, 'csrf');
  }
  return null;
}

function relaySingleton(env) {
  const id = env.RELAY_STATE.idFromName('singleton');
  return env.RELAY_STATE.get(id);
}
