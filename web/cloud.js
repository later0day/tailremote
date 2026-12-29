// Cloudflare Direct mode support for the web viewer.
//
// When the page is served by the TailRemote Cloudflare relay Worker, the
// viewer authenticates with a cookie-backed session (POST /api/relay/login)
// and talks to the host through the Worker's whitelisted /api/relay/* API.
// Media still flows over direct WebRTC — the Worker is signaling only.
//
// This module is inert in the existing LAN/Tailscale mode: everything keys
// off the public /api/relay/config probe, which only the relay Worker
// serves. The probe never contains secrets.

const CONFIG_TIMEOUT_MS = 2500;
const STUN_URL_RE = /^stun:[A-Za-z0-9.\[\]:-]+:\d{1,5}$/;

// Inspect the actual remote description separately from getStats(): missing
// remote-candidate stats never prove that an SDP answer contained no candidates.
// Return categories/counts only; never addresses, ICE credentials or SDP text.
export function directConnectivityDiagnostic(pc) {
  const sdp = pc?.remoteDescription?.sdp;
  const result = { remoteDescription: Boolean(sdp), ipv6Host: 0, ipv4Srflx: 0, other: 0 };
  for (const line of (sdp || '').split(/\r?\n/)) {
    if (!line.startsWith('a=candidate:')) continue;
    const fields = line.trim().split(/\s+/);
    const type = fields[6] === 'typ' ? fields[7] : '';
    if (fields[2]?.toLowerCase() !== 'udp') { result.other++; continue; }
    if (type === 'host' && fields[4]?.includes(':')) result.ipv6Host++;
    else if (type === 'srflx' && /^\d+\.\d+\.\d+\.\d+$/.test(fields[4] || '')) result.ipv4Srflx++;
    else result.other++;
  }
  const dtls = new Set((pc?.getReceivers?.() || []).map(r => r.transport?.state).filter(Boolean));
  if (pc?.sctp?.transport?.state) dtls.add(pc.sctp.transport.state);
  result.stage = dtls.has('failed') ? 'dtls_failed' :
    (!sdp ? 'remote_description_missing' :
      (pc?.iceConnectionState === 'failed' ? 'candidate_checks_or_udp_unreachable' :
        (pc?.iceConnectionState === 'connected' || pc?.iceConnectionState === 'completed' ? 'ice_connected' : 'ice_checking')));
  return result;
}

let modePromise = null;

// Probe the relay Worker's public config endpoint with a RAW fetch — never
// api(), which itself consults cloudMode() (that would self-deadlock).
// Bounded with an AbortController so a stalled Worker cannot hang boot.
export function cloudMode() {
  // Resolved once per page load; null in LAN/Tailscale mode. Reuses the
  // config prefetch started by index.html when present (raw fetch with
  // bounded abort — never api(), which consults cloudMode() in turn).
  if (!modePromise) {
    modePromise = (async () => {
      let config = null;
      try {
        if (window.__trCloudConfig) {
          config = await Promise.race([
            window.__trCloudConfig,
            new Promise((resolve) => setTimeout(() => resolve(null), CONFIG_TIMEOUT_MS)),
          ]);
        } else if (typeof fetch === 'function') {
          const controller = typeof AbortController === 'function' ? new AbortController() : null;
          const timer = controller
            ? setTimeout(() => controller.abort(), CONFIG_TIMEOUT_MS)
            : null;
          try {
            const res = await fetch('/api/relay/config', {
              cache: 'no-store',
              signal: controller?.signal,
            });
            config = res.ok ? await res.json() : null;
          } catch {
            config = null;
          } finally {
            if (timer) clearTimeout(timer);
          }
        }
      } catch {
        config = null;
      }
      if (!config || config.mode !== 'cloudflare') return null;
      const stunUrls = Array.isArray(config.stunUrls)
        ? config.stunUrls.filter((u) => typeof u === 'string' && STUN_URL_RE.test(u))
        : [];
      // STUN-only: any turn:/turns: entry is a hard failure — there is no
      // media relay in Cloudflare Direct mode by design. Never filtered
      // into silence, never passed to WebRTC.
      if (Array.isArray(config.stunUrls) && config.stunUrls.some((u) => /^turns?:/i.test(String(u)))) {
        return { mode: 'cloudflare', error: 'turn-configured' };
      }
      return { mode: 'cloudflare', stunUrls };
    })();
  }
  return modePromise;
}

export async function isCloudMode() {
  const cloud = await cloudMode();
  return Boolean(cloud && !cloud.error);
}

// Map a native host API path to the relay path in Cloudflare mode. Returns
// null when the path has no relay equivalent — callers must treat that as
// "feature unavailable in cloud mode", never call the native endpoint.
// Endpoints that are already /api/relay/* (config/login/logout) pass
// through unchanged: they are relay-native, not unsupported.
export function relayPath(path) {
  if (path === '/api/relay/config' || path === '/api/relay/login' || path === '/api/relay/logout') {
    return path;
  }
  if (path === '/api/status') return '/api/relay/host-status';
  if (path === '/api/offer') return '/api/relay/offer';
  // Session actions the Worker relays (contract §3): audio/stream/display
  // and DELETE of the session itself. Anything else under /api/sessions/
  // (e.g. /stats) has no relay equivalent.
  const m = /^\/api\/sessions\/([A-Za-z0-9_-]{1,128})(\/(audio|stream|display))?$/.exec(path);
  if (m) return '/api/relay/sessions/' + m[1] + (m[2] || '');
  return null;
}

// Ice configuration for Cloudflare mode: STUN only. Any turn:/turns: entry
// is rejected outright — there is no media relay fallback by design.
export function relayIceServers(stunUrls) {
  const list = Array.isArray(stunUrls) ? stunUrls : [];
  if (list.some((u) => /^turns?:/i.test(String(u)))) {
    throw new Error('TURN servers are not allowed in Cloudflare Direct mode.');
  }
  const urls = list.filter((u) => typeof u === 'string' && STUN_URL_RE.test(u));
  return urls.length ? [{ urls }] : [];
}

// Raw (non-api()) relay calls: login/logout run BEFORE cloudMode() has
// necessarily resolved, so they must not depend on the api() path mapping.
function relayFetch(path, body) {
  return fetch(path, {
    method: 'POST',
    cache: 'no-store',
    headers: body === undefined ? {} : { 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  }).then(async (res) => {
    const text = await res.text();
    let data = {};
    try { data = text ? JSON.parse(text) : {}; } catch { /* non-JSON error body */ }
    if (!res.ok) {
      const error = new Error(data.error || `HTTP ${res.status}`);
      error.status = res.status;
      error.code = data.code;
      error.authRequired = data.authRequired || res.status === 401;
      throw error;
    }
    return data;
  });
}

export function relayLogin(password) {
  return relayFetch('/api/relay/login', { password });
}

export function relayLogout() {
  return relayFetch('/api/relay/logout', {});
}

// Safe host shape consumed by the actual viewer permission gate.
export function cloudStatusToHost(status) {
  return {
    name: status.name || 'Mac',
    platform: status.platform || 'macos',
    deviceId: status.deviceId,
    displays: Array.isArray(status.displays) ? status.displays : [],
    codecs: Array.isArray(status.codecs) ? status.codecs : [],
    viewing: Boolean(status.viewing),
    screenRecording: status.screenRecording === true,
    accessibility: status.accessibility === true,
    sessionLocked: Boolean(status.sessionLocked),
    lastSessionError: status.lastSessionError,
    update: null,
  };
}
