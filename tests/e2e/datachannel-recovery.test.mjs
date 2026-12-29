import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { readFile, mkdtemp, rm, access } from 'node:fs/promises';
import { accessSync, constants } from 'node:fs';
import { spawn } from 'node:child_process';
import { once, EventEmitter } from 'node:events';
import { PassThrough } from 'node:stream';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
function findChrome() {
  if (process.env.WEB_E2E_CHROME) return process.env.WEB_E2E_CHROME;
  for (const name of ['google-chrome', 'chromium', 'chromium-browser']) {
    for (const directory of (process.env.PATH || '').split(path.delimiter)) {
      const candidate = path.join(directory, name);
      try { accessSync(candidate, constants.X_OK); return candidate; } catch {}
    }
  }
  const macChrome = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
  try { accessSync(macChrome, constants.X_OK); return macChrome; } catch {}
  throw new Error('Chromium not found; set WEB_E2E_CHROME');
}
const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Register synchronously after spawn. Neither promise rejects before a caller
// attaches a handler, and an error is not mistaken for stdio having closed.
function observeChild(proc) {
  let closed = false;
  let resolveClose, resolveFailure;
  const errors = [];
  const close = new Promise((resolve) => { resolveClose = resolve; });
  const failure = new Promise((resolve) => { resolveFailure = resolve; });
  proc.on('error', (error) => {
    errors.push(error);
    resolveFailure({ error });
  });
  proc.once('close', (code, signal) => {
    closed = true;
    resolveClose({ code, signal });
    resolveFailure({ code, signal });
  });
  return { close, failure, errors, isClosed: () => closed };
}

async function bounded(promise, milliseconds) {
  let timer;
  try {
    return await Promise.race([
      promise.then((value) => ({ completed: true, value })),
      new Promise((resolve) => {
        timer = setTimeout(() => resolve({ completed: false }), milliseconds);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
}

async function cleanupBrowser({ proc, child, server, profile, ws,
  terminateMs = 2000, killMs = 1000, serverCloseMs = 1000, removeProfile = rm }) {
  const errors = [];
  try {
    try { ws?.close(); } catch (error) { errors.push(error); }
    if (!child.isClosed()) {
      try { proc.kill('SIGTERM'); } catch (error) { errors.push(error); }
      if (!(await bounded(child.close, terminateMs)).completed) {
        errors.push(new Error('Chrome close timed out after SIGTERM'));
        // Only this spawn's child; never signal a process group/user Chrome.
        try { proc.kill('SIGKILL'); } catch (error) { errors.push(error); }
        if (!(await bounded(child.close, killMs)).completed) {
          errors.push(new Error('Chrome stdio close timed out after SIGKILL'));
          // A stuck inherited pipe must not make subsequent cleanup await it.
          for (const stream of proc.stdio || []) {
            try { stream?.destroy(); } catch (error) { errors.push(error); }
          }
        }
      }
    }
  } catch (error) {
    errors.push(error);
  } finally {
    try {
      server.closeAllConnections();
      const closing = new Promise((resolve) => {
        server.close((error) => resolve({ error }));
      });
      const result = await bounded(closing, serverCloseMs);
      if (!result.completed) throw new Error('Fixture server close timed out');
      if (result.value.error) throw result.value.error;
    } catch (error) {
      errors.push(error);
    } finally {
      try {
        await removeProfile(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
      } catch (error) {
        errors.push(error);
      }
    }
  }
  errors.push(...child.errors);
  if (errors.length) throw new AggregateError(errors, 'Browser fixture cleanup failed');
}

function installPeer() {
  const originalFetch = window.fetch.bind(window);
  window.peers = [];
  window.inputPackets = [];
  window.fetch = async (url, init) => {
    if (url !== '/api/offer') return originalFetch(url, init);
    const previous = window.peers.at(-1);
    if (previous) {
      clearInterval(previous.timer);
      previous.pc.close();
      previous.stream.getTracks().forEach((track) => track.stop());
    }
    const pc = new RTCPeerConnection({ iceServers: [] });
    const canvas = document.createElement('canvas');
    canvas.width = 640;
    canvas.height = 360;
    const context = canvas.getContext('2d');
    let frame = 0;
    const timer = setInterval(() => {
      context.fillStyle = `hsl(${frame++ % 360} 70% 50%)`;
      context.fillRect(0, 0, 640, 360);
    }, 33);
    const stream = canvas.captureStream(30);
    const peer = { pc, timer, stream, channels: {} };
    window.peers.push(peer);
    pc.ondatachannel = ({ channel }) => {
      peer.channels[channel.label] = channel;
      channel.binaryType = 'arraybuffer';
      channel.onmessage = ({ data }) => {
        if (data instanceof ArrayBuffer) window.inputPackets.push(Array.from(new Uint8Array(data)));
      };
    };
    await pc.setRemoteDescription({ type: 'offer', sdp: JSON.parse(init.body).sdp });
    pc.addTrack(stream.getVideoTracks()[0], stream);
    await pc.setLocalDescription(await pc.createAnswer());
    if (pc.iceGatheringState !== 'complete') {
      await new Promise((resolve) => {
        pc.addEventListener('icegatheringstatechange', () => {
          if (pc.iceGatheringState === 'complete') resolve();
        });
      });
    }
    return new Response(JSON.stringify({ sessionID: `peer-${window.peers.length}`, sdp: pc.localDescription.sdp }), {
      headers: { 'Content-Type': 'application/json' },
    });
  };
}

async function startServer() {
  const server = http.createServer(async (req, res) => {
    const pathname = new URL(req.url, 'http://localhost').pathname;
    if (pathname.startsWith('/api/')) {
      const body = pathname === '/api/status' ? {
        name: 'DataChannel test', platform: 'macos', screenRecording: true, sameDevice: false,
        virtualDisplays: false, codecs: ['H264'], update: null,
        displays: [{ id: 'display-1', name: 'Display', primary: true, width: 640, height: 360,
          pixelWidth: 640, pixelHeight: 360, refreshRate: 60, isVirtual: false, cursorBaked: false }],
      } : { ok: true };
      res.setHeader('Content-Type', 'application/json');
      res.end(JSON.stringify(body));
      return;
    }
    const file = pathname === '/' || pathname.startsWith('/display/') ? 'index.html' : pathname.slice(1);
    try {
      const content = await readFile(path.join(root, 'web', file));
      res.setHeader('Content-Type', ({ '.js': 'text/javascript', '.html': 'text/html', '.css': 'text/css',
        '.svg': 'image/svg+xml' })[path.extname(file)] || 'application/octet-stream');
      res.end(content);
    } catch {
      res.writeHead(404).end();
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  return server;
}

async function connectCdp(proc, child) {
  const address = await new Promise((resolve, reject) => {
    let stderr = '';
    const finish = (error, value) => {
      clearTimeout(timer);
      proc.stderr.removeListener('data', onData);
      if (error) reject(error); else resolve(value);
    };
    const timer = setTimeout(() => finish(new Error('Chrome startup timeout')), 15000);
    const onData = (data) => {
      stderr += data;
      const match = stderr.match(/DevTools listening on (ws:\/\/\S+)/);
      if (match) finish(null, match[1]);
    };
    proc.stderr.on('data', onData);
    child.failure.then(({ error }) => {
      finish(error || new Error('Chrome closed before DevTools startup'));
    });
  });
  const browserPort = new URL(address).port;
  const targets = await (await fetch(`http://127.0.0.1:${browserPort}/json/list`)).json();
  const ws = new WebSocket(targets.find((target) => target.type === 'page').webSocketDebuggerUrl);
  await once(ws, 'open');
  let id = 0;
  const pending = new Map();
  ws.addEventListener('message', ({ data }) => {
    const message = JSON.parse(data);
    const entry = pending.get(message.id);
    if (!entry) return;
    pending.delete(message.id);
    clearTimeout(entry.timer);
    if (message.error) entry.reject(new Error(message.error.message));
    else entry.resolve(message.result);
  });
  const send = (method, params = {}) => new Promise((resolve, reject) => {
    const requestId = ++id;
    const timer = setTimeout(() => { pending.delete(requestId); reject(new Error(`CDP timeout: ${method}`)); }, 15000);
    pending.set(requestId, { resolve, reject, timer });
    ws.send(JSON.stringify({ id: requestId, method, params }));
  });
  const evaluate = async (expression) => {
    const result = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw new Error(JSON.stringify(result.exceptionDetails));
    return result.result.value;
  };
  const wait = async (expression, timeout = 12000) => {
    const end = Date.now() + timeout;
    while (Date.now() < end) {
      const result = await evaluate(expression);
      if (result) return result;
      await delay(25);
    }
    throw new Error(`Timed out: ${expression}`);
  };
  return { ws, send, evaluate, wait };
}

const ready = `(() => {
  const peer = window.peers?.at(-1);
  const video = document.getElementById('screen');
  return peer?.pc.connectionState === 'connected' && peer.channels.input?.readyState === 'open' &&
    peer.channels.mouse?.readyState === 'open' && video?.videoWidth > 0 && !video.paused &&
    document.getElementById('connection').hidden;
})()`;

test('real DataChannel loss recovers input while RTP stays connected', { timeout: 45000 }, async (t) => {
  const chrome = findChrome();
  const server = await startServer();
  const profile = await mkdtemp(path.join(tmpdir(), 'tailremote-dc-'));
  const proc = spawn(chrome, ['--headless=new', '--disable-gpu', '--no-first-run',
    '--no-default-browser-check', '--autoplay-policy=no-user-gesture-required',
    '--remote-debugging-port=0', `--user-data-dir=${profile}`, 'about:blank'], { stdio: ['ignore', 'ignore', 'pipe'] });
  const child = observeChild(proc);
  let cdp;
  try {
    cdp = await connectCdp(proc, child);
    await cdp.send('Page.enable');
    await cdp.send('Page.addScriptToEvaluateOnNewDocument', { source: `(${installPeer.toString()})()` });
    await cdp.send('Page.navigate', { url: `http://127.0.0.1:${server.address().port}/` });
    await cdp.wait(ready);

    await t.test('remote input close starts a new session and restores key delivery', async () => {
      const before = await cdp.evaluate(`(() => {
        const peer = window.peers.at(-1);
        window.closedPeer = peer;
        const frames = document.getElementById('screen').getVideoPlaybackQuality().totalVideoFrames;
        peer.channels.input.close();
        return { offers: window.peers.length, frames };
      })()`);
      await cdp.wait(`window.closedPeer.channels.input.readyState === 'closed'`);
      assert.equal(await cdp.evaluate(`window.closedPeer.pc.connectionState`), 'connected');
      const frames = await cdp.wait(`(() => {
        const frames = document.getElementById('screen').getVideoPlaybackQuality().totalVideoFrames;
        return window.peers.length === ${before.offers} && frames > ${before.frames} ? frames : false;
      })()`, 2000);
      assert.ok(frames > before.frames);
      await cdp.wait(`window.peers.length === ${before.offers + 1} && (${ready})`, 4000);
      await cdp.evaluate(`document.getElementById('stage').focus(); window.inputPackets.length = 0`);
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65 });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65 });
      await cdp.wait(`window.inputPackets.some(p => p[0] === 5) && window.inputPackets.some(p => p[0] === 6)`);
      await delay(600);
      assert.equal(await cdp.evaluate('window.peers.length'), before.offers + 1);
      t.diagnostic(JSON.stringify({ before, framesAfterClose: frames, offersAfterRecovery: before.offers + 1 }));
    });

    await t.test('keypress resumes paused video and preserves input recovery', async () => {
      const offers = await cdp.evaluate(`(() => {
        const video = document.getElementById('screen');
        video.pause();
        document.getElementById('stage').focus();
        window.videoResumed = false;
        video.addEventListener('playing', () => { window.videoResumed = true; }, { once: true });
        window.closedPeer = window.peers.at(-1);
        window.closedPeer.channels.input.close();
        return window.peers.length;
      })()`);
      await cdp.wait(`window.closedPeer.channels.input.readyState === 'closed' &&
        !document.getElementById('connection').hidden`);
      assert.equal(await cdp.evaluate(`window.closedPeer.pc.connectionState`), 'connected');
      assert.equal(await cdp.evaluate(`document.getElementById('screen').paused`), true);
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65 });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'a', code: 'KeyA', windowsVirtualKeyCode: 65 });
      await cdp.wait(`window.videoResumed && !document.getElementById('screen').paused &&
        window.peers.length === ${offers}`, 2000);
      await cdp.wait(`window.peers.length === ${offers + 1} && (${ready})`, 4000);
      await cdp.evaluate(`document.getElementById('stage').focus(); window.inputPackets.length = 0`);
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'b', code: 'KeyB', windowsVirtualKeyCode: 66 });
      await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'b', code: 'KeyB', windowsVirtualKeyCode: 66 });
      await cdp.wait(`window.inputPackets.some(p => p[0] === 5) && window.inputPackets.some(p => p[0] === 6)`);
    });

    await t.test('intentional reconnect retires old channels without extra offers', async () => {
      const offers = await cdp.evaluate('window.peers.length');
      await cdp.evaluate(`document.getElementById('reconnect').click()`);
      await cdp.wait(`window.peers.length === ${offers + 1} && (${ready})`);
      await delay(800);
      assert.equal(await cdp.evaluate('window.peers.length'), offers + 1);
    });

    await t.test('mouse close keeps reliable input available', async () => {
      const offers = await cdp.evaluate('window.peers.length');
      await cdp.evaluate(`window.peers.at(-1).channels.mouse.close()`);
      await cdp.wait(`window.peers.at(-1).channels.mouse.readyState === 'closed'`);
      await delay(600);
      assert.equal(await cdp.evaluate('window.peers.length'), offers);
      assert.equal(await cdp.evaluate(`window.peers.at(-1).channels.input.readyState`), 'open');
    });

    await t.test('empty-code Right Shift delivers ShiftRight and resets cleanly on DataChannel close', async () => {
      await cdp.evaluate(`(() => {
        const stage = document.getElementById('stage');
        stage.focus();
        window.inputPackets.length = 0;
        const fire = (type, key, code, extra = {}) => stage.dispatchEvent(new KeyboardEvent(type, {
          key, code, bubbles: true, cancelable: true, ...extra,
        }));
        fire('keydown', 'Shift', '', { location: 2, shiftKey: true });
        fire('keydown', 'A', 'KeyA', { shiftKey: true });
        fire('keyup', 'A', 'KeyA', { shiftKey: true });
        fire('keyup', 'Shift', '', { location: 2, shiftKey: false });
      })()`);
      await cdp.wait(`window.inputPackets.filter(p => p[0] === 5 || p[0] === 6).length >= 4`);
      const decoded = await cdp.evaluate(`(() => {
        const dec = new TextDecoder();
        return window.inputPackets
          .filter(p => p[0] === 5 || p[0] === 6)
          .map(p => ({ op: p[0], mods: p[1], code: dec.decode(new Uint8Array(p.slice(4, 4 + p[3]))) }));
      })()`);
      assert.deepEqual(decoded, [
        { op: 5, mods: 1, code: 'ShiftRight' },
        { op: 5, mods: 1, code: 'KeyA' },
        { op: 6, mods: 1, code: 'KeyA' },
        { op: 6, mods: 0, code: 'ShiftRight' },
      ]);

      // Hold empty-code Right Shift, close reliable DataChannel, recover, then verify clean location-0 Shift state.
      const offers = await cdp.evaluate(`(() => {
        const stage = document.getElementById('stage');
        stage.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift', code: '', location: 2, shiftKey: true, bubbles: true, cancelable: true }));
        window.closedPeer = window.peers.at(-1);
        window.closedPeer.channels.input.close();
        return window.peers.length;
      })()`);
      await cdp.wait(`window.peers.length === ${offers + 1} && (${ready})`, 5000);
      await cdp.evaluate(`(() => {
        const stage = document.getElementById('stage');
        stage.focus();
        window.inputPackets.length = 0;
        stage.dispatchEvent(new KeyboardEvent('keydown', { key: 'Shift', code: '', location: 0, shiftKey: true, bubbles: true, cancelable: true }));
        stage.dispatchEvent(new KeyboardEvent('keyup', { key: 'Shift', code: '', location: 0, shiftKey: false, bubbles: true, cancelable: true }));
      })()`);
      await cdp.wait(`window.inputPackets.filter(p => p[0] === 5 || p[0] === 6).length >= 2`);
      const afterRecovery = await cdp.evaluate(`(() => {
        const dec = new TextDecoder();
        return window.inputPackets
          .filter(p => p[0] === 5 || p[0] === 6)
          .map(p => ({ op: p[0], mods: p[1], code: dec.decode(new Uint8Array(p.slice(4, 4 + p[3]))) }));
      })()`);
      assert.deepEqual(afterRecovery, [
        { op: 5, mods: 1, code: 'ShiftLeft' },
        { op: 6, mods: 0, code: 'ShiftLeft' },
      ]);
    });
  } finally {
    await cleanupBrowser({ proc, child, server, profile, ws: cdp?.ws });
  }
});

async function cleanupFixture() {
  const server = http.createServer((req, res) => res.end('owned fixture'));
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const profile = await mkdtemp(path.join(tmpdir(), 'tailremote-cleanup-'));
  return { server, profile };
}

async function cleanupOutcome(resources) {
  const result = await bounded(cleanupBrowser(resources).then(
    () => ({ ok: true }), (error) => ({ error })), 2500);
  assert.equal(result.completed, true, 'cleanup must finish independently of the main test timeout');
  return result.value;
}

async function assertResourcesGone({ server, profile }) {
  assert.equal(server.listening, false);
  await assert.rejects(access(profile), { code: 'ENOENT' });
}

// Last-resort disposal for a failing fault regression, not an alternate
// implementation of the tested shutdown ladder.
async function disposeFaultFixture({ server, profile }, proc, child) {
  if (proc && !child.isClosed()) proc.kill('SIGKILL');
  if (server.listening) {
    server.closeAllConnections();
    server.close();
  }
  await rm(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
}

test('browser cleanup: early close is cached before CDP and finally', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = spawn(process.execPath, ['-e', 'process.exit(0)'], { stdio: ['ignore', 'ignore', 'pipe'] });
  const child = observeChild(proc);
  try {
    assert.equal((await bounded(child.close, 1500)).completed, true);
    await assert.rejects(connectCdp(proc, child), /closed before DevTools/);
    assert.deepEqual(await cleanupOutcome({ ...fixture, proc, child }), { ok: true });
    await assertResourcesGone(fixture);
  } finally {
    await disposeFaultFixture(fixture, proc, child);
  }
});

test('browser cleanup: early spawn error is observed and resources still close', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = spawn(path.join(fixture.profile, 'nonexistent-chrome'), [], { stdio: ['ignore', 'ignore', 'pipe'] });
  const child = observeChild(proc);
  try {
    assert.equal((await bounded(child.close, 1500)).completed, true);
    assert.equal(child.errors[0]?.code, 'ENOENT');
    await assert.rejects(connectCdp(proc, child), { code: 'ENOENT' });
    assert.ok((await cleanupOutcome({ ...fixture, proc, child })).error instanceof AggregateError);
    await assertResourcesGone(fixture);
  } finally {
    await disposeFaultFixture(fixture, proc, child);
  }
});

test('browser cleanup: unresponsive own child is killed and timeout is a failure', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = spawn(process.execPath, ['-e',
    'process.on("SIGTERM",()=>{});process.stdout.write("ready");setInterval(()=>{},1000)'],
    { stdio: ['ignore', 'pipe', 'pipe'] });
  const child = observeChild(proc);
  try {
    assert.equal((await bounded(once(proc.stdout, 'data'), 1500)).completed, true);
    const result = await cleanupOutcome({ ...fixture, proc, child, terminateMs: 25 });
    assert.ok(result.error instanceof AggregateError);
    assert.ok(result.error.errors.some((error) => /after SIGTERM/.test(error.message)));
    assert.equal(child.isClosed(), true);
    assert.equal(proc.signalCode, 'SIGKILL');
    await assertResourcesGone(fixture);
  } finally {
    await disposeFaultFixture(fixture, proc, child);
  }
});

test('browser cleanup: exit without stdio close has its own deadline', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = new EventEmitter();
  proc.stdio = [new PassThrough(), new PassThrough(), new PassThrough()];
  const signals = [];
  proc.kill = (signal) => { signals.push(signal); return false; };
  const child = observeChild(proc);
  proc.exitCode = 0;
  proc.emit('exit', 0, null); // deliberately not 'close'
  try {
    const result = await cleanupOutcome({ ...fixture, proc, child, terminateMs: 15, killMs: 15 });
    assert.ok(result.error instanceof AggregateError);
    assert.ok(result.error.errors.some((error) => /stdio close timed out/.test(error.message)));
    assert.deepEqual(signals, ['SIGTERM', 'SIGKILL']);
    assert.ok(proc.stdio.every((stream) => stream.destroyed));
    await assertResourcesGone(fixture);
  } finally {
    await disposeFaultFixture(fixture);
  }
});

test('browser cleanup: server close error does not skip profile removal', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = new EventEmitter();
  const child = observeChild(proc);
  proc.emit('close', 0, null);
  const close = fixture.server.close.bind(fixture.server);
  fixture.server.close = (callback) => close(() => callback(new Error('fixture server close error')));
  try {
    const result = await cleanupOutcome({ ...fixture, proc, child });
    assert.ok(result.error instanceof AggregateError);
    assert.ok(result.error.errors.some((error) => error.message === 'fixture server close error'));
    await assertResourcesGone(fixture);
  } finally {
    await disposeFaultFixture(fixture);
  }
});

test('browser cleanup: persistent profile removal failure is not swallowed', { timeout: 5000 }, async () => {
  const fixture = await cleanupFixture();
  const proc = new EventEmitter();
  const child = observeChild(proc);
  proc.emit('close', 0, null);
  let attempted = false;
  try {
    const result = await cleanupOutcome({ ...fixture, proc, child,
      removeProfile: async (profile, options) => {
        attempted = true;
        assert.equal(profile, fixture.profile);
        assert.deepEqual(options, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
        throw Object.assign(new Error('persistent fixture removal failure'), { code: 'ENOTEMPTY' });
      } });
    assert.equal(attempted, true);
    assert.ok(result.error instanceof AggregateError);
    assert.ok(result.error.errors.some((error) => error.code === 'ENOTEMPTY'));
    assert.equal(fixture.server.listening, false);
    await access(fixture.profile);
  } finally {
    await disposeFaultFixture(fixture);
  }
});
