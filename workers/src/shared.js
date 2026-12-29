// Shared helpers for the TailRemote Cloudflare Direct relay Worker.

export const PROTOCOL_VERSION = 2;
export const MAX_FRAME_BYTES = 256 * 1024; // 256 KiB per JSON text frame (UTF-8 bytes)
export const MAX_IN_FLIGHT = 8;           // concurrent host requests per host
export const DEFAULT_TIMEOUT_MS = 10_000; // ordinary relayed requests
export const OFFER_TIMEOUT_MS = 30_000;   // /api/offer (codec negotiation)
export const HEARTBEAT_INTERVAL_MS = 20_000;
export const HEARTBEAT_DEADLINE_MS = 60_000;
export const VIEWER_LEASE_MS = 60_000;
export const REVOCATION_TIMEOUT_MS = 5_000;
export const VIEWER_SESSION_TTL_MS = 30 * 60_000; // 30 minutes, sliding
export const VIEWER_SESSION_RENEW_MS = 15 * 60_000;
export const MAX_VIEWER_SESSIONS = 2;
export const LOGIN_WINDOW_MS = 60_000;
export const MAX_LOGIN_FAILURES = 5;
export const MAX_LOGIN_TRACKED_IPS = 256;

export const DEFAULT_STUN_URLS = [
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

export const COOKIE_NAME = 'tr_relay_session';

const STUN_URL_RE = /^stun:[A-Za-z0-9.\[\]:-]+:\d{1,5}$/;

// UTF-8 byte length of a string — the unit for all frame/body size limits.
export function byteLength(text) {
  return new TextEncoder().encode(String(text)).length;
}

// A valid secret: 32 random bytes, hex-encoded → 64 lowercase hex chars.
export function isHex64(value) {
  return typeof value === 'string' && /^[0-9a-f]{64}$/.test(value);
}

export function jsonError(message, status, code) {
  return new Response(JSON.stringify({ error: message, ...(code ? { code } : {}) }), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

export function jsonResponse(body, status = 200, headers = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers },
  });
}

export function randomToken(bytes = 32) {
  const buf = new Uint8Array(bytes);
  crypto.getRandomValues(buf);
  return [...buf].map((b) => b.toString(16).padStart(2, '0')).join('');
}

export async function sha256Hex(value) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

// Constant-time equality over equal-length hex digests. Comparing
// standardized SHA-256 digests (rather than inventing a crypto protocol)
// removes timing side channels from secret comparison.
export function timingSafeEqualHex(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length || a.length === 0) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

// Whitelisted host-status snapshot fields (contract §4/§5). Deep sanitization:
// top-level allowlist of primitives plus strictly-shaped display entries.
// Everything else (direct token, url, lan, peers, wake, updates,
// localSettings, and any unknown key at any depth) is dropped before it
// ever reaches a viewer.
const STATUS_STRING_FIELDS = ['name', 'platform', 'deviceId'];
const STATUS_BOOL_FIELDS = ['viewing', 'sessionLocked', 'screenRecording', 'accessibility'];
const STATUS_ARRAY_FIELDS = ['displays', 'codecs'];
const LAST_SESSION_ERROR_MAX = 200;
const MAX_DISPLAY_ENTRIES = 16;
const MAX_CODEC_ENTRIES = 16;

const DISPLAY_STRING_FIELDS = ['id', 'name'];
const DISPLAY_NUMBER_FIELDS = ['width', 'height', 'pixelWidth', 'pixelHeight', 'refreshRate'];
const DISPLAY_BOOL_FIELDS = ['primary', 'isVirtual', 'hdr', 'canRestore', 'cursorBaked'];

function sanitizeDisplayEntry(entry) {
  if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return null;
  const out = {};
  for (const key of DISPLAY_STRING_FIELDS) {
    const value = entry[key];
    if (typeof value === 'string' && value.length <= 128) out[key] = value;
  }
  for (const key of DISPLAY_NUMBER_FIELDS) {
    const value = entry[key];
    if (typeof value === 'number' && Number.isFinite(value)) out[key] = value;
  }
  for (const key of DISPLAY_BOOL_FIELDS) {
    if (typeof entry[key] === 'boolean') out[key] = entry[key];
  }
  // A display entry without an id is useless to the viewer — drop it.
  return out.id ? out : null;
}

function sanitizeCodecEntry(entry) {
  return typeof entry === 'string' && entry.length <= 16 && /^[A-Za-z0-9]+$/.test(entry) ? entry : null;
}

export function sanitizeStatusSnapshot(raw) {
  const source = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  const out = {};
  for (const key of STATUS_STRING_FIELDS) {
    const value = source[key];
    if (typeof value === 'string' && value.length <= 128) out[key] = value;
  }
  if (Array.isArray(source.displays)) {
    const displays = source.displays
      .slice(0, MAX_DISPLAY_ENTRIES)
      .map(sanitizeDisplayEntry)
      .filter(Boolean);
    if (displays.length) out.displays = displays;
  }
  if (Array.isArray(source.codecs)) {
    const codecs = source.codecs
      .slice(0, MAX_CODEC_ENTRIES)
      .map(sanitizeCodecEntry)
      .filter(Boolean);
    if (codecs.length) out.codecs = codecs;
  }
  for (const key of STATUS_BOOL_FIELDS) {
    if (typeof source[key] === 'boolean') out[key] = source[key];
  }
  if (typeof source.lastSessionError === 'string' && source.lastSessionError) {
    out.lastSessionError = source.lastSessionError.slice(0, LAST_SESSION_ERROR_MAX);
  }
  return out;
}

// Native paths the Worker may relay to the host (contract §4.4). Method is
// bound to the path shape: /api/offer is POST-only; session actions are
// POST; session delete is DELETE. The host enforces the same routes; this
// is defense in depth so a compromised or buggy Worker build can never
// proxy arbitrary endpoints or methods.
const SESSION_ACTION_RE = /^\/api\/sessions\/[A-Za-z0-9_-]{1,128}\/(audio|stream|display)$/;
const SESSION_DELETE_RE = /^\/api\/sessions\/[A-Za-z0-9_-]{1,128}$/;

export function isRelayablePath(path, method = null) {
  if (path === '/api/offer') return method === null || method === 'POST';
  if (SESSION_ACTION_RE.test(path)) return method === null || method === 'POST';
  if (SESSION_DELETE_RE.test(path)) return method === null || method === 'DELETE';
  return false;
}
