#!/usr/bin/env python3
"""Allowlisted diagnostics, actual test evidence, and owned bind-mount retirement."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

from prepare import EVIDENCE, REPO, command, runner_guard, source_receipt


def finish(outcome):
    runner_guard()
    EVIDENCE.mkdir(exist_ok=True)
    work = Path(os.environ["RUNNER_TEMP"]) / "tailremote-idroid-experiment"
    # Never upload rootfs, archives, tool binaries, a whole HOME or the environment.
    for path, name in [(work / "idroid-source.txt", "idroid-source.txt"),
                       (work / "firmware-downloaded-sha256.txt", "firmware-sha256.txt"),
                       (work / "ikernel-sha256.txt", "ikernel-sha256.txt"),
                       (work / "root/work/run.log", "guest-wrapper.log"),
                       (work / "root/work/ikernel-launchd.log", "launchd.log"),
                       (work / "root/work/tailremote-experiment/native/CMakeCache.txt", "native-CMakeCache.txt"),
                       (work / "root/work/tailremote-experiment/native/CMakeFiles/CMakeConfigureLog.yaml", "native-CMakeConfigureLog.yaml"),
                       (work / "root/work/tailremote-experiment/native/CMakeFiles/3.31.12/CMakeSystem.cmake", "native-CMakeSystem.cmake"),
                       (work / "root/work/tailremote-experiment/native/Testing/Temporary/LastTest.log", "native-LastTest.log")]:
        if path.is_file():
            shutil.copyfile(path, EVIDENCE / name)
    source_receipt("after")
    stages = []
    path = EVIDENCE / "stages.tsv"
    if path.exists():
        for line in path.read_text().splitlines():
            name, begin, end, code, tee = line.split("\t")
            stages.append({"name": name, "startUTC": begin, "endUTC": end,
                           "originalExit": int(code), "teeExit": int(tee)})
    result = {"runtimeActionOutcome": outcome, "stages": stages,
              "scope": "Extra Xcode27.3/SDK27.3 under iDroid on Linux ARM",
              "full320Run": False, "nested14Run": False, "browser8Run": False,
              "nativeMac16_4SDK15_5Acceptance": False,
              "signedAppOrInstallOrMediaAcceptance": False}
    (EVIDENCE / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    if outcome == "success":
        expected = ["identity", "minimal-xctest", "mbedtls", "native-configure",
                    "native-build", "native-list", "native-ctest", "tailremote-build", "product-summary"]
        assert [s["name"] for s in stages] == expected
        assert all(s["originalExit"] == s["teeExit"] == 0 for s in stages)
        log = (EVIDENCE / "logs/minimal-xctest.log").read_text()
        names = ["testFoundationRoundTrip", "testFrameworkSymbolsAndRandom"]
        for name in names:
            lines = [line for line in log.splitlines() if "Test Case " in line and name in line]
            assert len(lines) == 2 and "started" in lines[0] and "passed" in lines[1], lines
        assert "Test Suite 'All tests' passed" in log
        cases = ET.parse(EVIDENCE / "native-junit.xml").findall(".//testcase")
        required = {"test_sdp", "test_stun", "test_stun_gather", "test_rtp_packetizer",
                    "test_dtls_srtp", "test_bwe", "test_sctp", "test_session",
                    "test_session_dualstack", "test_ipv6_address_flags"}
        assert len(cases) == len(required) and {c.attrib["name"] for c in cases} == required
        assert all(c.find("failure") is None and c.find("error") is None and
                   c.find("skipped") is None for c in cases)
        result.update({"minimalXCTestPassed": len(names), "darwinCTestPassed": len(cases)})
    (EVIDENCE / "result.json").write_text(json.dumps(result, indent=2) + "\n")


def unmount():
    runner_guard()
    target = Path(os.environ["RUNNER_TEMP"]) / "tailremote-idroid-experiment/root/work/workspace"
    if not target.exists():
        return
    state = subprocess.run(["mountpoint", "-q", str(target)])
    if state.returncode == 32:
        return
    if state.returncode != 0:
        raise RuntimeError("Cannot determine owned mount state")
    source = command("findmnt", "-nro", "SOURCE", "-M", str(target))
    # findmnt's source may be /dev/root[/home/runner/work/...], not a plain directory.
    expected = str(REPO)
    if source != expected and not source.endswith("[" + expected + "]"):
        raise RuntimeError("Refusing to unmount an unexpected source: " + source)
    subprocess.run(["sudo", "umount", "--", str(target)], check=True)


if __name__ == "__main__":
    failed = None
    try:
        finish(sys.argv[1])
    except Exception as exc:
        failed = exc
    finally:
        try:
            unmount()
        except Exception as exc:
            failed = failed or exc
    if failed is not None:
        raise failed
