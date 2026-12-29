"""Offline contracts for CI routing, runner retries and compiler cache identity."""

import os
import hashlib
import json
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
    def test_windows_apply_preflight_runs_by_default_and_routes_test_and_production_changes(self):
        yml = CI.read_text()
        web = yml[yml.index("  web-checks:"):yml.index("  worker-checks:")]
        name = "Run portable Windows updater apply preflight"
        self.assertIn("      - name: " + name, web)
        block = _extract_step_block(web, name)
        self.assertNotIn("if:", block)
        self.assertNotIn("continue-on-error", block)
        self.assertEqual(_extract_step_run(web, name).strip(),
                         "python3 tests/windows/test_updater_apply_freshness.py")
        paths = yml[yml.index("  push:"):yml.index("  workflow_dispatch:")]
        self.assertIn("      - 'tests/windows/test_updater_apply_freshness.py'", paths)
        self.assertIn("      - 'windows/host/updater/**'", paths)
        run = _extract_step_run(yml, "Compute changed components")
        for changed in ("tests/windows/test_updater_apply_freshness.py", "windows/host/updater/UpdaterApply.cpp",
                        "windows/host/updater/Updater.cpp", "windows/host/updater/Updater.h",
                        "windows/host/updater/UpdateChannel.h"):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                _write_exe(root / "git", """
                    #!/bin/bash
                    if [[ "$1" == "cat-file" ]]; then exit 0; fi
                    if [[ "$1" == "-c" && "$3" == "diff" ]]; then printf '%s\\n' "$CHANGED_PATH"; exit 0; fi
                    exit 1
                    """)
                output = root / "output"
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run],
                                      env={"PATH": f"{root}:/usr/bin:/bin", "EVENT_NAME": "push", "EVENT_BEFORE": "a" * 40,
                                           "EVENT_FORCED": "false", "CHANGED_PATH": changed, "GITHUB_OUTPUT": str(output)},
                                      text=True, capture_output=True)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn("web=true", output.read_text().splitlines())

    def test_updater_contracts_are_default_ci_and_sources_trigger_their_jobs(self):
        yml = CI.read_text()
        web = yml[yml.index("  web-checks:"):yml.index("  worker-checks:")]
        linux = yml[yml.index("  build-linux:"):yml.index("  build-linux-deb:")]
        self.assertIn("node --test tests/*.test.mjs", web)
        self.assertTrue((ROOT / "tests/generate-latest-json.test.mjs").is_file())
        self.assertEqual(_extract_step_run(linux, "Run fork updater parser and shell contracts").strip(),
                         "python3 tests/linux/test_updater_channel.py")
        self.assertEqual(_extract_step_run(linux, "Run fork updater CLI component contracts").strip(),
                         "python3 tests/linux/test_updater_cli.py")
        cli_step = _extract_step_block(linux, "Run fork updater CLI component contracts")
        self.assertNotIn("if:", cli_step)
        self.assertNotIn("continue-on-error", cli_step)
        self.assertIn("      - 'scripts/generate-latest-json.mjs'", yml[:yml.index("jobs:")])
        windows = (ROOT / ".github/workflows/build-windows.yml").read_text()
        self.assertEqual(windows.count("      - 'tests/windows/**'"), 2)  # push + PR
        self.assertEqual(windows.count("      - 'windows/**'"), 2)
        self.assertIn("-UnitTests -HttpTests", windows)
        self.assertIn("ctest --test-dir", windows)
        cmake = (ROOT / "windows/CMakeLists.txt").read_text()
        self.assertIn("add_executable(test_updater_channel ../tests/windows/updater_channel_contract.cpp host/json/Json.cpp)", cmake)
        self.assertIn("target_compile_options(test_updater_channel PRIVATE /UNDEBUG)", cmake)
        self.assertIn("add_test(NAME test_updater_channel COMMAND test_updater_channel)", cmake)
        run = _extract_step_run(yml, "Compute changed components")
        for changed, component in (("scripts/generate-latest-json.mjs", "web"),
                                   ("tests/generate-latest-json.test.mjs", "web"),
                                   ("tests/linux/test_updater_channel.py", "linux"),
                                   ("tests/linux/test_updater_cli.py", "linux"),
                                   ("tests/linux/updater_channel_contract.c", "linux"),
                                   ("linux/src/host/tr_update.c", "linux")):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                _write_exe(root / "git", """
                    #!/bin/bash
                    if [[ "$1" == "cat-file" ]]; then exit 0; fi
                    if [[ "$1" == "-c" && "$3" == "diff" ]]; then printf '%s\\n' "$CHANGED_PATH"; exit 0; fi
                    exit 1
                    """)
                output = root / "output"
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run],
                                      env={"PATH": f"{root}:/usr/bin:/bin", "EVENT_NAME": "push", "EVENT_BEFORE": "a" * 40,
                                           "EVENT_FORCED": "false", "CHANGED_PATH": changed, "GITHUB_OUTPUT": str(output)},
                                      text=True, capture_output=True)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn(component + "=true", output.read_text().splitlines())

    def test_release_metadata_rejects_ineligible_channels_before_build_or_publish(self):
        yml = (ROOT / ".github/workflows/release.yml").read_text()
        run = _extract_step_run(yml, "Resolve fork release metadata").replace("${{ github.event_name }}", "workflow_dispatch")
        for version, repository, policy, ok in (
            ("v2.5.3", "later0day/tailremote", "release-signing", True),
            ("9.9.9", "later0day/tailremote", "release-signing", True),
            ("2.5.2", "later0day/tailremote", "release-signing", False),
            ("2.5.3-rc.1", "later0day/tailremote", "release-signing", False),
            ("2.05.3", "later0day/tailremote", "release-signing", False),
            ("2.5.3", "other/tailremote", "release-signing", False),
            ("2.0.0", "later0day/tailremote", "test-signing", True),
        ):
            with self.subTest(version=version, repository=repository, policy=policy), tempfile.TemporaryDirectory() as tmp:
                output = Path(tmp) / "output"
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run], env={**os.environ,
                    "INPUT_VERSION": version, "INPUT_SIGNING_POLICY": policy, "INPUT_WINDOWS_SIGNING": "external",
                    "INPUT_DRAFT": "true", "INPUT_PUBLISH_CLOUDFLARE": "false", "GITHUB_REPOSITORY": repository,
                    "GITHUB_OUTPUT": str(output)}, capture_output=True, text=True)
                self.assertEqual(proc.returncode == 0, ok, proc.stdout + proc.stderr)
                if ok:
                    self.assertIn("version=" + version.removeprefix("v"), output.read_text().splitlines())
                    self.assertIn("tag=v" + version.removeprefix("v"), output.read_text().splitlines())
                else:
                    self.assertFalse(output.exists(), "invalid metadata must fail before outputs authorize builds")
        self.assertIn("Set :CFBundleShortVersionString ${{ needs.meta.outputs.version }}", yml)
        self.assertIn("Set :CFBundleVersion ${{ needs.meta.outputs.version }}", yml)
        self.assertIn('-Version "${{ needs.meta.outputs.version }}"', yml)
        self.assertIn('-DTAILREMOTE_VERSION="${{ needs.meta.outputs.version }}"', yml)

    def test_actual_release_manifest_step_matches_fork_artifacts_in_both_signing_modes(self):
        yml = (ROOT / ".github/workflows/release.yml").read_text()
        self.assertNotIn("Generate updates.tailremote.com", yml)
        run = _extract_step_run(yml, "Generate fork latest.json manifest")
        run = run.replace("${{ needs.meta.outputs.version }}", "9.9.9").replace("${{ needs.meta.outputs.tag }}", "v9.9.9")
        self.assertNotIn("--r2-base", run)
        for mode, download in (("signpath", "Download final Windows artifacts"),
                               ("external", "Download unsigned Windows artifacts (external signing mode)")):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                self.assertIn("needs.meta.outputs.windows_signing == '" + mode + "'", _extract_step_block(yml, download))
                root = Path(tmp); artifacts = root / "release-artifacts"; artifacts.mkdir()
                scripts = root / "scripts"; scripts.mkdir()
                shutil.copy2(ROOT / "scripts/generate-latest-json.mjs", scripts)
                names = ["TailRemote-9.9.9-arm64.zip", "TailRemote-9.9.9-arm64.dmg", "TailRemote-9.9.9-arm64.tar.xz",
                         "TailRemote-9.9.9-windows-x64.zip", "TailRemote-9.9.9-windows-x64-setup.exe",
                         "tailremote-9.9.9-1-x86_64.pkg.tar.zst", "tailremote_9.9.9_amd64.deb", "tailremote_9.9.9_arm64.deb"]
                sums = {}
                for name in names:
                    data = (mode + " fixture, not a real signed binary: " + name).encode()
                    (artifacts / name).write_bytes(data); sums[name] = hashlib.sha256(data).hexdigest()
                (artifacts / "SHA256SUMS.txt").write_text("".join(h + "  " + n + "\n" for n, h in sums.items()))
                bindir = root / "bin"; bindir.mkdir(); marker = root / "uploaded"
                _write_exe(bindir / "gh", """
                    #!/bin/bash
                    set -euo pipefail
                    [[ "$*" == 'release upload v9.9.9 release-artifacts/latest.json --clobber' ]]
                    : > "$UPLOAD_MARKER"
                    """)
                env = {**os.environ, "PATH": str(bindir) + os.pathsep + os.environ.get("PATH", ""),
                       "GITHUB_REPOSITORY": "later0day/tailremote", "UPLOAD_MARKER": str(marker)}
                env.pop("GH_TOKEN", None); env.pop("GITHUB_TOKEN", None)
                proc = subprocess.run(["bash", "-euo", "pipefail", "-c", run], cwd=root, env=env, capture_output=True, text=True)
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                manifest = json.loads((artifacts / "latest.json").read_text())
                self.assertEqual((manifest["repository"], manifest["channel"], manifest["version"]),
                                 ("later0day/tailremote", "fork", "9.9.9"))
                for entry in manifest["platforms"].values():
                    self.assertEqual(len(entry["urls"]), 1)
                    self.assertTrue(entry["urls"][0].startswith("https://github.com/later0day/tailremote/releases/download/v9.9.9/"))
                    self.assertEqual(entry["sha256"], sums[entry["urls"][0].split("/")[-1]])
                self.assertTrue(marker.exists())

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
