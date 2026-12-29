"""Offline contracts for CI routing, runner retries and compiler cache identity."""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from tests.macos.test_release_contract import _extract_step_block, _extract_step_run, _write_exe

ROOT = Path(__file__).resolve().parents[2]
CI = ROOT / ".github/workflows/ci-checks.yml"
BOOTSTRAP = ROOT / "tailrtc/scripts/build_mbedtls_min.ps1"


class CIDeliveryContractTest(unittest.TestCase):
    def test_retirement_and_direct_log_regressions_run_in_default_jobs_and_route_changes(self):
        yml = CI.read_text()
        web = yml[yml.index("  web-checks:"):yml.index("  worker-checks:")]
        linux = yml[yml.index("  build-linux:"):yml.index("  build-linux-deb:")]
        for job, name, command in (
            (web, "Run browser session retirement regression", "python3 tests/session-cleanup-browser.py"),
            (linux, "Run Direct startup credential log regression", "python3 tests/linux/test_direct_startup_log.py"),
        ):
            with self.subTest(step=name):
                self.assertIn(f"      - name: {name}\n", job)
                block = _extract_step_block(job, name)
                self.assertNotIn("if:", block)
                self.assertNotIn("continue-on-error", block)
                self.assertEqual(_extract_step_run(job, name).strip(), command)
        push_paths = yml[yml.index("  push:"):yml.index("  workflow_dispatch:")]
        self.assertIn("      - 'tests/session-cleanup-browser.py'", push_paths)
        self.assertIn("      - 'tests/linux/**'", push_paths)
        run = _extract_step_run(yml, "Compute changed components")
        for changed, component in (
            ("tests/session-cleanup-browser.py", "web"),
            ("web/session.js", "web"),
            ("web/api.js", "web"),
            ("tests/e2e/smoke/web_harness.py", "web"),
            ("tests/linux/test_direct_startup_log.py", "linux"),
            ("linux/src/main.c", "linux"),
            ("linux/src/util/tr_startup_log.h", "linux"),
        ):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                _write_exe(root / "git", """
                    #!/bin/bash
                    if [[ "$1" == "cat-file" ]]; then exit 0; fi
                    if [[ "$1" == "-c" && "$3" == "diff" ]]; then
                      printf '%s\\n' "$CHANGED_PATH"
                      exit 0
                    fi
                    exit 1
                    """)
                output = root / "output"
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run],
                                      env={"PATH": f"{root}:/usr/bin:/bin", "EVENT_NAME": "push",
                                           "EVENT_BEFORE": "a" * 40, "EVENT_FORCED": "false",
                                           "CHANGED_PATH": changed, "GITHUB_OUTPUT": str(output)},
                                      text=True, capture_output=True, check=False)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn(component + "=true", output.read_text().splitlines())

    def test_retries_cannot_enter_the_latest_first_attempt_concurrency_group(self):
        yml = CI.read_text()
        concurrency = yml[yml.index("concurrency:"):yml.index("jobs:")]
        self.assertIn("github.run_attempt == 1 && 'latest' || format('retry-{0}', github.run_id)", concurrency)
        self.assertIn("ci-checks-${{ github.ref }}", concurrency)
        self.assertIn("cancel-in-progress: true", concurrency)

    def test_single_macos_job_runs_only_the_small_darwin_c_target_and_keeps_swift(self):
        yml = CI.read_text()
        job = yml[yml.index("  macos-tests:"):]
        self.assertNotIn("matrix:", job)
        self.assertEqual(yml.count("- name: Run Darwin IPv6 address flag regression"), 1)
        run = _extract_step_run(job, "Run Darwin IPv6 address flag regression")
        self.assertIn('BUILD_DIR="${RUNNER_TEMP}/tailremote-ipv6-flags"', run)
        self.assertIn('cmake -S tailrtc -B "$BUILD_DIR" -DTAILRTC_BUILD_TESTS=ON', run)
        self.assertIn('cmake --build "$BUILD_DIR" --target test_ipv6_address_flags --parallel', run)
        self.assertIn("--no-tests=error -R '^test_ipv6_address_flags$'", run)
        self.assertIn("swift test --package-path macos --filter HostHTTPServerTests", job)
        self.assertNotIn("TAILREMOTE_IPV4_MEDIA_INTEGRATION", yml)
        self.assertNotIn("python3 tests/native-ipv4-media.py", yml)
        self.assertIn("tests/macos/test_ci_delivery_contract.py", job)

    def test_native_helper_and_darwin_test_changes_reach_the_macos_job(self):
        yml = CI.read_text()
        self.assertIn("      - 'tests/native-ipv4-media.py'", yml)
        self.assertIn("      - 'tests/macos/**'", yml)
        run = _extract_step_run(yml, "Compute changed components")
        for changed in ("tests/native-ipv4-media.py", "tests/macos/ipv6_address_flags_test.c",
                        "macos/Sources/CTailRTC/rtc_ipv6_flags.c", ".github/workflows/build-windows.yml"):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                _write_exe(root / "git", """
                    #!/bin/bash
                    if [[ "$1" == "cat-file" ]]; then exit 0; fi
                    if [[ "$1" == "-c" && "$3" == "diff" ]]; then
                      printf '%s\\n' "$CHANGED_PATH"
                      exit 0
                    fi
                    exit 1
                    """)
                output = root / "output"
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run],
                                      env={"PATH": f"{root}:/usr/bin:/bin", "EVENT_NAME": "push",
                                           "EVENT_BEFORE": "a" * 40, "EVENT_FORCED": "false",
                                           "CHANGED_PATH": changed, "GITHUB_OUTPUT": str(output)},
                                      text=True, capture_output=True, check=False)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn("macos=true", output.read_text().splitlines())

    def test_both_windows_caches_require_the_bootstraps_real_toolchain_identity(self):
        for filename in ("build-windows.yml", "release.yml"):
            with self.subTest(workflow=filename):
                yml = (ROOT / ".github/workflows" / filename).read_text()
                identity = _extract_step_block(yml, "Resolve Mbed TLS MSVC cache identity")
                cache = _extract_step_block(yml, "Cache Mbed TLS (Windows x64)")
                self.assertLess(yml.index(identity), yml.index(cache))
                self.assertIn("id: msvc", identity)
                self.assertIn("-Architecture x64 -ToolchainCacheKeyOnly", identity)
                self.assertIn("throw 'Missing actual MSVC identity", identity)
                self.assertIn("steps.msvc.outputs.cache_key", cache)
                self.assertNotIn("restore-keys:", cache)

    def test_bootstrap_identity_precedes_skip_and_pins_both_ltcg_configurations(self):
        ps = BOOTSTRAP.read_text()
        self.assertLess(ps.index("$toolchain = Resolve-MsvcToolchain"), ps.index("$expectedStamp ="))
        stamp = next(line for line in ps.splitlines() if line.startswith("$expectedStamp ="))
        self.assertIn("$($toolchain.CacheKey)", stamp)
        self.assertIn(".Trim() -eq $expectedStamp", ps)
        for dimension in ("CMAKE_C_COMPILER_VERSION", "CMAKE_VS_PLATFORM_TOOLSET",
                          "CMAKE_GENERATOR_INSTANCE", ".VersionInfo.FileVersion",
                          "$metadata.compiler", "$toolsVersion", "$hostArchitecture", "$compilerHash"):
            self.assertIn(dimension, ps)
        self.assertIn("Get-FileHash -Algorithm SHA256 -LiteralPath $metadata.compiler", ps)
        self.assertIn("throw 'Missing full cl.exe file version", ps)
        self.assertIn("throw 'Cannot determine the selected MSVC tools version", ps)
        self.assertIn("throw 'Cannot resolve the actual MSVC toolchain'", ps)
        self.assertNotIn("'unknown'", ps.lower())
        self.assertEqual(ps.count('-G $toolchain.Generator -A $Architecture -T $toolchain.Toolset'), 2)
        self.assertEqual(ps.count('"-DCMAKE_GENERATOR_INSTANCE=$($toolchain.Instance)"'), 2)
        self.assertIn("$cFlags = '/O1 /Ob0 /Gy /Gw /GL /DNDEBUG'", ps)

    @unittest.skipIf(os.name == "nt", "This negative probe requires a non-MSVC host")
    def test_real_cmake_identity_probe_rejects_a_non_msvc_compiler(self):
        # Execute the CMake probe embedded in the PS script. This verifies its
        # refusal on this Mac; it is not a PowerShell or Windows build test.
        ps = BOOTSTRAP.read_text()
        match = re.search(r"-Value @'\n(.*?)\n'@", ps, re.DOTALL)
        self.assertIsNotNone(match, "Bootstrap must probe the actual compiler before cache reuse")
        probe = match.group(1)
        with tempfile.TemporaryDirectory(prefix="tailremote-msvc-negative-") as tmp:
            root = Path(tmp)
            (root / "CMakeLists.txt").write_text(probe)
            proc = subprocess.run([shutil.which("cmake"), "-S", tmp, "-B", str(root / "build")],
                                  capture_output=True, text=True, check=False)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("requires the actual MSVC compiler", proc.stdout + proc.stderr)
            self.assertFalse((root / "build/toolchain.txt").exists())

    def test_macos_ci_cache_includes_selected_xcode_like_release(self):
        yml = CI.read_text()
        self.assertIn("xcodebuild -version", _extract_step_run(yml, "Identify macOS Xcode for the thin-LTO cache"))
        self.assertIn("steps.xcode.outputs.version", _extract_step_block(yml, "Cache Mbed TLS (macOS)"))


if __name__ == "__main__":
    unittest.main()
