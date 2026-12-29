# CI and release recovery

The macOS jobs build and test once per attempt. Attempt 1 uses `macos-15`,
attempt 2 uses `macos-26`, and attempt 3 returns to `macos-15`. Successful
Windows and Linux jobs are retained when GitHub reruns failed jobs. Release
packaging downloads the single `macos-arm64` artifact, keeping the DMG, ZIP,
and tar archive from the same build together.

`Retry runner capacity` runs on Ubuntu after a failed CI or Release workflow
on this repository's `main` branch. It requests another attempt only when all
unsuccessful jobs have no executed steps and GitHub check annotations explicitly
report a hosted runner capacity failure. It checks the current attempt to avoid
duplicating a manual retry and stops after three attempts. It repeats the run,
attempt and cancellation checks immediately before requesting a rerun. Test failures,
compilation errors, manual cancellations, and unknown failures need inspection.
It uses `GITHUB_TOKEN`; a personal access token or a local watchdog is unnecessary.

For `CI Checks` push and dispatch runs, both checks also require the current
`main` SHA and no newer same-repository push/dispatch run of that workflow,
including a newer run for the same SHA. Failed or incomplete reads cannot
authorize a retry. Reruns use a separate concurrency group for their run ID;
they cannot cancel or replace the newest first attempt if a push races the final
API check. `Release` dispatches may intentionally build an older SHA, so they
retain the attempt/cancellation guards without the latest-main requirement.

The existing macOS job also configures a separate build directory under
`RUNNER_TEMP`, builds only `test_ipv6_address_flags`, and runs only that CTest
with `--no-tests=error`. The full `HostHTTPServerTests` Swift filter, including
the DirectIPv6 four-slot regressions, remains in place. Changes to the native
IPv4 media helper trigger this job, but public STUN/media integration stays
explicitly opt-in; it is not executed by default CI.

The existing Ubuntu web job also runs `tests/session-cleanup-browser.py` with
the same installed Chromium launcher as the web smoke test. It exercises real
browser fetches for native and Cloudflare session retirement, including
pagehide keepalive and late answers, using only a disposable loopback host.
Changes to that script trigger the web job directly. The existing Arch Linux
job runs `tests/linux/test_direct_startup_log.py` after its build dependencies
are available; this compiles and executes the production startup formatter
with synthetic credentials. `tests/linux/**` and `linux/**` already route to
that job. Neither regression needs production credentials or public media.

Fork updater contracts use the existing jobs too: `tests/*.test.mjs` includes
the five generator cases, and generator-only source changes explicitly trigger
the web job. The Arch job runs the six production updater/parser/shell cases
and the five production update-CLI component cases. The CLI fixture's pipe2
and package-database adapters are guarded by `__APPLE__`; Linux uses its native
APIs and package database. Linker dead-code removal is selected per platform
(`-dead_strip` on macOS, `--gc-sections` on Linux).
The existing Windows unit-test build registers `test_updater_channel`, linking
the production JSON parser and keeping assertions enabled in Release; the
Windows workflow already watches `windows/**` and `tests/windows/**` for push
and PR events. Portable parser evidence is not a Windows/WinHTTP build result.
The Ubuntu web job also runs `tests/windows/test_updater_apply_freshness.py`
with the existing C++ compiler. It compiles the real apply preflight and version
comparison, replacing only the PE-version read and staging side effects. The
script and `windows/host/updater/**` trigger this job directly. Its four cases
are portable policy checks, not Windows SDK, WinHTTP or installation tests.

Publishing metadata rejects repositories other than `later0day/tailremote` and
non-stable versions below `2.5.3` before authorizing builds or release writes.
Non-publishing `test-signing` builds keep their development-version behavior.
The same metadata version is passed to the macOS bundle, Windows package/build,
Arch pkgver and Debian build/package. Both signed and external unsigned Windows
artifact sets retain canonical versioned filenames. The manifest is a fork
GitHub release asset; an optional R2 binary mirror is not an updater fallback
or an official updates-domain publication.

Both Windows workflows resolve the compiler through a temporary CMake probe
before restoring Mbed TLS. The cache key and bootstrap stamp include the actual
MSVC compiler version, full `cl.exe` file version and hash, Visual Studio
instance/generator, tools version, and host/target architecture. Both LTCG
library configurations pin the probed generator, instance and tools version.
Missing compiler metadata fails before cache reuse; a changed identity rebuilds
the libraries. There is no generic `unknown` or prefix fallback cache. macOS CI
also includes the selected Xcode version/build in its thin-LTO cache key, as
Release already does; the shell bootstrap's local stamp policy is unchanged.

Before creating a Release or uploading draft assets, the publish step reads the
remote tag, fetches an existing tag without changing any tags, peels it to a
commit and requires it to equal `GITHUB_SHA`. This applies even if no Release
exists yet. Only a confirmed absent tag may use `--target` to create one. Remote
read errors, non-commit tags, and unknown release metadata fail closed. Release
metadata is read as paginated structured JSON; API failure is not treated as
absence. Published releases remain immutable, and external unsigned Windows
artifacts still force a draft. No tags are moved or deleted automatically.
An existing draft without a verifiable remote tag cannot replace assets.

Offline recovery contracts run with:

```sh
node --test tests/retry-capacity.test.mjs
python3 -m unittest -v tests/macos/test_release_contract.py tests/macos/test_ci_delivery_contract.py
```

The publish fixtures use temporary
local Git repositories and a structured `gh` stub, never a real release. The
cross-platform MSVC contracts verify wiring and reject a non-MSVC CMake probe;
an actual Windows build is still needed to validate MSVC/LTCG execution.

This policy reduces manual recovery; both hosted macOS labels can still lack
capacity. Job timeouts limit execution time, not time waiting for a runner.
After the retry limit, inspect the annotations and rerun failed jobs manually.
Do not skip checks or publish an incomplete release to work around capacity.
Dedicated runner capacity would require a separately maintained Mac or a paid
runner; neither is configured by these workflows.

The previous two-entry matrix was not a first-success race. A matrix runs every
entry, and downstream jobs normally wait for every required job to succeed.
Flattening two artifact directories could also mix packages from different
builds. The workflows now use a single job and a single artifact instead.

See GitHub's documentation on [matrix execution](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/run-job-variations),
[job dependencies](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idneeds),
and [workflow-run events](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run).
