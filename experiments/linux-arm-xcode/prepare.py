#!/usr/bin/env python3
"""Prepare only a disposable GitHub Linux ARM runner; never install on a Mac."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tarfile
import tempfile
import time
import urllib.request
import zipfile

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
EVIDENCE = REPO / ".experiment-evidence"
PINS = json.loads((HERE / "pins.json").read_text())


def sha256(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def command(*args, cwd=REPO):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def runner_guard():
    if (platform.system(), platform.machine()) != ("Linux", "aarch64"):
        raise RuntimeError("This preparation is restricted to Linux/aarch64, not a local Mac")
    if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        raise RuntimeError("A disposable GitHub-hosted runner is required")
    if os.environ.get("GITHUB_REPOSITORY") != "later0day/tailremote":
        raise RuntimeError("Unexpected repository")
    if Path(os.environ["GITHUB_WORKSPACE"]).resolve() != REPO:
        raise RuntimeError("Unexpected workspace")
    release = platform.freedesktop_os_release()
    if release.get("ID") != "ubuntu" or release.get("VERSION_ID") != "24.04":
        raise RuntimeError("Ubuntu 24.04 is required")

    event_path = os.environ.get("GITHUB_EVENT_PATH")
    if not event_path:
        raise RuntimeError("The original GitHub event file is required")
    event = json.loads(Path(event_path).read_text())

    def own_public_repo(value):
        return (isinstance(value, dict) and
                value.get("full_name") == "later0day/tailremote" and
                value.get("private") is False)

    if not isinstance(event, dict) or not own_public_repo(event.get("repository")):
        raise RuntimeError("The event must belong to this public repository")
    checkout_sha = command("git", "rev-parse", "HEAD")
    github_sha = os.environ.get("GITHUB_SHA", "")
    if not re.fullmatch(r"[0-9a-f]{40}", checkout_sha) or not re.fullmatch(r"[0-9a-f]{40}", github_sha):
        raise RuntimeError("Missing actual checkout/event commit identity")
    name = os.environ.get("GITHUB_EVENT_NAME")
    ref = os.environ.get("GITHUB_REF")
    identity = {"eventName": name, "eventRef": ref, "eventGithubSHA": github_sha,
                "checkoutSHA": checkout_sha,
                "checkoutTree": command("git", "rev-parse", "HEAD^{tree}")}
    if name == "pull_request":
        pr = event.get("pull_request", {})
        if not isinstance(pr, dict):
            raise RuntimeError("Missing PR event object")
        head, base = pr.get("head", {}), pr.get("base", {})
        if not isinstance(head, dict) or not isinstance(base, dict):
            raise RuntimeError("Missing PR head/base objects")
        if (event.get("number") != 4 or pr.get("number") != 4 or
                event.get("action") not in ("opened", "synchronize") or
                ref != "refs/pull/4/merge" or
                not own_public_repo(head.get("repo")) or
                not own_public_repo(base.get("repo")) or
                head.get("ref") != "experiment/linux-arm-xcode-20261231" or
                base.get("ref") != "fix/global-findings-20261229" or
                head.get("sha") != checkout_sha):
            raise RuntimeError("Only PR4's exact same-repository head/base and checked-out head are allowed")
        identity.update({"prNumber": 4, "eventHeadSHA": head["sha"],
                         "eventBaseSHA": base.get("sha"),
                         "eventPayloadMergeSHA": pr.get("merge_commit_sha")})
    elif name == "workflow_dispatch":
        if ref != "refs/heads/experiment/linux-arm-xcode-20261231" or checkout_sha != github_sha:
            raise RuntimeError("Manual execution requires the exact experiment branch and event SHA")
        identity.update({"prNumber": None, "eventHeadSHA": checkout_sha,
                         "eventBaseSHA": None, "eventPayloadMergeSHA": None})
    else:
        raise RuntimeError("Only the limited PR or manual event is accepted")
    return identity


def entries(ref):
    rows = subprocess.check_output(["git", "ls-tree", "-rz", ref], cwd=REPO)
    result = {}
    for row in rows.split(b"\0"):
        if row:
            meta, path = row.split(b"\t", 1)
            mode, kind, blob = meta.decode().split()
            result[os.fsdecode(path)] = {"mode": mode, "type": kind, "sha": blob}
    return result


def source_receipt(label):
    baseline = PINS["baseline"]
    assert command("git", "rev-parse", baseline["commit"] + "^{tree}") == baseline["tree"]
    before, current = entries(baseline["commit"]), entries("HEAD")
    assert len(before) == baseline["entries"] == 726
    assert all(current.get(path) == entry for path, entry in before.items())
    additions = set(current) - set(before)
    assert additions and all(path.startswith("experiments/linux-arm-xcode/") or
                             path == ".github/workflows/linux-arm-xcode-experiment.yml"
                             for path in additions)
    manifest = []
    for path, entry in sorted(current.items()):
        assert entry["type"] == "blob", "Unexpected submodule or object type"
        full = REPO / path
        data = os.fsencode(os.readlink(full)) if entry["mode"] == "120000" else full.read_bytes()
        blob = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
        assert blob == entry["sha"], "Working source changed: " + path
        if entry["mode"] in ("100644", "100755"):
            assert bool(full.stat().st_mode & 0o111) == (entry["mode"] == "100755"), path
        manifest.append({"path": path, **entry, "sha256": hashlib.sha256(data).hexdigest()})
    value = {"head": command("git", "rev-parse", "HEAD"),
             "tree": command("git", "rev-parse", "HEAD^{tree}"),
             "baseline": baseline, "unchangedProductionEntries": len(before),
             "entries": manifest}
    EVIDENCE.mkdir(exist_ok=True)
    (EVIDENCE / ("source-" + label + ".json")).write_text(json.dumps(value, indent=2) + "\n")
    return value


def verify_archive(path, expected, size=None):
    if not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise ValueError("A complete lowercase SHA-256 is mandatory")
    if size is not None and Path(path).stat().st_size != size:
        raise ValueError("Archive size mismatch")
    if sha256(path) != expected:
        raise ValueError("Archive SHA-256 mismatch; refusing extraction")


def download(pin, target):
    assert pin["url"].startswith("https://")
    assert not target.exists(), "No reuse of unverified tool caches"
    target.parent.mkdir(parents=True, exist_ok=True)
    partial = target.with_suffix(target.suffix + ".partial")
    started = time.monotonic()
    request = urllib.request.Request(pin["url"], headers={"User-Agent": "TailRemote-isolated-experiment"})
    try:
        with urllib.request.urlopen(request, timeout=90) as response, partial.open("xb") as out:
            while block := response.read(1024 * 1024):
                if time.monotonic() - started > 1800:
                    raise TimeoutError("Bounded archive download expired")
                out.write(block)
        verify_archive(partial, pin["sha256"], pin.get("size"))
        partial.rename(target)
    finally:
        partial.unlink(missing_ok=True)
    with (EVIDENCE / "downloads.jsonl").open("a") as out:
        out.write(json.dumps({"url": pin["url"], "sha256": sha256(target),
                              "bytes": target.stat().st_size, "verifiedBeforeExtraction": True}) + "\n")


def extract_verified(pin, archive, destination):
    # Recheck at the extraction boundary; never stream an unverified archive to tar.
    verify_archive(archive, pin["sha256"], pin.get("size"))
    destination.mkdir(parents=True, exist_ok=False)
    if zipfile.is_zipfile(archive):
        with zipfile.ZipFile(archive) as stream:
            for item in stream.infolist():
                resolved = (destination / item.filename).resolve()
                if not resolved.is_relative_to(destination.resolve()):
                    raise ValueError("Unsafe ZIP member")
            stream.extractall(destination)
    else:
        with tarfile.open(archive) as stream:
            stream.extractall(destination, filter="data")


def prepare():
    event_identity = runner_guard()
    source_receipt("before")
    identity = {name: os.environ.get(name) for name in
                ("ImageOS", "ImageVersion", "RUNNER_OS", "RUNNER_ARCH", "RUNNER_ENVIRONMENT",
                 "GITHUB_SHA", "GITHUB_REF", "GITHUB_EVENT_NAME", "GITHUB_RUN_ID", "GITHUB_RUN_ATTEMPT")}
    identity.update({"uname": list(os.uname()), "release": platform.freedesktop_os_release(),
                     "sourceEvent": event_identity})
    (EVIDENCE / "host-identity.json").write_text(json.dumps(identity, indent=2) + "\n")
    if not PINS["darwin_tools"]:
        raise RuntimeError("BLOCKED: reviewed Darwin CMake/CTest/generator pins are missing")
    temp = Path(os.environ["RUNNER_TEMP"])
    cache = temp / "tailremote-experiment-downloads"
    assert not cache.exists()
    cache.mkdir(mode=0o700)
    go_archive = cache / "go.tar.gz"
    download(PINS["go"], go_archive)
    go_root = temp / "tailremote-experiment-go"
    extract_verified(PINS["go"], go_archive, go_root)
    tools = REPO / ".experiment-tools"
    tools.mkdir(mode=0o700)
    for name, pin in PINS["darwin_tools"].items():
        archive = cache / pin["filename"]
        download(pin, archive)
        extracted = tools / ("raw-" + name)
        extract_verified(pin, archive, extracted)
        if name == "cmake":
            bundles = [p for p in extracted.rglob("CMake.app") if p.is_dir() and not p.is_symlink()]
            assert len(bundles) == 1, "Expected exactly one complete CMake.app bundle"
            destination = tools / "cmake/CMake.app"
            destination.parent.mkdir()
            shutil.move(str(bundles[0]), destination)
            for tool in ("cmake", "ctest"):
                binary = destination / "Contents/bin" / tool
                assert binary.is_file()
                binary.chmod(binary.stat().st_mode | 0o111)
        elif name == "ninja":
            binaries = [p for p in extracted.rglob("ninja") if p.is_file() and not p.is_symlink()]
            assert len(binaries) == 1, "Expected exactly one Darwin ninja binary"
            destination = tools / "ninja/bin/ninja"
            destination.parent.mkdir(parents=True)
            shutil.move(str(binaries[0]), destination)
            destination.chmod(0o755)
        else:
            raise ValueError("Unreviewed Darwin tool")
    mbed = REPO / "tailrtc/.deps/cache" / PINS["mbedtls"]["filename"]
    download(PINS["mbedtls"], mbed)
    with Path(os.environ["GITHUB_PATH"]).open("a") as out:
        out.write(str(go_root / "go/bin") + "\n")
    with Path(os.environ["GITHUB_ENV"]).open("a") as out:
        for key, value in {"GOTOOLCHAIN": "local", "GOFLAGS": "-mod=readonly",
                           "GOSUMDB": "sum.golang.org", "GOPROXY": "https://proxy.golang.org",
                           "GOMODCACHE": str(temp / "tailremote-experiment-gomod"),
                           "GOCACHE": str(temp / "tailremote-experiment-gocache")}.items():
            out.write(key + "=" + value + "\n")
    action = REPO / ".experiment-action"
    assert command("git", "rev-parse", "HEAD", cwd=action) == PINS["action"]["commit"]
    assert command("git", "rev-parse", "HEAD^{tree}", cwd=action) == PINS["action"]["tree"]
    assert command("git", "status", "--porcelain=v1", cwd=action) == ""
    for path, expected in PINS["upstream_files"].items():
        assert sha256(action / path) == expected, "Upstream helper changed: " + path
    patch = HERE / "pin-upstream.patch"
    assert sha256(patch) == PINS["action"]["patch_sha256"]
    subprocess.run(["git", "apply", "--unidiff-zero", "--check", str(patch)], cwd=action, check=True)
    subprocess.run(["git", "apply", "--unidiff-zero", str(patch)], cwd=action, check=True)
    changed = command("git", "diff", "--name-only", cwd=action).splitlines()
    assert set(changed) == {"scripts/setup-idroid-macos.sh", "scripts/fetch-toolchain.sh",
                            "scripts/run-xcodebuild-linux.sh"}
    (EVIDENCE / "upstream-patched.json").write_text(json.dumps({
        "actionCommit": PINS["action"]["commit"], "patchSha256": sha256(patch),
        "changed": {path: sha256(action / path) for path in changed}}, indent=2) + "\n")


def self_test():
    # Uses the real extraction boundary with synthetic bytes; no tools or third-party code run.
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        archive = root / "fixture.zip"
        with zipfile.ZipFile(archive, "w") as out:
            out.writestr("tool", "synthetic, never executed")
        pin = {"sha256": sha256(archive), "size": archive.stat().st_size}
        extract_verified(pin, archive, root / "valid")
        assert (root / "valid/tool").read_text() == "synthetic, never executed"
        for invalid in ["", "0" * 64]:
            try:
                extract_verified({"sha256": invalid}, archive, root / "bad")
            except ValueError:
                assert not (root / "bad").exists()
            else:
                raise AssertionError("Unverified extraction accepted")
        unsafe = root / "unsafe.zip"
        with zipfile.ZipFile(unsafe, "w") as out:
            out.writestr("../escape", "synthetic")
        try:
            extract_verified({"sha256": sha256(unsafe)}, unsafe, root / "unsafe")
        except ValueError:
            assert not (root / "escape").exists()
        else:
            raise AssertionError("Unsafe member accepted")
    print("4 synthetic extraction assertions passed; no downloaded code executed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    self_test() if args.self_test else prepare()
