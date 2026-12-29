#!/usr/bin/env python3
"""Real Chromium → cookie-authenticated Worker → real Swift relay client.

Invoked by CloudflareWorkerdTests with its isolated host handler. No WebRTC
media is negotiated here; the page and exported API adapter use real fetches.
"""
from contextlib import contextmanager
import errno
import os
from pathlib import Path
import platform
import shutil
import signal
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e.smoke.cdp import CDPClient
from e2e.smoke.web_harness import find_chrome, pin_english_locale


def _group_exists(chrome):
    # Popen creates a new session, so this group contains only this fixture's
    # browser and its children, even after the browser leader has exited.
    chrome.poll()  # reap the leader before checking for remaining children
    try:
        os.killpg(chrome.pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        # Darwin can report EPERM while an exiting group is disappearing.
        # It is not proof of exit: keep waiting, and fail at the deadline if
        # the group never becomes verifiably absent.
        return True


def _wait_group(chrome, timeout):
    deadline = time.monotonic() + timeout
    while _group_exists(chrome):
        if time.monotonic() >= deadline:
            return False
        time.sleep(.02)
    chrome.wait(timeout=0)
    return True


def _signal_group(chrome, sig):
    try:
        os.killpg(chrome.pid, sig)
    except (ProcessLookupError, PermissionError):
        # A signal can race group exit too. The bounded absence check below
        # still has to succeed; persistent permission failures cannot pass.
        pass


def _stop_chrome(chrome, cdp):
    try:
        if cdp is not None and chrome.poll() is None:
            try:
                cdp.call('Browser.close', timeout=1)
            except (EOFError, OSError, RuntimeError, TimeoutError):
                # Browser.close can close the socket before returning a reply.
                # A failed polite close still goes through bounded termination.
                pass
    finally:
        try:
            if cdp is not None:
                cdp.close()
                reader = getattr(cdp, '_reader', None)
                if reader is not None:
                    reader.join(timeout=1)
                    if reader.is_alive():
                        raise TimeoutError('Chrome CDP reader did not exit')
        finally:
            if not _wait_group(chrome, 2):
                _signal_group(chrome, signal.SIGTERM)
                if not _wait_group(chrome, 1):
                    _signal_group(chrome, signal.SIGKILL)
                    if not _wait_group(chrome, 2):
                        raise TimeoutError(f'Chrome process group {chrome.pid} did not exit')


def _remove_profile(profile, timeout=1):
    deadline = time.monotonic() + timeout
    while True:
        try:
            shutil.rmtree(profile)
            return
        except OSError as exc:
            if not profile.exists() and isinstance(exc, FileNotFoundError):
                return
            if exc.errno not in (errno.ENOTEMPTY, errno.EBUSY, errno.EACCES, errno.EPERM) or time.monotonic() >= deadline:
                raise
            time.sleep(.05)


@contextmanager
def chrome_session(chrome_path, *, startup_timeout=30):
    profile = Path(tempfile.mkdtemp(prefix='tailremote-cloud-chrome-'))
    chrome = cdp = None
    try:
        flags = [chrome_path, '--headless=new', '--disable-extensions',
                 '--disable-background-networking',
                 '--no-first-run', '--no-default-browser-check',
                 f'--user-data-dir={profile}', '--remote-debugging-port=0',
                 f"--lang={os.environ.get('WEB_SMOKE_LANG', 'en-US')}",
                 '--window-size=1280,900']
        if platform.system() == 'Linux':
            flags.extend(['--no-sandbox', '--disable-dev-shm-usage', '--disable-gpu'])
        if platform.system() == 'Darwin':
            flags.append('--use-mock-keychain')
        flags.append('about:blank')
        stderr_file = profile / 'chrome-stderr.log'
        with stderr_file.open('wb') as stderr_handle:
            chrome = subprocess.Popen(flags, stdin=subprocess.DEVNULL,
                                      stdout=subprocess.DEVNULL, stderr=stderr_handle,
                                      start_new_session=True)
        deadline = time.monotonic() + startup_timeout
        port_file = profile / 'DevToolsActivePort'
        while time.monotonic() < deadline:
            if chrome.poll() is not None:
                raise RuntimeError(f'Chrome exited unexpectedly with code {chrome.returncode}:\n'
                                   + stderr_file.read_text(errors='replace'))
            if port_file.is_file():
                lines = port_file.read_text().strip().splitlines()
                if len(lines) >= 2 and lines[0].isdigit():
                    cdp = CDPClient(f'ws://127.0.0.1:{lines[0]}{lines[1]}', timeout=20, handshake_timeout=15)
                    break
            time.sleep(.05)
        else:
            raise TimeoutError('Timed out waiting for Chrome DevToolsActivePort')
        yield cdp
    finally:
        try:
            if chrome is not None:
                _stop_chrome(chrome, cdp)
        finally:
            # Keep cleanup independent of startup, CDP and shutdown failures.
            # Chrome helpers can still hold Default/ after the leader exits;
            # retire the entire owned group before removing this owned profile.
            if chrome is not None and _group_exists(chrome):
                raise TimeoutError(f'Chrome still owns profile {profile}')
            _remove_profile(profile)


def main():
    base = sys.argv[1]
    with chrome_session(find_chrome()) as cdp:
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


if __name__ == '__main__':
    main()
