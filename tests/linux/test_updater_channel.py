#!/usr/bin/env python3
"""Execute production C policy and generated shell against disposable boundaries.
No package is downloaded or installed; SHA-256 uses the system implementation.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
OWN = "https://github.com/later0day/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb"
CDN = "https://release-assets.githubusercontent.com/github-production-release-asset/1/fixture?sig=fixture"
FOREIGN = "https://github.com/LewisOrton/tailremote/releases/download/v9.9.9/tailremote_9.9.9_amd64.deb"


class ProductionUpdaterContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix="tailremote-updater-contract-")
        cls.base = Path(cls.scratch.name)
        cls.binary = cls.base / "policy"
        subprocess.run([os.environ.get("CC", "cc"), "-std=c11", "-D_GNU_SOURCE",
                        "-Wall", "-Wextra", "-Werror", "-I" + str(ROOT / "linux/include"),
                        "-I" + str(ROOT / "linux/src"), str(ROOT / "tests/linux/updater_channel_contract.c"),
                        str(ROOT / "linux/src/host/tr_update.c"), str(ROOT / "linux/src/tr_json.c"),
                        "-o", str(cls.binary)], check=True, cwd=ROOT)

    @classmethod
    def tearDownClass(cls):
        cls.scratch.cleanup()

    def test_production_parser_and_policy(self):
        subprocess.run([str(self.binary)], check=True)

    def run_command(self, *, wrong_hash=False, redirect=None, payload=b"fixture package, not an installable binary\n"):
        with tempfile.TemporaryDirectory(dir=self.base) as directory:
            root = Path(directory)
            bindir = root / "bin"
            bindir.mkdir()
            fixture = root / "fixture"
            fixture.write_bytes(payload)
            marker, requests = root / "install-called", root / "requests.jsonl"
            tools = {
                "curl": """#!/usr/bin/env python3
import json,os,pathlib,sys
args=sys.argv[1:]; url=args[-1]
with open(os.environ['REQUESTS'],'a') as f: f.write(json.dumps(url)+'\\n')
assert args[0]=='-q' and args[args.index('--proto')+1]=='=https'
assert args[args.index('--max-redirs')+1]=='0'
out=pathlib.Path(args[args.index('-o')+1])
redirect=os.environ.get('REDIRECT')
if redirect and url==os.environ['OWN']:
    out.write_bytes(b'')
    print('302|'+redirect,end='')
else:
    out.write_bytes(pathlib.Path(os.environ['FIXTURE']).read_bytes())
    print('200|',end='')
""",
                "sudo": "#!/bin/sh\n: > \"$INSTALL_MARKER\"\nexit 0\n",
                "systemctl": "#!/bin/sh\nexit 0\n",
            }
            # macOS has shasum; Linux normally has sha256sum. Both are real system hash tools.
            if not shutil.which("sha256sum"):
                shasum = shutil.which("shasum")
                self.assertIsNotNone(shasum)
                tools["sha256sum"] = "#!/bin/sh\nexec '" + shasum + "' -a 256 \"$@\"\n"
            for name, body in tools.items():
                target = bindir / name
                target.write_text(body)
                target.chmod(0o755)
            digest = "0" * 64 if wrong_hash else hashlib.sha256(payload).hexdigest()
            command = subprocess.check_output([str(self.binary), "--command", digest], text=True).strip()
            env = {**os.environ, "PATH": str(bindir) + os.pathsep + os.environ.get("PATH", ""),
                   "FIXTURE": str(fixture), "REQUESTS": str(requests), "INSTALL_MARKER": str(marker), "OWN": OWN}
            if redirect:
                env["REDIRECT"] = redirect
            else:
                env.pop("REDIRECT", None)
            result = subprocess.run(["/bin/sh", "-c", command], env=env, text=True,
                                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15)
            seen = [json.loads(line) for line in requests.read_text().splitlines()]
            return result, marker.exists(), seen

    def test_valid_hash_reaches_only_mock_installer(self):
        result, installed, seen = self.run_command()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertTrue(installed)
        self.assertEqual(seen, [OWN])

    def test_wrong_hash_stops_before_installer(self):
        result, installed, seen = self.run_command(wrong_hash=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(installed)
        self.assertEqual(seen, [OWN])

    def test_github_release_cdn_redirect_is_supported(self):
        result, installed, seen = self.run_command(redirect=CDN)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertTrue(installed)
        self.assertEqual(seen, [OWN, CDN])

    def test_upstream_redirect_is_rejected_before_contact(self):
        result, installed, seen = self.run_command(redirect=FOREIGN)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(installed)
        self.assertEqual(seen, [OWN])

    def test_http_and_lookalike_redirects_are_rejected(self):
        for url in ["http://release-assets.githubusercontent.com/github-production-release-asset/1/item",
                    "https://release-assets.githubusercontent.com.evil.test/github-production-release-asset/1/item"]:
            with self.subTest(url=url):
                result, installed, seen = self.run_command(redirect=url)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(installed)
                self.assertEqual(seen, [OWN])


if __name__ == "__main__":
    unittest.main(verbosity=2)
