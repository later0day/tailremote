"""Execute the production apply preflight without Windows SDK or installation.

The apply prefix ends at its real first staging call. The SemVer parser and
comparison are extracted verbatim from Updater.cpp; channel policy and public
types are included directly. Only currentVersion's PE-resource boundary and
staging are replaced. This is not a WinHTTP/MSVC/installer test.
"""

from pathlib import Path
import os
import shlex
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
UPDATER = ROOT / "windows/host/updater"


def production_preflight_source():
    updater = (UPDATER / "Updater.cpp").read_text()
    apply = (UPDATER / "UpdaterApply.cpp").read_text()
    semver = updater[updater.index("struct SemVer {"):updater.index("bool httpGetToString(")]
    compare = updater[updater.index("bool isNewerVersion("):updater.index("bool isInstalledBuild(")]
    start = apply.index("ApplyResult downloadAndApplyUpdate(")
    staging = "    const auto updateDir = createUpdateStagingDir();"
    if apply.count(staging) != 1:
        raise AssertionError("Locate the actual unique first staging call; do not substitute a policy mirror")
    preflight = apply[start:apply.index(staging) + len(staging)]
    return r'''
#include "windows/host/updater/Updater.h"
#include "windows/host/updater/UpdateChannel.h"
#include <cstdio>
#include <iostream>
namespace fixture {
std::string installed;
int versionReads = 0, stagingEntries = 0, callbacks = 0;
struct StagingReached {};
}
namespace tv::updater {
namespace {
''' + semver + r'''
std::wstring createUpdateStagingDir() {
    ++fixture::stagingEntries;
    throw fixture::StagingReached{}; // no filesystem, download or installer
}
}
''' + compare + r'''
std::string currentVersion() {
    ++fixture::versionReads;
    return fixture::installed; // substitute only the Windows PE resource read
}
''' + preflight + r'''
    (void)updateDir;
    return res;
}
}
int main(int argc, char** argv) {
    if (argc != 5) return 2;
    fixture::installed = argv[1];
    tv::updater::UpdateInfo info;
    info.version = argv[2];
    info.isSetup = std::string(argv[3]) == "setup";
    info.sha256 = std::string(64, 'a');
    info.urls = {std::string(tv::updater::channel::releaseBase) + "/download/v" + info.version +
        "/TailRemote-" + info.version + "-windows-x64" + (info.isSetup ? "-setup.exe" : ".zip")};
    const std::string mode = argv[4];
    if (mode == "bad-sha") info.sha256.clear();
    if (mode == "other-repo") info.urls[0].replace(info.urls[0].find("later0day"), 9, "elsewhere");
    auto invoke = [&] {
        tv::updater::ApplyResult result;
        try {
            result = tv::updater::downloadAndApplyUpdate(info, false, 0,
                [](tv::updater::ApplyStage) { ++fixture::callbacks; },
                [](double) { ++fixture::callbacks; });
        } catch (const fixture::StagingReached&) {}
        return result;
    };
    auto result = invoke();
    const int first = fixture::stagingEntries;
    if (mode == "advance") {
        fixture::installed = "2.7.0"; // same previously eligible UpdateInfo, newer installed self
        result = invoke();
    }
    std::cout << "first_staging=" << first << '\n'
              << "second_staging=" << fixture::stagingEntries - first << '\n'
              << "version_reads=" << fixture::versionReads << '\n'
              << "callbacks=" << fixture::callbacks << '\n'
              << "ok=" << result.ok << '\n'
              << "error=" << result.error << '\n';
}
'''


class ApplyFreshnessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scratch = tempfile.TemporaryDirectory(prefix="tailremote-win-apply-")
        cls.addClassCleanup(cls.scratch.cleanup)
        directory = Path(cls.scratch.name)
        source = directory / "preflight.cpp"
        source.write_text(production_preflight_source())
        cls.binary = directory / "preflight"
        compiler = shlex.split(os.environ["CXX"]) if os.environ.get("CXX") else [
            shutil.which("clang++") or shutil.which("c++") or "c++"
        ]
        subprocess.run(compiler + ["-std=c++20", "-Wall", "-Wextra", "-Werror",
            "-Wno-unused-parameter", "-I", str(ROOT), str(source), "-o", str(cls.binary)], check=True)

    def run_preflight(self, version, setup, mode="valid", installed="2.6.0"):
        result = subprocess.run([str(self.binary), installed, version, "setup" if setup else "portable", mode],
                                check=True, capture_output=True, text=True)
        return dict(line.split("=", 1) for line in result.stdout.splitlines())

    def test_equal_and_older_are_rejected_before_staging(self):
        for setup in (False, True):
            for version in ("2.5.3", "2.6.0"):
                with self.subTest(setup=setup, version=version):
                    result = self.run_preflight(version, setup)
                    self.assertEqual(result["first_staging"], "0")
                    self.assertEqual(result["version_reads"], "1")
                    self.assertEqual(result["callbacks"], "0")
                    self.assertEqual(result["ok"], "0")
                    self.assertTrue(result["error"])

    def test_newer_valid_package_reaches_the_real_staging_boundary(self):
        for setup in (False, True):
            with self.subTest(setup=setup):
                result = self.run_preflight("2.6.1", setup)
                self.assertEqual(result["first_staging"], "1")
                self.assertEqual(result["version_reads"], "1")

    def test_same_update_info_rechecks_the_installed_version_on_each_apply(self):
        for setup in (False, True):
            with self.subTest(setup=setup):
                result = self.run_preflight("2.6.1", setup, "advance")
                self.assertEqual(result["first_staging"], "1")
                self.assertEqual(result["second_staging"], "0")
                self.assertEqual(result["version_reads"], "2")
                self.assertTrue(result["error"])

    def test_original_package_validation_still_precedes_side_effects(self):
        for setup in (False, True):
            for version, mode in (("2.6.1", "bad-sha"), ("2.6.1", "other-repo"), ("2.5.2", "valid")):
                with self.subTest(setup=setup, version=version, mode=mode):
                    result = self.run_preflight(version, setup, mode, installed="2.0.0")
                    self.assertEqual(result["first_staging"], "0")
                    self.assertEqual(result["version_reads"], "0")
                    self.assertEqual(result["callbacks"], "0")
                    self.assertEqual(result["error"], "Invalid update metadata")


if __name__ == "__main__":
    unittest.main(verbosity=2)
