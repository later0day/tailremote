#!/usr/bin/env python3
"""Companion for CloudIPv4MediaIntegrationTests; SDP travels only over pipes.

Uses an isolated headless Chromium. Restricts the offer to numeric IPv4 UDP
candidates, then checks the real selected pair and decoded calibration pixels.
This is same-Mac controlled IPv4 negotiation, not an off-network NAT test.
"""
import json
import http.server
from pathlib import Path
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from e2e.smoke.cdp import CDPClient
from e2e.smoke.web_harness import find_chrome, launch_chrome


def main():
    stage = 'launch'
    with tempfile.TemporaryDirectory(prefix='tailremote-ipv4-chrome-') as td:
        class Page(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'text/html')
                self.end_headers()
                self.wfile.write(b'<!doctype html><title>Isolated IPv4 media test</title><body>')
            def log_message(self, *args):
                pass
        page = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Page)
        threading.Thread(target=page.serve_forever, daemon=True).start()
        chrome, ws = launch_chrome(find_chrome(), Path(td), extra_flags=[
            '--disable-features=WebRtcHideLocalIpsWithMdns',
            '--autoplay-policy=no-user-gesture-required',
        ])
        cdp = CDPClient(ws, timeout=15, handshake_timeout=15)
        try:
            target = cdp.call('Target.createTarget', {'url': f'http://127.0.0.1:{page.server_port}/'})['targetId']
            sid = cdp.call('Target.attachToTarget', {'targetId': target, 'flatten': True})['sessionId']
            cdp.call('Runtime.enable', session_id=sid)
            ready = time.monotonic() + 3
            while time.monotonic() < ready:
                if cdp.evaluate("location.protocol === 'http:' && document.readyState === 'complete' && Boolean(document.body)", sid):
                    break
                time.sleep(.02)
            else:
                raise RuntimeError('Isolated calibration page did not finish loading')
            stage = 'offer'
            offer = cdp.evaluate("""(async () => {
              const pc = window.pc = new RTCPeerConnection({iceServers: [
                {urls: ['stun:stun.cloudflare.com:3478','stun:stun.l.google.com:19302']}]});
              const video = window.video = document.createElement('video');
              video.muted = true; video.autoplay = true; document.body.append(video);
              pc.ontrack = e => { video.srcObject = new MediaStream([e.track]); video.play().catch(()=>{}); };
              pc.addTransceiver('video', {direction:'recvonly'});
              window.dc = pc.createDataChannel('ipv4-integration');
              await pc.setLocalDescription(await pc.createOffer());
              await new Promise(resolve => {
                if (pc.iceGatheringState === 'complete') return resolve();
                const timer=setTimeout(resolve, 2200);
                pc.addEventListener('icegatheringstatechange',()=>{
                  if(pc.iceGatheringState==='complete'){clearTimeout(timer);resolve();}
                });
              });
              const lines=pc.localDescription.sdp.split(/\\r?\\n/);
              let kept=0;
              const sdp=lines.filter(line=>{
                if(!line.startsWith('a=candidate:')) return true;
                const f=line.split(/\\s+/);
                const ok=f[2].toLowerCase()==='udp' && /^\\d+\\.\\d+\\.\\d+\\.\\d+$/.test(f[4]);
                if(ok) kept++; return ok;
              }).join('\\r\\n');
              if(!kept) throw new Error('No numeric IPv4 UDP candidate in isolated client');
              return {sdp, ipv4Candidates:kept};
            })()""", sid)
            # stdout is an anonymous pipe to XCTest, never a terminal/log.
            print(json.dumps({'offer': offer}), flush=True)
            stage = 'answer'
            answer = json.loads(sys.stdin.readline())
            cdp.evaluate('pc.setRemoteDescription({type:"answer",sdp:' + json.dumps(answer['sdp']) + '}).then(()=>true)', sid)
            stage = 'media'
            samples = []
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                sample = cdp.evaluate("""(async()=>{
                  const reports=await pc.getStats(); let pair=null, inbound=null;
                  reports.forEach(r=>{if(r.type==='transport'&&r.selectedCandidatePairId)pair=reports.get(r.selectedCandidatePairId);
                    if(r.type==='inbound-rtp'&&r.kind==='video')inbound=r;});
                  if(!pair) reports.forEach(r=>{if(r.type==='candidate-pair'&&r.nominated&&r.state==='succeeded')pair=r;});
                  const local=pair&&reports.get(pair.localCandidateId), remote=pair&&reports.get(pair.remoteCandidateId);
                  const family=c=>{const a=c?.address||c?.ip;return !a?'unknown':(a.includes(':')?'IPv6':(/^\\d+\\.\\d+\\.\\d+\\.\\d+$/.test(a)?'IPv4':'hidden'));};
                  return {ice:pc.iceConnectionState, connection:pc.connectionState,
                    localFamily:family(local), remoteFamily:family(remote),
                    localType:local?.candidateType||'none',remoteType:remote?.candidateType||'none',
                    protocol:local?.protocol||'none',frames:inbound?.framesDecoded||0,
                    bytes:inbound?.bytesReceived||0,packets:inbound?.packetsReceived||0,
                    width:video.videoWidth,height:video.videoHeight};
                })()""", sid)
                if sample['frames'] >= 15:
                    samples.append(sample)
                    if len(samples) == 3:
                        break
                    time.sleep(.5)
                else:
                    time.sleep(.1)
            if len(samples) != 3:
                raise RuntimeError('Decoded video did not reach three samples')
            # Chromium can hide the address of a learned prflx peer. Do not
            # invent it: require the browser's IPv4 local socket and UDP here;
            # XCTest independently requires the native socket's selected AF=4.
            if not all(s['localFamily'] == 'IPv4' and s['remoteFamily'] in ('IPv4', 'unknown') and s['protocol'] == 'udp'
                       and s['localType'] != 'relay' and s['remoteType'] != 'relay' for s in samples):
                raise RuntimeError('Selected pair is not IPv4 UDP non-relay')
            if not all(b['frames'] > a['frames'] and b['bytes'] > a['bytes'] and b['packets'] > a['packets']
                       for a, b in zip(samples, samples[1:])):
                raise RuntimeError('Video counters did not grow')
            stage = 'calibration'
            pixels = cdp.evaluate("""new Promise((resolve,reject)=>{
              const timer=setTimeout(()=>reject(new Error('No presented frame')),2000);
              video.requestVideoFrameCallback((_,meta)=>{
                clearTimeout(timer);
                const frame=new VideoFrame(video), canvas=document.createElement('canvas');
                canvas.width=frame.displayWidth;canvas.height=frame.displayHeight;
                const ctx=canvas.getContext('2d',{willReadFrequently:true});ctx.drawImage(frame,0,0);frame.close();
                const points=[[80,45],[240,45],[80,135],[240,135]];
                resolve({width:canvas.width,height:canvas.height, presented:meta.presentedFrames,
                  rgb:points.map(([x,y])=>Array.from(ctx.getImageData(x,y,1,1).data).slice(0,3))});
              });
            })""", sid)
            if (pixels['width'], pixels['height']) != (320, 180):
                raise RuntimeError('Unexpected decoded dimensions')
            for rgb, expected in zip(pixels['rgb'], [0, 255, 56, 191]):
                if not all(abs(v - expected) <= 15 for v in rgb):
                    raise RuntimeError('Decoded calibration mismatch')
            cdp.evaluate('dc.close();pc.close();video.srcObject=null;true', sid)
            print(json.dumps({'result': 'PASS', 'samples': samples, 'calibration': pixels,
                              'scope': 'same-Mac controlled IPv4-only offer, real public STUN mapping, native VT/ICE/DTLS/SRTP'}), flush=True)
            return 0
        except Exception as error:
            # CDP exceptions can contain SDP. Publish only a stage/type category.
            safe = {'result': 'FAIL', 'stage': stage, 'errorClass': type(error).__name__}
            if stage == 'media' and 'sample' in locals():
                safe['lastSample'] = sample
            print(json.dumps(safe), flush=True)
            return 1
        finally:
            try:
                cdp.call('Browser.close')
            except Exception:
                pass
            cdp.close()
            if chrome.poll() is None:
                chrome.terminate()
            chrome.wait(timeout=5)
            page.shutdown()
            page.server_close()


if __name__ == '__main__':
    sys.exit(main())
