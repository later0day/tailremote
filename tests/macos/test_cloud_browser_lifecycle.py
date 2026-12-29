"""Exercise the cloud smoke's actual owner with disposable child processes.

CDP is synthetic here to place failures at exact lifecycle boundaries. The
CloudflareWorkerdTests integration separately retains all real-browser checks.
"""
from contextlib import ExitStack, contextmanager, redirect_stdout
import base64
import errno
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

SOURCE = Path(__file__).resolve().parents[1] / 'cloud-browser-smoke.py'
spec = importlib.util.spec_from_file_location('cloud_browser_smoke', SOURCE)
smoke = importlib.util.module_from_spec(spec)
spec.loader.exec_module(smoke)

FAKE_CHROME = r'''#!/usr/bin/env python3
import json, os, pathlib, signal, subprocess, sys, time
profile = pathlib.Path(next(a.split('=', 1)[1] for a in sys.argv if a.startswith('--user-data-dir=')))
evidence = pathlib.Path(os.environ['FAKE_CHROME_EVIDENCE'])
mode = os.environ['FAKE_CHROME_MODE']
if mode in ('stubborn', 'startup-timeout'):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
child = None
if mode in ('descendant', 'stubborn'):
    code = ''' + repr("""import os, pathlib, signal, sys, time
signal.signal(signal.SIGTERM, signal.SIG_IGN)
profile = pathlib.Path(sys.argv[1])
pathlib.Path(sys.argv[2]).write_text(str(os.getpid()))
while True:
    (profile / 'Default').mkdir(exist_ok=True)
    (profile / 'Default' / 'active').write_text('owned writer')
    time.sleep(.01)
""") + r'''
    marker = str(evidence) + '.child'
    child = subprocess.Popen([sys.executable, '-c', code, str(profile), marker])
    while not pathlib.Path(marker).exists():
        time.sleep(.005)
evidence.write_text(json.dumps({'pid': os.getpid(), 'child': child.pid if child else None, 'profile': str(profile)}))
if mode == 'early-exit':
    print('controlled startup failure', file=sys.stderr, flush=True)
    sys.exit(17)
if mode != 'startup-timeout':
    (profile / 'DevToolsActivePort').write_text('9\n/devtools/browser/synthetic\n')
while True:
    time.sleep(.02)
'''


def blocked_send_lock_child(root):
    """Use the real CDP transport, with its actual non-reentrant send lock held.

    The parent owns the external deadline; the old fixture cannot reach its
    finally while trying to send Browser.close. No watchdog is added to it.
    """
    trace_path = root / 'send-lock.jsonl'
    trace_lock = threading.Lock()
    started = time.monotonic()

    def trace(event, **fields):
        with trace_lock, trace_path.open('a') as stream:
            stream.write(json.dumps({'event': event, 'elapsed': time.monotonic() - started,
                                     'monotonic_ns': time.monotonic_ns(), **fields}) + '\n')

    server = socket.socket()
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    server.settimeout(2)

    def endpoint():
        with server.accept()[0] as connection:
            connection.settimeout(6)
            request = b''
            while b'\r\n\r\n' not in request:
                chunk = connection.recv(4096)
                if not chunk:
                    raise EOFError('controlled CDP handshake closed early')
                request += chunk
            key = next(line.split(b':', 1)[1].strip() for line in request.split(b'\r\n')
                       if line.lower().startswith(b'sec-websocket-key:'))
            accept = base64.b64encode(hashlib.sha1(key + b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
            connection.sendall(b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n'
                               b'Connection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + b'\r\n\r\n')
            try:
                while connection.recv(4096):
                    pass
                trace('endpoint_eof')
            except socket.timeout:
                trace('endpoint_deadline')

    endpoint_thread = threading.Thread(target=endpoint)
    endpoint_thread.start()
    client_type = smoke.CDPClient
    real_popen = subprocess.Popen
    real_mkdtemp = tempfile.mkdtemp
    chrome = lock = client = None
    profile = None

    def spawn(*args, **kwargs):
        nonlocal chrome, profile
        chrome = real_popen(*args, **kwargs)
        profile = Path(next(a.split('=', 1)[1] for a in args[0] if a.startswith('--user-data-dir=')))
        trace('chrome_owned', pid=chrome.pid, pgid=os.getpgid(chrome.pid), profile=str(profile))
        return chrome

    def connect(_url, **kwargs):
        nonlocal client
        client = client_type(f'ws://127.0.0.1:{server.getsockname()[1]}/controlled', **kwargs)
        call = client.call

        def traced_call(method, *args, **kwargs):
            trace('rpc_entered', method=method, send_lock_held=client._ws._send_lock.locked())
            return call(method, *args, **kwargs)

        client.call = traced_call
        return client

    try:
        with mock.patch.dict(os.environ, {'FAKE_CHROME_MODE': 'stubborn',
                                         'FAKE_CHROME_EVIDENCE': str(root / 'child.json')}), \
                mock.patch.object(subprocess, 'Popen', side_effect=spawn), \
                mock.patch.object(tempfile, 'mkdtemp', side_effect=lambda **kw: real_mkdtemp(dir=root, **kw)), \
                mock.patch.object(smoke, 'CDPClient', side_effect=connect):
            with smoke.chrome_session(str(root / 'fake-chrome')) as cdp:
                lock = cdp._ws._send_lock
                assert lock.acquire(blocking=False)
                trace('send_lock_held', socket_timeout=cdp._ws._sock.gettimeout(),
                      reader_alive=cdp._reader.is_alive())
            # Verify actual socket/reader/child/profile retirement before the
            # test releases the contended lock or closes its own endpoint.
            trace('owner_returned', send_lock_held=lock.locked(), socket_fd=cdp._ws._sock.fileno(),
                  reader_alive=cdp._reader.is_alive(), chrome_returncode=chrome.poll(),
                  profile_exists=profile.exists())
            assert lock.locked() and cdp._ws._sock.fileno() == -1 and not cdp._reader.is_alive()
            assert chrome.returncode == -signal.SIGKILL and not profile.exists()
    finally:
        if lock is not None and lock.locked():
            lock.release()
        server.close()
        endpoint_thread.join(timeout=1)
        assert not endpoint_thread.is_alive(), 'controlled CDP endpoint thread leaked'
        trace('endpoint_retired', thread_alive=endpoint_thread.is_alive())


class LifecycleTests(unittest.TestCase):
    def setUp(self):
        self.started = time.monotonic()
        self.root = Path(tempfile.mkdtemp(prefix='cloud-lifecycle-regression-'))
        self.chrome = self.root / 'fake-chrome'
        self.chrome.write_text(FAKE_CHROME)
        self.chrome.chmod(0o700)
        self.evidence = self.root / 'child.json'
        self.profiles = []
        self.processes = []
        self.stdio = []
        self.cdps = []
        self.real_popen = subprocess.Popen
        self.real_mkdtemp = tempfile.mkdtemp
        self.real_rmtree = shutil.rmtree

    def tearDown(self):
        # This is also the safety net when the old source intentionally fails:
        # signal only the exact child PIDs created by this test, never a group
        # inherited from the test runner or any user's Chrome.
        print(json.dumps({
            'lifecycle_case': self._testMethodName,
            'elapsed_seconds': round(time.monotonic() - self.started, 6),
            'owned_returncodes_before_safetynet': [p.poll() for p in self.processes],
            'stdio_closed': all(handle.closed for handle in self.stdio),
            'cdp_closed': all(cdp.closed for cdp in self.cdps),
            'profiles_remaining_before_safetynet': [str(p) for p in self.profiles if p.exists()],
        }), file=sys.stderr)
        child = self._child_pid()
        for pid in ([child] if child else []):
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        for proc in self.processes:
            if proc.poll() is None:
                proc.kill()
            proc.wait(timeout=3)
        self.real_rmtree(self.root)

    def _child_pid(self):
        marker = Path(str(self.evidence) + '.child')
        return int(marker.read_text()) if marker.exists() else None

    def _assert_retired(self):
        for proc in self.processes:
            self.assertIsNotNone(proc.poll(), f'owned Chrome {proc.pid} still running')
        child = self._child_pid()
        if child:
            with self.assertRaises(ProcessLookupError, msg=f'owned profile writer {child} still alive'):
                os.kill(child, 0)
        self.assertTrue(all(handle.closed for handle in self.stdio), 'parent stderr handle left open')
        self.assertTrue(all(cdp.closed for cdp in self.cdps), 'CDP left open')

    def _assert_clean(self):
        self._assert_retired()
        self.assertTrue(self.profiles)
        self.assertTrue(all(not p.exists() for p in self.profiles), 'owned profile left behind')

    @contextmanager
    def fixture(self, mode='normal', *, executable=None):
        owner = self

        class CDP:
            def __init__(self, *_args, **_kwargs):
                if mode == 'cdp-error':
                    raise RuntimeError('controlled CDP startup failure')
                self.closed = False
                owner.cdps.append(self)

            def call(self, method, *_args, **_kwargs):
                if method == 'Browser.close' and mode != 'stubborn':
                    os.kill(owner.processes[0].pid, signal.SIGTERM)
                return {'targetId': 'target', 'sessionId': 'session'}

            def evaluate(self, *_args, **_kwargs):
                if mode == 'body-error':
                    raise RuntimeError('controlled browser assertion failure')
                return True

            def close(self):
                self.closed = True
                if mode == 'close-error':
                    raise RuntimeError('controlled CDP close failure')

        def spawn(*args, **kwargs):
            owner.stdio.append(kwargs['stderr'])
            proc = owner.real_popen(*args, **kwargs)
            owner.processes.append(proc)
            return proc

        def mkdtemp(suffix=None, prefix=None, dir=None):
            path = Path(owner.real_mkdtemp(suffix=suffix, prefix=prefix, dir=owner.root))
            owner.profiles.append(path)
            return str(path)

        with ExitStack() as stack:
            stack.enter_context(mock.patch.dict(os.environ, {
                'FAKE_CHROME_EVIDENCE': str(self.evidence), 'FAKE_CHROME_MODE': mode,
            }))
            stack.enter_context(mock.patch.object(sys, 'argv', [str(SOURCE), 'http://127.0.0.1:9/']))
            stack.enter_context(mock.patch.object(smoke, 'find_chrome', return_value=str(executable or self.chrome)))
            stack.enter_context(mock.patch.object(smoke, 'CDPClient', CDP))
            stack.enter_context(mock.patch.object(subprocess, 'Popen', side_effect=spawn))
            stack.enter_context(mock.patch.object(tempfile, 'mkdtemp', side_effect=mkdtemp))
            stack.enter_context(redirect_stdout(io.StringIO()))
            yield

    def test_normal_close_retires_before_profile_removal(self):
        def remove(path, *args, **kwargs):
            self._assert_retired()
            return self.real_rmtree(path, *args, **kwargs)

        with self.fixture(), mock.patch.object(shutil, 'rmtree', side_effect=remove):
            smoke.main()
        self._assert_clean()

    def test_contended_cdp_send_lock_cannot_block_owned_retirement(self):
        # A separate process is essential: on 9485 the synchronous RPC waits
        # forever on its real lock, so an in-process timeout cannot clean it up.
        with (self.root / 'send-lock-child.log').open('wb') as log:
            harness = self.real_popen([sys.executable, str(Path(__file__).resolve()),
                                       '--blocked-send-lock-child', str(self.root)],
                                      stdout=log, stderr=log, start_new_session=True)
        self.processes.append(harness)
        safety_net = False
        events = []
        profile = None
        try:
            try:
                harness.wait(timeout=8)
            except subprocess.TimeoutExpired:
                self.fail('fixture retirement blocked on the real CDP send lock (8s external deadline)')
            self.assertEqual(harness.returncode, 0, (self.root / 'send-lock-child.log').read_text())
        finally:
            # The exact PGID is published by our Popen owner, never discovered
            # by process name. This safety net also makes the old-source red safe.
            trace_path = self.root / 'send-lock.jsonl'
            if trace_path.exists():
                events = [json.loads(line) for line in trace_path.read_text().splitlines()]
            owned = next((x for x in events if x['event'] == 'chrome_owned'), None)
            if owned is not None:
                self.assertEqual(owned['pid'], owned['pgid'])
                profile = Path(owned['profile'])
                self.assertTrue(profile.is_relative_to(self.root))
                returned = next((x for x in events if x['event'] == 'owner_returned'), None)
                if harness.poll() is None or returned is None or returned['chrome_returncode'] is None:
                    try:
                        os.killpg(owned['pgid'], signal.SIGKILL)
                        safety_net = True
                    except ProcessLookupError:
                        pass
            if harness.poll() is None:
                os.killpg(harness.pid, signal.SIGKILL)
                safety_net = True
            harness.wait(timeout=2)
            pids = ([owned['pid']] if owned else []) + ([self._child_pid()] if self._child_pid() else [])
            deadline = time.monotonic() + 2
            for pid in pids:
                while True:
                    try:
                        os.kill(pid, 0)
                    except ProcessLookupError:
                        break
                    self.assertLess(time.monotonic(), deadline, f'owned fault PID {pid} survived safety net')
                    time.sleep(.02)
            if profile is not None and profile.exists():
                self.real_rmtree(profile)
            print(json.dumps({'r1_send_lock': events, 'external_safety_net_used': safety_net,
                              'harness_returncode': harness.returncode, 'owned_pids_absent': pids,
                              'profile_exists_after_safety_net': profile.exists() if profile else None}), file=sys.stderr)
        self.assertFalse(safety_net, 'fixed owner must retire its resources before the external safety net')
        returned = next(x for x in events if x['event'] == 'owner_returned')
        self.assertTrue(returned['send_lock_held'])
        self.assertEqual(returned['socket_fd'], -1)
        self.assertFalse(returned['reader_alive'])
        self.assertFalse(returned['profile_exists'])
        self.assertIn('endpoint_eof', [x['event'] for x in events])
        self.assertIn('endpoint_retired', [x['event'] for x in events])

    def test_leader_exit_still_retires_profile_writer(self):
        def remove(path, *args, **kwargs):
            self._assert_retired()
            return self.real_rmtree(path, *args, **kwargs)

        with self.fixture('descendant'), mock.patch.object(shutil, 'rmtree', side_effect=remove):
            smoke.main()
        self._assert_clean()

    def test_unresponsive_browser_and_writer_are_killed_within_bound(self):
        start = time.monotonic()
        with self.fixture('stubborn'):
            smoke.main()
        self.assertLess(time.monotonic() - start, 8)
        self.assertEqual(self.processes[0].returncode, -signal.SIGKILL)
        self._assert_clean()

    def test_spawn_error_still_closes_stdio_and_removes_profile(self):
        with self.fixture(executable=self.root / 'missing-chrome'):
            with self.assertRaises(FileNotFoundError):
                smoke.main()
        self._assert_clean()

    def test_early_exit_retains_startup_diagnostic(self):
        with self.fixture('early-exit'):
            with self.assertRaisesRegex(RuntimeError, '17.*|controlled startup failure') as failure:
                smoke.main()
        self.assertIn('controlled startup failure', str(failure.exception))
        self.assertEqual(self.processes[0].returncode, 17)
        self._assert_clean()

    def test_cdp_startup_error_still_retires_chrome(self):
        with self.fixture('cdp-error'):
            with self.assertRaisesRegex(RuntimeError, 'controlled CDP startup failure'):
                smoke.main()
        self._assert_clean()

    def test_assertion_failure_still_cleans_owned_resources(self):
        with self.fixture('body-error'):
            with self.assertRaisesRegex(RuntimeError, 'controlled browser assertion failure'):
                smoke.main()
        self._assert_clean()

    def test_cdp_close_error_still_attempts_process_and_profile_cleanup(self):
        with self.fixture('close-error'):
            with self.assertRaisesRegex(RuntimeError, 'controlled CDP close failure'):
                smoke.main()
        self._assert_clean()

    def test_startup_timeout_terminates_only_its_stubborn_child(self):
        start = time.monotonic()
        with self.fixture('startup-timeout'):
            with self.assertRaisesRegex(TimeoutError, 'DevToolsActivePort'):
                # Shorten only the synthetic no-port preparation window. The
                # smoke's default 30s startup and Swift's 40s limit are intact.
                with smoke.chrome_session(str(self.chrome), startup_timeout=.15):
                    self.fail('unready Chrome must never be handed to the test')
        self.assertLess(time.monotonic() - start, 8)
        self.assertEqual(self.processes[0].returncode, -signal.SIGKILL)
        self._assert_clean()

    def test_transient_profile_busy_is_retried_after_resources_retire(self):
        attempts = []

        def remove(path, *args, **kwargs):
            self._assert_retired()
            attempts.append(time.monotonic())
            if len(attempts) == 1:
                raise OSError(errno.ENOTEMPTY, 'controlled transient busy profile', str(path))
            return self.real_rmtree(path, *args, **kwargs)

        with self.fixture(), mock.patch.object(shutil, 'rmtree', side_effect=remove):
            smoke.main()
        self.assertEqual(len(attempts), 2)
        self._assert_clean()

    def test_transient_group_probe_error_still_requires_confirmed_retirement(self):
        killpg = os.killpg
        probes = []

        def probe(pgid, sig):
            if sig == 0:
                probes.append(pgid)
                if len(probes) == 1:
                    raise PermissionError(errno.EPERM, 'controlled transient group query')
            return killpg(pgid, sig)

        with self.fixture(), mock.patch.object(os, 'killpg', side_effect=probe):
            smoke.main()
        self.assertGreater(len(probes), 1)
        self._assert_clean()

    def test_unverifiable_retirement_fails_within_bound_and_retains_profile(self):
        killpg = os.killpg

        def probe(pgid, sig):
            if sig == 0:
                raise PermissionError(errno.EPERM, 'controlled persistent group query')
            return killpg(pgid, sig)

        start = time.monotonic()
        with self.fixture(), mock.patch.object(os, 'killpg', side_effect=probe):
            with self.assertRaisesRegex(TimeoutError, 'Chrome still owns profile'):
                smoke.main()
        self.assertLess(time.monotonic() - start, 8)
        self._assert_retired()
        self.assertTrue(self.profiles[0].exists(), 'unconfirmed retirement must not delete the profile')

    def test_persistent_profile_cleanup_failure_propagates(self):
        attempts = []

        def remove(path, *_args, **_kwargs):
            self._assert_retired()
            attempts.append(time.monotonic())
            raise OSError(errno.ENOTEMPTY, 'controlled persistent profile failure', str(path))

        start = time.monotonic()
        with self.fixture(), mock.patch.object(shutil, 'rmtree', side_effect=remove):
            with self.assertRaisesRegex(OSError, 'controlled persistent profile failure') as failure:
                smoke.main()
        self.assertEqual(failure.exception.errno, errno.ENOTEMPTY)
        self.assertGreaterEqual(len(attempts), 2)
        self.assertLess(time.monotonic() - start, 8)
        self._assert_retired()
        self.assertTrue(self.profiles[0].exists(), 'failure evidence must remain available')


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--blocked-send-lock-child':
        blocked_send_lock_child(Path(sys.argv[2]))
    else:
        unittest.main(verbosity=2)
