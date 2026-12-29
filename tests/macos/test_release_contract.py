import shutil
import json
import os
import stat
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
RELEASE_SH = REPO_ROOT / "macos" / "release.sh"
RELEASE_YML = REPO_ROOT / ".github" / "workflows" / "release.yml"
TEAM_ID = "ABCDE12345"
DEV_ID = f"Developer ID Application: TailRemote Test ({TEAM_ID})"


def _write_exe(path: Path, content: str) -> None:
    path.write_text(textwrap.dedent(content).lstrip("\n"), encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def _extract_step_block(yml: str, step_name: str) -> str:
    marker = f"      - name: {step_name}\n"
    start = yml.index(marker)
    rest = yml[start + len(marker) :]
    end = len(rest)
    for idx, line in enumerate(rest.splitlines(keepends=True)):
        if line.startswith("      - ") or (line.startswith("  ") and not line.startswith("    ")):
            end = sum(len(l) for l in rest.splitlines(keepends=True)[:idx])
            break
    return rest[:end]


def _extract_step_run(yml: str, step_name: str) -> str:
    block = _extract_step_block(yml, step_name)
    lines = block.splitlines()
    for i, line in enumerate(lines):
        if line.strip() == "run: |":
            body = []
            for sub in lines[i + 1 :]:
                if sub and not sub.startswith("          "):
                    break
                body.append(sub[10:] if sub.startswith("          ") else "")
            return "\n".join(body)
    raise AssertionError(f"Could not find 'run: |' in step {step_name!r}")


class MacOSReleaseContractTest(unittest.TestCase):
    def _run_release(self, env_overrides: dict[str, str | None], stub_env: dict[str, str] | None = None):
        with tempfile.TemporaryDirectory(prefix="tailremote-release-test-") as tmp:
            root = Path(tmp)
            macos_dir = root / "macos"
            pkg_dir = macos_dir / "Packaging"
            scripts_dir = root / "tailrtc" / "scripts"
            stub_bin = root / "stub-bin"
            for d in (pkg_dir, scripts_dir, stub_bin):
                d.mkdir(parents=True, exist_ok=True)

            shutil.copy2(RELEASE_SH, macos_dir / "release.sh")
            (macos_dir / "release.sh").chmod(0o755)
            shutil.copy2(REPO_ROOT / "macos" / "Packaging" / "Info.plist", pkg_dir / "Info.plist")

            log_file = root / "calls.log"
            for helper in ("repack-dmg.py", "repack-zip.py"):
                (macos_dir / helper).write_text("pass\n", encoding="utf-8")
            _write_exe(stub_bin / "unzip", "#!/bin/bash\nexit 0\n")
            _write_exe(
                scripts_dir / "build_mbedtls_min.sh",
                f"""
                #!/bin/bash
                echo "build_mbedtls_min" >> "{log_file}"
                """,
            )
            _write_exe(
                macos_dir / "build.sh",
                f"""
                #!/bin/bash
                set -euo pipefail
                echo "build.sh SIGN_IDENTITY=${{SIGN_IDENTITY:-}} HARDENED_RUNTIME=${{HARDENED_RUNTIME:-}}" >> "{log_file}"
                app="$PWD/.build/TailRemote.app"
                mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Web"
                printf 'binary' > "$app/Contents/MacOS/TailRemote"
                printf '<html></html>' > "$app/Contents/Resources/Web/index.html"
                """,
            )
            _write_exe(
                stub_bin / "security",
                """
                #!/bin/bash
                [[ "${STUB_SECURITY_FAIL:-0}" == "1" ]] && exit 1
                printf '%s\n' "${STUB_IDENTITIES:-}"
                """,
            )
            _write_exe(
                stub_bin / "hdiutil",
                """
                #!/bin/bash
                printf 'dmg' > "${@: -1}"
                """,
            )
            _write_exe(
                stub_bin / "ditto",
                """
                #!/bin/bash
                printf 'zip' > "${@: -1}"
                """,
            )
            _write_exe(
                stub_bin / "xz",
                """
                #!/bin/bash
                cat >/dev/null
                printf 'xz'
                """,
            )
            _write_exe(
                stub_bin / "codesign",
                f"""
                #!/bin/bash
                echo "codesign $*" >> "{log_file}"
                target="${{@: -1}}"
                is_dmg=0
                [[ "$target" == *.dmg ]] && is_dmg=1
                if [[ "$1" == "--verify" ]]; then
                    [[ "$is_dmg" == "0" && "${{STUB_CODESIGN_VERIFY_APP_FAIL:-0}}" == "1" ]] && exit 1
                    [[ "$is_dmg" == "1" && "${{STUB_CODESIGN_VERIFY_DMG_FAIL:-0}}" == "1" ]] && exit 1
                    exit 0
                fi
                if [[ "$1" == "-dv" ]]; then
                    if [[ "$is_dmg" == "1" && -n "${{STUB_CODESIGN_DMG_META:-}}" ]]; then
                        printf '%s\n' "${{STUB_CODESIGN_DMG_META}}" >&2
                    else
                        printf '%s\n' "${{STUB_CODESIGN_META:-}}" >&2
                    fi
                    exit 0
                fi
                exit 0
                """,
            )
            _write_exe(
                stub_bin / "xcrun",
                f"""
                #!/bin/bash
                echo "xcrun $*" >> "{log_file}"
                target="${{@: -1}}"
                is_dmg=0
                [[ "$target" == *.dmg ]] && is_dmg=1
                if [[ "$1" == "notarytool" && "${{STUB_NOTARY_FAIL:-0}}" == "1" ]]; then
                    exit 1
                fi
                if [[ "$1" == "stapler" && "$2" == "staple" ]]; then
                    [[ "$is_dmg" == "0" && "${{STUB_STAPLE_APP_FAIL:-0}}" == "1" ]] && exit 1
                    [[ "$is_dmg" == "1" && "${{STUB_STAPLE_DMG_FAIL:-0}}" == "1" ]] && exit 1
                fi
                if [[ "$1" == "stapler" && "$2" == "validate" ]]; then
                    [[ "$is_dmg" == "0" && "${{STUB_VALIDATE_APP_FAIL:-0}}" == "1" ]] && exit 1
                    [[ "$is_dmg" == "1" && "${{STUB_VALIDATE_DMG_FAIL:-0}}" == "1" ]] && exit 1
                fi
                exit 0
                """,
            )
            _write_exe(
                stub_bin / "spctl",
                f"""
                #!/bin/bash
                echo "spctl $*" >> "{log_file}"
                if [[ "${{@: -1}}" == *.dmg ]]; then
                    [[ "${{STUB_SPCTL_DMG_FAIL:-0}}" == "1" ]] && exit 1
                else
                    [[ "${{STUB_SPCTL_APP_FAIL:-0}}" == "1" ]] && exit 1
                fi
                exit 0
                """,
            )

            default_meta = "\n".join(
                [
                    "CodeDirectory v=20500 size=100 flags=0x10000(runtime) hashes=1+2",
                    f"Authority={DEV_ID}",
                    "Timestamp=Dec 15, 2026 at 00:00:00",
                    f"TeamIdentifier={TEAM_ID}",
                ]
            )
            env = {
                "PATH": f"{stub_bin}:/usr/bin:/bin:/usr/sbin:/sbin",
                "ARCH": "arm64",
                "NOTARY_PROFILE": "tailremote-ci",
                "APPLE_TEAM_ID": TEAM_ID,
                "STUB_IDENTITIES": f'  1) 0123456789ABCDEF "{DEV_ID}"\n     1 valid identities found',
                "STUB_CODESIGN_META": default_meta,
            }
            if stub_env:
                env.update(stub_env)
            for k, v in env_overrides.items():
                if v is None:
                    env.pop(k, None)
                else:
                    env[k] = v

            proc = subprocess.run(
                ["bash", str(macos_dir / "release.sh")],
                cwd=macos_dir,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            calls = log_file.read_text(encoding="utf-8") if log_file.exists() else ""
            dist_files = sorted(p.name for p in (macos_dir / "dist").glob("*")) if (macos_dir / "dist").exists() else []
            return proc, calls, dist_files

    def test_succeeds_when_signed_notarized_and_verified(self):
        proc, calls, dist_files = self._run_release({})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn(f"SIGN_IDENTITY={DEV_ID} HARDENED_RUNTIME=1", calls)
        self.assertIn("xcrun notarytool submit", calls)
        self.assertIn("xcrun stapler validate", calls)
        self.assertIn("spctl -a -t exec -vvv", calls)
        self.assertIn("spctl -a -t open --context context:primary-signature -vvv", calls)
        self.assertTrue(any(f.endswith(".dmg") for f in dist_files))
        self.assertTrue(any(f.endswith(".zip") for f in dist_files))
        self.assertTrue(any(f.endswith(".tar.xz") for f in dist_files))

    def test_fails_before_build_on_missing_or_invalid_credentials(self):
        cases = [
            ({"NOTARY_PROFILE": None}, {}),
            ({}, {"STUB_IDENTITIES": "     0 valid identities found"}),
            ({"SIGN_IDENTITY": "-"}, {}),
            ({"APPLE_TEAM_ID": "WRONG99999"}, {}),
        ]
        for env_overrides, stub_env in cases:
            with self.subTest(env_overrides=env_overrides, stub_env=stub_env):
                proc, calls, _ = self._run_release(env_overrides, stub_env)
                self.assertNotEqual(proc.returncode, 0)
                self.assertEqual(calls, "")

    def test_fails_on_every_artifact_trust_gate(self):
        gate_flags = [
            "STUB_NOTARY_FAIL",
            "STUB_STAPLE_APP_FAIL",
            "STUB_STAPLE_DMG_FAIL",
            "STUB_CODESIGN_VERIFY_APP_FAIL",
            "STUB_CODESIGN_VERIFY_DMG_FAIL",
            "STUB_VALIDATE_APP_FAIL",
            "STUB_VALIDATE_DMG_FAIL",
            "STUB_SPCTL_APP_FAIL",
            "STUB_SPCTL_DMG_FAIL",
        ]
        for flag in gate_flags:
            with self.subTest(flag=flag):
                proc, _, _ = self._run_release({}, {flag: "1"})
                self.assertNotEqual(proc.returncode, 0)

    def test_fails_when_app_or_dmg_codesign_metadata_invalid(self):
        no_runtime = "\n".join(
            [
                "CodeDirectory v=20500 size=100 flags=0x0(none) hashes=1+2",
                f"Authority={DEV_ID}",
                "Timestamp=Dec 15, 2026 at 00:00:00",
                f"TeamIdentifier={TEAM_ID}",
            ]
        )
        proc_rt, _, _ = self._run_release({}, {"STUB_CODESIGN_META": no_runtime})
        self.assertNotEqual(proc_rt.returncode, 0)

        wrong_team = no_runtime.replace("flags=0x0(none)", "flags=0x10000(runtime)").replace(TEAM_ID, "OTHER99999")
        proc_team, _, _ = self._run_release({}, {"STUB_CODESIGN_META": wrong_team})
        self.assertNotEqual(proc_team.returncode, 0)

        dmg_no_ts = "\n".join(
            [
                "CodeDirectory v=20500 size=100 flags=0x0(none) hashes=1+2",
                f"Authority={DEV_ID}",
                f"TeamIdentifier={TEAM_ID}",
            ]
        )
        proc_dmg_ts, _, _ = self._run_release({}, {"STUB_CODESIGN_DMG_META": dmg_no_ts})
        self.assertNotEqual(proc_dmg_ts.returncode, 0)

        dmg_wrong_team = f"{dmg_no_ts}\nTimestamp=Dec 15, 2026 at 00:00:00".replace(TEAM_ID, "OTHER99999")
        proc_dmg_team, _, _ = self._run_release({}, {"STUB_CODESIGN_DMG_META": dmg_wrong_team})
        self.assertNotEqual(proc_dmg_team.returncode, 0)

    def test_explicit_unsigned_build_uses_adhoc_and_still_verifies_packages(self):
        proc, calls, dist_files = self._run_release({"MACOS_UNSIGNED_BUILD": "1", "NOTARY_PROFILE": None,
                                                   "SIGN_IDENTITY": DEV_ID})
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("build.sh SIGN_IDENTITY=- HARDENED_RUNTIME=0", calls)
        self.assertNotIn("notarytool submit", calls)
        self.assertNotIn("stapler", calls)
        self.assertIn("codesign --verify --deep --strict", calls)
        self.assertIn("codesign --verify --strict", calls)
        self.assertTrue(any(f.endswith(".dmg") for f in dist_files))
        for flag in ("STUB_CODESIGN_VERIFY_APP_FAIL", "STUB_CODESIGN_VERIFY_DMG_FAIL"):
            with self.subTest(flag=flag):
                proc, _, _ = self._run_release({"MACOS_UNSIGNED_BUILD": "1"}, {flag: "1"})
                self.assertNotEqual(proc.returncode, 0)

    def test_release_workflow_selects_unsigned_path_when_credentials_are_absent(self):
        yml = RELEASE_YML.read_text(encoding="utf-8")
        cases = [
            ("Import Apple Developer ID certificate", {"MACOS_CERT_P12": "", "MACOS_CERT_PASSWORD": ""}),
            ("Store Apple notarization credentials", {"APPLE_ID": "", "APPLE_TEAM_ID": "", "APPLE_APP_PASSWORD": ""}),
        ]
        for step_name, secrets in cases:
            with self.subTest(step=step_name), tempfile.TemporaryDirectory() as tmp:
                env_file = Path(tmp) / "github-env"
                proc = subprocess.run(
                    ["bash", "-euo", "pipefail", "-c", _extract_step_run(yml, step_name)],
                    env={"PATH": "/usr/bin:/bin", "GITHUB_ENV": str(env_file), **secrets},
                    capture_output=True, text=True, check=False,
                )
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn("MACOS_UNSIGNED_BUILD=1", env_file.read_text())

        build_step = _extract_step_block(yml, "Build and package macOS app")
        self.assertIn("APPLE_TEAM_ID: ${{ secrets.APPLE_TEAM_ID }}", build_step)
        self.assertIn("run: ./macos/release.sh", build_step)
        self.assertIn("name: macos-arm64\n          if-no-files-found: error", yml)

    def test_workflow_swift_version_gate_matches_package_tools_version(self):
        yml = RELEASE_YML.read_text(encoding="utf-8")
        run = _extract_step_run(yml, "Select newest stable Xcode")
        gate = run[run.index('python3 - "$SWIFT_INFO"'):]
        for version, accepted in [("5.9.2", False), ("5.10", True), ("6.3.3", True), ("10.0", True)]:
            with self.subTest(version=version):
                proc = subprocess.run(
                    ["bash", "-euo", "pipefail", "-c", gate],
                    env={"PATH": "/usr/bin:/bin", "SWIFT_INFO": f"Apple Swift version {version} (swiftlang-test)"},
                    capture_output=True, text=True, check=False,
                )
                self.assertEqual(proc.returncode == 0, accepted, proc.stderr)


class ReleaseTagContractTest(unittest.TestCase):
    """Execute the real publish step against local Git and a structured gh fixture."""

    def _publish(self, tag_commit=None, release=None, *, annotated=False,
                 broken_remote=False, api_failure=False, malformed=False):
        with tempfile.TemporaryDirectory(prefix="tailremote-publish-contract-") as tmp:
            root = Path(tmp)
            env = {"PATH": f"{root / 'bin'}:{os.environ['PATH']}",
                   "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
                   "GIT_TERMINAL_PROMPT": "0", "RELEASE_NOTES": "fixture",
                   "GITHUB_REPOSITORY": "example/tailremote", "TMPDIR": tmp}

            def git(*args, cwd=root):
                result = subprocess.run(["git", *args], cwd=cwd, env=env,
                                        capture_output=True, text=True, check=True)
                return result.stdout.strip()

            source = root / "source"
            git("init", "-q", str(source))
            commits = []
            for marker in ("A", "B"):
                (source / "fixture").write_text(marker)
                git("add", "fixture", cwd=source)
                git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                    "-c", "commit.gpgSign=false", "commit", "-qm", marker, cwd=source)
                commits.append(git("rev-parse", "HEAD", cwd=source))
            remote = root / "remote.git"
            checkout = root / "checkout"
            git("clone", "-q", "--bare", str(source), str(remote))
            git("clone", "-q", str(remote), str(checkout))
            tag = "v1.2.3"
            if tag_commit is not None:
                tag_args = ["tag", tag, commits[tag_commit]]
                if annotated:
                    tag_args = ["-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
                                "-c", "tag.gpgSign=false", "tag", "-a", tag, "-m", "fixture", commits[tag_commit]]
                git("--git-dir", str(remote), *tag_args)
            before = git("--git-dir", str(remote), "show-ref", "--tags") if tag_commit is not None else ""
            if broken_remote:
                git("remote", "set-url", "origin", str(root / "missing.git"), cwd=checkout)
            (root / "bin").mkdir()
            calls = root / "gh-calls.jsonl"
            fixture = root / "gh-fixture.json"
            fixture.write_text(json.dumps({"release": release, "api_failure": api_failure,
                                           "malformed": malformed, "tag": tag}))
            env.update({"GH_FIXTURE": str(fixture), "GH_CALLS": str(calls), "GITHUB_SHA": commits[1]})
            _write_exe(root / "bin" / "gh", """
                #!/usr/bin/env python3
                import json, os, sys
                from pathlib import Path
                args = sys.argv[1:]
                with open(os.environ['GH_CALLS'], 'a') as log:
                    log.write(json.dumps(args) + '\\n')
                fixture = json.loads(Path(os.environ['GH_FIXTURE']).read_text())
                release = fixture['release']
                if args[:2] == ['release', 'view']:
                    if fixture['api_failure'] or release is None: sys.exit(1)
                    print(json.dumps(release['draft']) if '--json' in args else 'fixture release')
                elif args == ['api', '--paginate', '--slurp', 'repos/example/tailremote/releases']:
                    if fixture['api_failure']: sys.exit(1)
                    print(json.dumps({'unexpected': True} if fixture['malformed'] else
                                     [[release] if release is not None else []]))
                elif args[:2] not in (['release', 'create'], ['release', 'upload']):
                    sys.exit('Unexpected gh fixture call: ' + repr(args))
                """)
            for dirname in ("release-artifacts", "latest-aliases"):
                (checkout / dirname).mkdir()
                (checkout / dirname / "fixture.zip").write_text("fixture")
            script = _extract_step_run(RELEASE_YML.read_text(), "Create GitHub Release")
            for key, value in {"version": "1.2.3", "tag": tag,
                               "windows_signing": "external", "draft": "false"}.items():
                script = script.replace("${{ needs.meta.outputs." + key + " }}", value)
            result = subprocess.run(["bash", "-euo", "pipefail", "-c", script],
                                    cwd=checkout, env=env, text=True, capture_output=True, check=False)
            gh_calls = [json.loads(line) for line in calls.read_text().splitlines()] if calls.exists() else []
            after = git("--git-dir", str(remote), "show-ref", "--tags") if tag_commit is not None else ""
            self.assertEqual(before, after, "Publishing must never move or delete tags")
            return result, [args for args in gh_calls if args[:2] in
                            (["release", "create"], ["release", "upload"])]

    def test_existing_tag_for_other_commit_is_rejected_even_without_release(self):
        for annotated in (False, True):
            for release in (None, {"tag_name": "v1.2.3", "draft": True}):
                with self.subTest(annotated=annotated, release=release):
                    proc, mutations = self._publish(0, release, annotated=annotated)
                    self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                    self.assertEqual(mutations, [])

    def test_absent_tag_and_matching_lightweight_or_peeled_tag_can_create_draft(self):
        for tag_commit, annotated in ((None, False), (1, False), (1, True)):
            with self.subTest(tag_commit=tag_commit, annotated=annotated):
                proc, mutations = self._publish(tag_commit, annotated=annotated)
                self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                self.assertEqual(len(mutations), 1)
                self.assertEqual(mutations[0][:2], ["release", "create"])
                self.assertIn("--draft", mutations[0], "Unsigned external mode must remain a draft")

    def test_matching_existing_draft_can_upload_but_published_release_is_immutable(self):
        proc, mutations = self._publish(1, {"tag_name": "v1.2.3", "draft": True}, annotated=True)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual(mutations[0][:2], ["release", "upload"])
        proc, mutations = self._publish(1, {"tag_name": "v1.2.3", "draft": False})
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(mutations, [])

    def test_remote_and_release_read_errors_or_unknown_data_fail_closed(self):
        for options in ({"broken_remote": True}, {"api_failure": True}, {"malformed": True},
                        {"release": {"tag_name": "v1.2.3", "draft": "unknown"}}):
            with self.subTest(options=options):
                proc, mutations = self._publish(**options)
                self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
                self.assertEqual(mutations, [])

    def test_existing_draft_without_a_verifiable_tag_cannot_replace_assets(self):
        proc, mutations = self._publish(release={"tag_name": "v1.2.3", "draft": True})
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(mutations, [])


if __name__ == "__main__":
    unittest.main()
