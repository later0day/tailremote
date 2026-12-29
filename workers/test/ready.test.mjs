import test from 'node:test';
import assert from 'node:assert/strict';
import { fork } from 'node:child_process';
import { mkdtemp, readFile, readdir, rm, stat, mkdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

async function within(promise, ms) {
  let timer;
  try {
    return await Promise.race([promise, new Promise((_, reject) => {
      timer = setTimeout(() => reject(new Error(`fixture deadline ${ms}ms exceeded`)), ms);
    })]);
  } finally { clearTimeout(timer); }
}

function serve(readyPath, barrier = false, shutdownStdin = false) {
  const child = fork(new URL('./serve.mjs', import.meta.url), [], {
    execArgv: barrier ? ['--import', new URL('./ready-write-barrier.mjs', import.meta.url).href] : [],
    env: { ...process.env, CF_TEST_READY_PATH: readyPath, CF_TEST_CONTROL: '1',
      CF_TEST_SHUTDOWN_STDIN: shutdownStdin ? '1' : '0', WRANGLER_SEND_METRICS: 'false' },
    stdio: [shutdownStdin ? 'pipe' : 'ignore', 'ignore', 'pipe', 'ipc'],
  });
  let stderr = '';
  child.stderr.setEncoding('utf8').on('data', data => { stderr += data; });
  const exited = new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', (code, signal) => resolve({ code, signal }));
  });
  const closed = new Promise(resolve => child.once('close', (code, signal) => resolve({ code, signal })));
  async function stop() {
    if (child.exitCode === null && child.signalCode === null) {
      if (child.connected) child.send('finish');
      child.kill('SIGTERM');
      try { await within(exited, 3000); }
      catch { child.kill('SIGKILL'); await within(exited, 2000); }
    }
  }
  return { child, exited, closed, stop, stderr: () => stderr };
}

test('opt-in stdin EOF disposes the real worker before clean exit and stdio close', { timeout: 12000 }, async t => {
  const scratch = await mkdtemp(path.join(tmpdir(), 'tailremote-worker-stop-'));
  let fixture;
  t.after(async () => {
    try { await fixture?.stop(); }
    finally { await rm(scratch, { recursive: true, force: true }); }
  });
  const ready = path.join(scratch, 'ready.json');
  fixture = serve(ready, false, true);
  const deadline = performance.now() + 7000;
  while (true) {
    try { JSON.parse(await readFile(ready, 'utf8')); break; }
    catch (error) {
      if (error.code !== 'ENOENT' || performance.now() >= deadline) throw error;
      await delay(5);
    }
  }
  fixture.child.stdin.end();
  assert.deepEqual(await within(fixture.exited, 2000), { code: 0, signal: null });
  assert.deepEqual(await within(fixture.closed, 1000), { code: 0, signal: null });
});

test('ready handshake hides controlled empty and partial writes before publishing a complete record', { timeout: 10000 }, async t => {
  const scratch = await mkdtemp(path.join(tmpdir(), 'tailremote-ready-'));
  let fixture;
  t.after(async () => {
    try { await fixture?.stop(); }
    finally { await rm(scratch, { recursive: true, force: true }); }
  });
  const ready = path.join(scratch, 'ready.json');
  const start = performance.now();
  fixture = serve(ready, true);
  function nextStage() { return within(Promise.race([
    new Promise(resolve => fixture.child.once('message', resolve)),
    fixture.exited.then(exit => { throw new Error(`early child exit ${JSON.stringify(exit)}: ${fixture.stderr()}`); }),
  ]), 7000); }
  let stage = await nextStage();
  const held = [];
  for (const bytes of [0, 1]) {
    assert.equal(stage.bytes, bytes);
    assert.equal((await readFile(stage.partialPath, 'utf8')).length, bytes);
    for (let i = 0; i < 20; i++) {
      await assert.rejects(stat(ready), { code: 'ENOENT' }, `consumer must not see the ${bytes}-byte record`);
    }
    held.push({ bytes, atMs: performance.now() - start, observations: 20 });
    if (bytes === 0) {
      const partial = nextStage();
      fixture.child.send('finish-empty');
      stage = await partial;
    }
  }
  fixture.child.send('finish');
  const deadline = performance.now() + 1500;
  while (true) {
    try { await stat(ready); break; }
    catch (error) {
      if (error.code !== 'ENOENT' || performance.now() >= deadline) throw error;
      await delay(5);
    }
  }
  const record = JSON.parse(await readFile(ready, 'utf8'));
  assert.deepEqual(Object.keys(record).sort(), ['controlURL', 'url']);
  for (const value of Object.values(record)) {
    const url = new URL(value);
    assert.equal(url.hostname, '127.0.0.1');
    assert.equal(url.protocol, 'http:');
    assert.ok(Number(url.port) > 0);
  }
  assert.equal((await stat(ready)).mode & 0o777, 0o600);
  assert.deepEqual(await readdir(scratch), ['ready.json']);
  t.diagnostic(JSON.stringify({ held, completePublishedMs: performance.now() - start }));
});

for (const failure of ['missing-parent', 'rename-to-directory']) {
  test(`ready publisher exposes ${failure} as a bounded child failure`, { timeout: 10000 }, async t => {
    const scratch = await mkdtemp(path.join(tmpdir(), 'tailremote-ready-error-'));
    let fixture;
    t.after(async () => {
      try { await fixture?.stop(); }
      finally { await rm(scratch, { recursive: true, force: true }); }
    });
    const ready = path.join(scratch, failure === 'missing-parent' ? 'missing/ready.json' : 'ready.json');
    if (failure === 'rename-to-directory') await mkdir(ready);
    const start = performance.now();
    fixture = serve(ready);
    const exit = await within(fixture.exited, 7000);
    assert.notEqual(exit.code, 0);
    assert.equal(exit.signal, null);
    assert.match(fixture.stderr(), failure === 'missing-parent' ? /ENOENT/ : /EISDIR|ENOTDIR/);
    assert.deepEqual(await readdir(scratch), failure === 'missing-parent' ? [] : ['ready.json']);
    t.diagnostic(JSON.stringify({ failure, exit, elapsedMs: performance.now() - start }));
  });
}
