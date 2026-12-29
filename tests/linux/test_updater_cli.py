#!/usr/bin/env python3
"""Run the production Linux update CLI/parser with disposable transport.
On macOS only, compile-time pipe2/package-DB adapters supply the missing OS
environment. No runtime product test flag, package install, or host is used.
"""
import http.server
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import threading
import unittest

ROOT = Path(__file__).resolve().parents[2]
ENDPOINT = "https://github.com/later0day/tailremote/releases/latest/download/latest.json"


def fixture():
    files = {
        "linux-deb-amd64": "tailremote_9.9.9_amd64.deb",
        "linux-deb-arm64": "tailremote_9.9.9_arm64.deb",
        "linux-arch-x86_64": "tailremote-9.9.9-1-x86_64.pkg.tar.zst",
    }
    return {"repository": "later0day/tailremote", "channel": "fork", "version": "9.9.9",
            "platforms": {key: {"version": "9.9.9",
                               "urls": ["https://github.com/later0day/tailremote/releases/download/v9.9.9/" + file],
                               "sha256": "a" * 64} for key, file in files.items()}}


class Response(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.server.requests += 1
        body = self.server.body
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class ProductionUpdateCLI(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix="tailremote-update-cli-")
        cls.base = Path(cls.scratch.name)
        cls.binary = cls.base / "update-cli"
        driver = cls.base / "main.c"
        driver.write_text('#include "cli/tr_cli.h"\n#include <stdio.h>\n'
                          'int tr_cli_fail(const char *m){fputs(m,stderr);fputc(10,stderr);return 1;}\n'
                          'int main(int n,char **v){return tr_cli_cmd_update(n-1,v+1);}\n')
        adapter = cls.base / "mac-compat.h"
        adapter.write_text("""#ifdef __APPLE__
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>
static inline int test_pipe2(int fd[2],int flags) {
 if(flags!=O_CLOEXEC){errno=EINVAL;return -1;}
 if(pipe(fd))return -1;
 if(fcntl(fd[0],F_SETFD,FD_CLOEXEC)||fcntl(fd[1],F_SETFD,FD_CLOEXEC)){
  int saved=errno;close(fd[0]);close(fd[1]);errno=saved;return -1;
 }return 0;
}
static inline int test_access(const char *p,int mode) {
 if(strcmp(p,"/var/lib/dpkg/status")==0)return 0;
 if(strcmp(p,"/var/lib/pacman/local")==0){errno=ENOENT;return -1;}
 return access(p,mode);
}
#define pipe2 test_pipe2
#define access test_access
#endif
""")
        # Only the error-output boundary is supplied by the test driver.
        # The update command, subprocess transport and parser are production.
        sources = ["linux/src/cli/tr_cli_service.c",
                   "linux/src/host/tr_update.c", "linux/src/tr_json.c",
                   "linux/src/tr_proc.c", "linux/src/util/tr_proc_spawn.c"]
        command = [os.environ.get("CC", "cc"), "-std=c11", "-D_GNU_SOURCE", "-Wall", "-Wextra", "-Werror",
                   "-ffunction-sections", "-fdata-sections", "-I" + str(ROOT / "linux/include"),
                   "-I" + str(ROOT / "linux/src"), "-include", str(adapter), str(driver)]
        compiler_version = subprocess.check_output([command[0], "--version"], text=True)
        if "clang" not in compiler_version.lower() and "Free Software Foundation" in compiler_version:
            # Match the existing Linux CMake test policy for GCC.
            command += ["-Wno-format-truncation"]
        command += [str(ROOT / source) for source in sources]
        command += ["-pthread", "-Wl,-dead_strip" if sys.platform == "darwin" else "-Wl,--gc-sections",
                    "-o", str(cls.binary)]
        print("Component compile:", shlex.join(command), flush=True)
        subprocess.run(command, cwd=ROOT, check=True)
        cls.http = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Response)
        cls.http.body = b"{}"
        cls.http.requests = 0
        cls.thread = threading.Thread(target=cls.http.serve_forever, daemon=True)
        cls.thread.start()
        bindir = cls.base / "bin"
        bindir.mkdir()
        transport = bindir / "curl"
        transport.write_text("#!" + sys.executable + """
import os,sys,urllib.request
assert sys.argv[-1]==os.environ['EXPECTED_MANIFEST']
opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
try:
 response=opener.open(os.environ['FIXTURE_SERVER'],timeout=2)
except OSError:
 sys.exit(1)
sys.stdout.buffer.write(response.read())
sys.stdout.write('\\nTAILREMOTE_HTTP_STATUS='+str(response.code)+'\\nTAILREMOTE_REDIRECT=\\n')
""")
        transport.chmod(0o755)
        cls.environment = {**os.environ, "PATH": str(bindir) + os.pathsep + os.environ.get("PATH", ""),
                           "EXPECTED_MANIFEST": ENDPOINT,
                           "FIXTURE_SERVER": "http://127.0.0.1:" + str(cls.http.server_port) + "/latest.json",
                           "TAILREMOTE_UPDATE_URL": ENDPOINT}

    @classmethod
    def tearDownClass(cls):
        cls.http.shutdown()
        cls.http.server_close()
        cls.thread.join(timeout=3)
        cls.scratch.cleanup()

    def check(self, payload, endpoint=ENDPOINT):
        self.http.body = json.dumps(payload).encode()
        env = {**self.environment, "TAILREMOTE_UPDATE_URL": endpoint}
        return subprocess.run([str(self.binary), "--check"], env=env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=8)

    def test_valid_fork_emits_full_hashed_command(self):
        result = self.check(fixture())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Latest:   9.9.9", result.stdout)
        self.assertIn("Release:  https://github.com/later0day/tailremote/releases/tag/v9.9.9", result.stdout)
        self.assertIn("Command:", result.stdout)
        self.assertIn("sha256sum -c -", result.stdout)
        command = next(line for line in result.stdout.splitlines() if line.startswith("Command:"))
        self.assertGreater(len(command), 1024)
        self.assertNotIn("LewisOrton", result.stdout)

    def test_unsafe_http_is_rejected_without_transport(self):
        before = self.http.requests
        result = self.check(fixture(), "http://127.0.0.1:1/latest.json")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Could not check for updates.", result.stderr)
        self.assertEqual(before, self.http.requests)

    def test_missing_channel_and_old_manifest_are_errors(self):
        result = self.check({"version": "1.0.0"})
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("Up to date", result.stdout)

    def test_missing_or_invalid_hash_does_not_emit_command(self):
        for value in [None, "bad", "z" * 64]:
            with self.subTest(hash=value):
                data = fixture()
                for item in data["platforms"].values():
                    if value is None:
                        del item["sha256"]
                    else:
                        item["sha256"] = value
                result = self.check(data)
                self.assertEqual(result.returncode, 1)
                self.assertNotIn("Command:", result.stdout)

    def test_cross_repository_metadata_is_rejected(self):
        data = fixture()
        data["repository"] = "LewisOrton/tailremote"
        result = self.check(data)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("Command:", result.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
