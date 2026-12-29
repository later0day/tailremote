#!/usr/bin/env python3
"""Production session controller + real Chromium fetches to a disposable HTTP host.

Only RTC negotiation is substituted: no capture, permissions, account or viewer
secrets. An observing service worker records Request.keepalive without patching
fetch. Both native and Cloudflare URLs must reach the actual server.
"""
import functools
import http.server
import json
from pathlib import Path
import re
import tempfile
import threading
import time

from e2e.smoke.cdp import CDPClient
from e2e.smoke.web_harness import find_chrome, launch_chrome, open_cdp_target

ROOT = Path(__file__).resolve().parents[1]

SETUP = r"""(async () => {
  window.deletes = [];
  navigator.serviceWorker.addEventListener('message', e => { if (e.data?.method === 'DELETE') window.deletes.push(e.data); });
  await navigator.serviceWorker.register('/cleanup-observer.js');
  await navigator.serviceWorker.ready;
  if (!navigator.serviceWorker.controller) await new Promise(r => navigator.serviceWorker.addEventListener('controllerchange', r, {once:true}));
  class NegotiationFixture extends EventTarget {
    connectionState = 'new'; iceConnectionState = 'new'; iceGatheringState = 'complete';
    createDataChannel() { return Object.assign(new EventTarget(), {readyState:'connecting',send(){}}); }
    addTransceiver() { return {}; }
    async createOffer() { return {type:'offer',sdp:'v=0\r\n'}; }
    async setLocalDescription(value) { this.localDescription = value; }
    async setRemoteDescription(value) { this.remoteDescription = value; }
    async getStats() { return new Map(); }
    getReceivers() { return []; }
    close() { this.connectionState = 'closed'; }
  }
  window.RTCPeerConnection = NegotiationFixture;
  const {initSession} = await import('/session.js');
  const noop = () => {};
  window.toasts = 0;
  window.controller = initSession({ touchViewer:false,
    getHost:()=>({name:'fixture',codecs:['VP8']}),
    getDisplay:()=>({id:'own-display',pixelWidth:1280,pixelHeight:720}),
    getPrefs:()=>({codec:'VP8',fps:30,audio:false,dataSaver:false}),getOfferFps:()=>30,
    refreshSound:noop,scheduleHide:noop,onFirstFrame:noop,onDisplayChange:()=>noop,
    getInput:()=>({releaseAll:noop}),getTransfer:()=>({resetSession:noop,showToast:()=>window.toasts++}),
    overlay:{showConnection:noop,resetHud:noop,clearSlowConnect:noop,startSlowConnectDiag:noop},
  });
  // Same pagehide adapter as app.js; no synthetic DELETE or URL rewriting.
  window.addEventListener('pagehide', () => window.controller.retireOnPageHide());
  return true;
})()"""


class Handler(http.server.SimpleHTTPRequestHandler):
    cloud = False
    serial = 0
    seen = []
    fail_delete = False
    pause = False
    entered = threading.Event()
    release = threading.Event()

    def log_message(self, *_):
        pass

    def reply(self, value, status=200, content_type='application/json'):
        data = value.encode() if isinstance(value, str) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header('Content-Type', content_type)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        cls = type(self)
        if self.path.startswith('/fixture'):
            html = (ROOT / 'web/index.html').read_text()
            self.reply(re.sub(r'<script\b[^>]*>.*?</script>', '', html, flags=re.S), content_type='text/html')
        elif self.path == '/cleanup-observer.js':
            self.reply("self.addEventListener('install',e=>self.skipWaiting());self.addEventListener('activate',e=>e.waitUntil(clients.claim()));self.addEventListener('fetch',e=>{if(e.request.method==='DELETE')e.waitUntil(clients.matchAll().then(cs=>cs.forEach(c=>c.postMessage({method:e.request.method,path:new URL(e.request.url).pathname,keepalive:e.request.keepalive}))));});", content_type='text/javascript')
        elif self.path == '/api/relay/config':
            self.reply({'mode':'cloudflare','stunUrls':[]}, 200 if cls.cloud else 404)
        else:
            super().do_GET()

    def do_POST(self):
        cls = type(self)
        self.rfile.read(int(self.headers.get('Content-Length', 0)))
        expected = '/api/relay/offer' if cls.cloud else '/api/offer'
        if self.path != expected:
            self.reply({}, 404)
            return
        cls.serial += 1
        sid = 'own-' + str(cls.serial)
        if cls.pause:
            cls.entered.set()
            if not cls.release.wait(5):
                self.reply({}, 500)
                return
        self.reply({'sessionID':sid,'sdp':'fixture-answer'})

    def do_DELETE(self):
        cls = type(self)
        cls.seen.append(self.path)
        self.reply({}, 503 if cls.fail_delete else 200)


def wait_for(predicate, label):
    end = time.monotonic() + 5
    while time.monotonic() < end:
        if predicate():
            return
        time.sleep(.01)
    raise AssertionError(label)


def main():
    results = []
    for cloud in [False, True]:
        cls = type('IsolatedHandler', (Handler,), dict(cloud=cloud, serial=0, seen=[], entered=threading.Event(), release=threading.Event()))
        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(cls, directory=str(ROOT / 'web')))
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        prefix = '/api/relay/sessions/' if cloud else '/api/sessions/'
        with tempfile.TemporaryDirectory(prefix='tr-cleanup-') as scratch:
            chrome, ws = launch_chrome(find_chrome(), Path(scratch))
            cdp = CDPClient(ws)
            try:
                _, sid = open_cdp_target(cdp)
                cdp.call('Page.navigate', {'url':f'http://127.0.0.1:{server.server_port}/fixture'}, session_id=sid)
                wait_for(lambda: cdp.evaluate("document.readyState === 'complete'", sid), 'DOM load')
                assert cdp.evaluate(SETUP, sid)
                def js(source, **kwargs):
                    return cdp.evaluate(source, sid, **kwargs)
                js('controller.connect()')
                assert js('controller.current.id') == 'own-1'
                assert js('controller.stopSession()') is True
                assert cls.seen == [prefix + 'own-1']
                js('controller.connect()'); js('controller.connect()')
                wait_for(lambda: len(cls.seen) == 2, 'reconnect deletes previous session')
                assert cls.seen[-1] == prefix + 'own-2'
                assert js('controller.current.id') == 'own-3'
                js('controller.stopSession()')
                js('controller.connect()')
                js("window.dispatchEvent(new PageTransitionEvent('pagehide'))")
                wait_for(lambda: prefix + 'own-4' in cls.seen, 'pagehide DELETE')
                wait_for(lambda: js('deletes.length') == 4, 'observed actual fetch requests')
                assert js('deletes[3].keepalive') is True
                assert js('deletes.slice(0,3).every(d=>!d.keepalive)') is True
                cls.pause = True
                js('window.pendingConnect = controller.connect(); undefined', await_promise=False)
                assert cls.entered.wait(3)
                js('controller.stopSession()')
                cls.release.set()
                js('pendingConnect')
                wait_for(lambda: prefix + 'own-5' in cls.seen, 'late answer cleanup')
                cls.pause = False; cls.fail_delete = True
                js('controller.connect()')
                assert js('controller.stopSession()') is False
                assert js('controller.getCleanupError().status') == 503
                assert js('toasts') == 1
                assert cls.seen == [prefix + f'own-{i}' for i in range(1, 7)]
                results.append({'mode':'cloud' if cloud else 'native', 'assertions':['stop','reconnect','pagehide-keepalive','late-answer','non2xx-observed','only-target-session'], 'deletes':6})
            finally:
                cls.release.set()
                cdp.close(); chrome.terminate(); chrome.wait(timeout=5)
                server.shutdown(); server.server_close()
    print(json.dumps({'PASS':results}))


if __name__ == '__main__':
    main()
