import { localizeError, localizeUnexpectedResponse, t } from './i18n.js';
import { cloudMode, relayPath } from './cloud.js';

const CLIENT_ID_KEY = 'tailremote.clientId';
const CLIENT_ID_RE = /^[a-zA-Z0-9_-]{8,64}$/;
let cachedClientId = '';

function resolveStorage(kind) {
  if (kind === 'localStorage') return localStorage;
  if (kind === 'sessionStorage') return sessionStorage;
  return null;
}

export function readStorage(kind, key) {
  try {
    return resolveStorage(kind)?.getItem(key) ?? null;
  } catch {
    return null;
  }
}

export function writeStorage(kind, key, value) {
  try {
    resolveStorage(kind)?.setItem(key, value);
  } catch {}
}

export function removeStorage(kind, key) {
  try {
    resolveStorage(kind)?.removeItem(key);
  } catch {}
}

function generateClientId() {
  const c = globalThis.crypto;
  if (c?.randomUUID) return c.randomUUID();
  if (c?.getRandomValues) {
    const bytes = new Uint8Array(16);
    c.getRandomValues(bytes);
    return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
  }
  return `${Date.now().toString(16)}-${Math.random().toString(16).slice(2, 14)}`;
}

export function getClientId(storage) {
  let store = null;
  try {
    store = storage ?? (typeof localStorage !== 'undefined' ? localStorage : null);
  } catch {}
  if (store) {
    try {
      const existing = store.getItem(CLIENT_ID_KEY)?.trim() || '';
      if (CLIENT_ID_RE.test(existing)) {
        if (!storage) cachedClientId = existing;
        return existing;
      }
    } catch {}
  }
  if (!storage && cachedClientId) return cachedClientId;
  const id = generateClientId();
  if (!storage) cachedClientId = id;
  if (store) {
    try {
      store.setItem(CLIENT_ID_KEY, id);
    } catch {}
  }
  return id;
}

// Capture at creation, before any asynchronous offer/retirement. Never retain
// a page query (legacy access token) or consult a later mode/host selection.
export function sessionCleanupTarget(cloud, pageURL = window.location.href) {
  return Object.freeze({ origin: new URL(pageURL).origin, cloud: Boolean(cloud) });
}

export async function deleteRemoteSession(id, target, { keepalive = false } = {}) {
  const nativePath = '/api/sessions/' + encodeURIComponent(id);
  const path = target.cloud ? relayPath(nativePath) : nativePath;
  const response = await fetch(new URL(path, target.origin).href, {
    method: 'DELETE', keepalive, cache: 'no-store', credentials: 'same-origin',
  });
  if (!response.ok) {
    const error = new Error('Remote session cleanup failed.');
    error.status = response.status;
    throw error;
  }
}

export async function api(path, method = 'GET', body, { signal } = {}) {
  if (method === 'GET' && path === '/api/status' && body === undefined && window.__trInitialStatus) {
    const initial = window.__trInitialStatus;
    window.__trInitialStatus = null;
    return initial;
  }
  // In Cloudflare Direct mode, whitelisted native endpoints are served by
  // the relay Worker; paths with no relay equivalent fail locally so the
  // caller can hide that feature instead of hitting an unsupported host
  // endpoint. Resolved once (config probe is cached by cloud.js). Relay
  // native endpoints (config/login/logout) pass through unchanged.
  const cloud = await cloudMode();
  if (cloud?.error) throw new Error(t('cloud.invalidConfig'));
  if (cloud && !cloud.error) {
    const relay = relayPath(path);
    if (relay === null) {
      const error = new Error(t('cloud.unsupported'));
      error.status = 501;
      error.code = 'cloud-unsupported';
      throw error;
    }
    path = relay;
  }
  let response;
  let text;
  try {
    if (method === 'GET' && relayPath(path) === '/api/relay/host-status' && body === undefined && window.__trStatusFetch) {
      const prefetched = window.__trStatusFetch;
      window.__trStatusFetch = null;
      response = await prefetched;
    } else {
      response = await fetch(path, {
        method,
        cache: 'no-store',
        headers: body === undefined ? {} : { 'Content-Type': 'application/json' },
        body: body === undefined ? undefined : JSON.stringify(body),
        signal,
      });
    }
    text = await response.text();
  } catch (err) {
    if (err instanceof TypeError) {
      const error = new Error(t('conn.lost'));
      error.detail = err.message || String(err);
      error.cause = err;
      throw error;
    }
    throw err;
  }
  let data;
  try {
    data = text ? JSON.parse(text) : {};
  } catch {
    const error = new Error(localizeUnexpectedResponse(response.status));
    error.status = response.status;
    error.detail = `Unexpected response (HTTP ${response.status})`;
    throw error;
  }
  if (!response.ok) {
    const rawError = typeof data.error === 'string' ? data.error.trim() : '';
    const error = new Error(localizeError(rawError, data.code, response.status));
    error.status = response.status;
    error.code = data.code;
    error.authRequired = Boolean(data.authRequired || response.status === 401);
    error.detail = rawError || `HTTP ${response.status}`;
    throw error;
  }
  return data;
}
