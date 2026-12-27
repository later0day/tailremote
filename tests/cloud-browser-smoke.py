#!/usr/bin/env python3
"""Real Chromium → cookie-authenticated Worker → real Swift relay client.

Invoked by CloudflareWorkerdTests with its isolated host handler. No WebRTC
media is negotiated here; the page and exported API adapter use real fetches.
"""
import json
import os
from pathlib import Path
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e.smoke.cdp import CDPClient
from e2e.smoke.web_harness import find_chrome, launch_chrome, pin_english_locale


def main():
    base = sys.argv[1]
    with tempfile.TemporaryDirectory(prefix='tailremote-cloud-chrome-') as td:
        profile = Path(td)
        chrome, ws = launch_chrome(find_chrome(), profile)
        cdp = CDPClient(ws, timeout=20, handshake_timeout=15)
        try:
            target = cdp.call('Target.createTarget', {'url': 'about:blank'})['targetId']
            sid = cdp.call('Target.attachToTarget', {'targetId': target, 'flatten': True})['sessionId']
            cdp.call('Page.enable', session_id=sid)
            cdp.call('Runtime.enable', session_id=sid)
            pin_english_locale(cdp, sid)
            cdp.call('Page.addScriptToEvaluateOnNewDocument', {'source': "const realFetch = globalThis.fetch; globalThis.__cfObservedOffers = 0; globalThis.fetch = function(input, init) { if (String(input).endsWith('/api/relay/offer')) globalThis.__cfObservedOffers++; return realFetch.apply(this, arguments); };"}, session_id=sid)
            cdp.call('Page.navigate', {'url': base}, session_id=sid)
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                visible = cdp.evaluate("Boolean(document.getElementById('cloudPassword') && !document.getElementById('cloudPassword').hidden && !document.getElementById('authForm').hidden)", sid)
                if visible:
                    break
                time.sleep(.02)
            else:
                raise RuntimeError('Cloudflare password login did not render')
            assert cdp.evaluate("document.getElementById('cloudPassword').type === 'password' && document.querySelector('.authCode').hidden", sid)
            cdp.evaluate("document.getElementById('cloudPassword').value = 'b'.repeat(64); document.getElementById('authForm').requestSubmit(); true", sid, user_gesture=True)
            while time.monotonic() < deadline:
                if cdp.evaluate("document.getElementById('authForm').hidden", sid):
                    break
                time.sleep(.02)
            else:
                raise RuntimeError('Browser cookie login did not complete')
            offer_deadline = time.monotonic() + 12
            while time.monotonic() < offer_deadline:
                if cdp.evaluate("globalThis.__cfObservedOffers > 0", sid):
                    break
                time.sleep(.02)
            else:
                raise RuntimeError('Real viewer UI did not pass its permission gate and send an offer')
            result = cdp.evaluate("""(async () => {
              const {api} = await import('/api.js');
              const {relayLogout} = await import('/cloud.js');
              const assert = (ok, message) => { if (!ok) throw new Error(message); };
              const status = await api('/api/status');
              assert(status.hostOnline === true && status.name === 'isolated-swift-host', 'host-status mapping');
              assert(!document.cookie.includes('tr_relay_session'), 'HttpOnly cookie leaked');
              const offer = await api('/api/offer', 'POST', {sdp: 'browser'});
              assert(offer.echo === 'browser' && offer.sessionID, 'offer correlation');
              for (const action of ['audio', 'stream', 'display']) {
                const response = await api('/api/sessions/' + offer.sessionID + '/' + action, 'POST', {});
                assert(response.path === '/api/sessions/' + offer.sessionID + '/' + action, action + ' mapping');
              }
              const deleted = await api('/api/sessions/' + offer.sessionID, 'DELETE');
              assert(deleted.method === 'DELETE', 'delete mapping');
              let unsupported = false;
              try { await api('/api/peers'); } catch (e) { unsupported = e.code === 'cloud-unsupported'; }
              assert(unsupported, 'unsupported endpoint escaped adapter');
              await relayLogout();
              let loggedOut = false;
              try { await api('/api/status'); } catch (e) { loggedOut = e.status === 401 && e.authRequired; }
              assert(loggedOut, 'logout did not revoke browser session');
              return true;
            })()""", sid)
            assert result is True
            print('PASS: real viewer UI initiated SDP offer; real browser password UI, HttpOnly Cookie login, host-status, offer, audio/stream/display/delete, unsupported API, logout (8 checks)')
        finally:
            cdp.close()
            chrome.terminate()
            try:
                chrome.wait(timeout=5)
            except Exception:
                chrome.kill()
                chrome.wait(timeout=3)


if __name__ == '__main__':
    main()
