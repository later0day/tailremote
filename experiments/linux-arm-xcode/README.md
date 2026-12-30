# Linux ARM / Apple toolchain experiment

This opt-in branch runs **extra compatibility evidence**, not a replacement for
native macOS Xcode16.4/SDK15.5 acceptance. It starts no TailRemote host, GUI,
helper, media, input or installer. No signing identity, Apple cookies or user
Secrets are supplied. The existing Mac/Windows CI and PR3 are not changed.

## Fixed inputs and execution

- Production input: PR3 `f4578cef676dfeb7849fe4462a4cdc030758457c`, tree
  `8332053d97ca13aba0d511350f68c71be03222ad`, all 726 entries unchanged.
- Reviewed Action source:
  [`owngoal-dev/xcodebuild-linux-action-arm64@06cedbf`](https://github.com/owngoal-dev/xcodebuild-linux-action-arm64/tree/06cedbf79494d5093870bc0a1c5e0f9b0b9dceef).
  Checkout is fixed, credentials are not persisted, all relevant helper hashes
  are checked, then `pin-upstream.patch` is applied. Its zero-context format is
  accepted only after those complete fixed-source hashes match. The original Action's MIT
  notice is preserved in `UPSTREAM-LICENSE.txt`; the patch changes are ours.
- That patch locks iDroid to
  [`8bfab69`](https://github.com/tiann/iDroid/tree/8bfab69a86dd52550ceeeb5c19b303248cd2f35b)
  (GPL-3.0-or-later), disables latest/automatic Go toolchain download, and locks
  Go1.26.0 to its official SHA256. iDroid's fwprep dependencies remain fixed by
  its versioned go.mod/go.sum and the Go checksum database. No iDroid binary is
  redistributed here.
- Both fixed Xcode27.3 release archives **must pass SHA256 before extraction**.
  No empty-digest streaming or cookie/token download fallback is reachable.
  `pins.json` identifies the metadata sources; the third-party release digest
  establishes archive identity, not an independent attestation by Apple.
- The fixed Action obtains macOS27.2.1/26B131 firmware members over HTTPS from
  its fixed Apple CDN URL. Its original size checks remain; we record downloaded
  SHA256 values before fwprep installation. Those firmware digests are runtime
  observations, **not independently pinned publisher checksums**.
- Darwin CMake3.31.12/CTest and Ninja1.13.2 use official publisher archive digests.
  The complete CMake.app bundle is retained. Linux tools only build iDroid;
  Darwin tools are executed **inside the guest**. Nothing fakes uname or links
  Linux MbedTLS into a Mac product.

The experiment workflow permits only a public, disposable `ubuntu-24.04-arm`
runner testing the head of `experiment/linux-arm-xcode-20261231`, with `contents: read`, no
persisted checkout credentials, no caches, no matrix, no retry workflow and a
75-minute total cap. The upstream free-space step can remove preinstalled
toolchains **only on that disposable hosted runner**, never on a developer Mac.
Preparation explicitly rejects local Mac and self-hosted execution.

## Stages and evidence

Immediately after the first source checkout, before prepare, SDK downloads or
third-party setup, the workflow runs the versioned host-only
`test_runner_guard.py`. It explicitly loads the actual 23-case test class and
requires 23 executed, no failures/errors/skips. The unchanged case assertions
use synthetic temporary events and scoped platform/command/process-env mocks;
the parent job's GitHub context is not changed. This phase runs no SDK, firmware
or guest tool and records its own log and original exit/tee exit under
`.experiment-evidence/host-preflight/`. These 23 host cases are separate from
the two Darwin XCTest cases, ten native CTests and full320/14/8 below.

1. Record actual runner image/version, Linux uname/arch and committed plus
   working-file input hashes. Validate all original 726 production entries.
2. Start the fixed iDroid/headless Apple userland, record actual guest uname,
   Xcode/Swift/Clang/SDK paths/versions and Darwin CMake/CTest/Ninja identities.
3. Run **two real XCTest cases**: Foundation round-trip and framework/Security
   calls using only synthetic data. No desktop or network is accessed by them.
4. Execute the unchanged `tailrtc/scripts/build_mbedtls_min.sh` in Darwin with
   its verified source archive, Apple ALT/thin-LTO branch and Ninja generator.
5. Build the original native targets and run the **ten registered Darwin CTest
   tests**, including IPv6 address flags. They execute Darwin binaries, not a
   host-side Linux CTest with a cross-compile-only claim.
6. Build the unchanged TailRemote product with SwiftPM Release, arm64,
   `TAILREMOTE_RELEASE_APP` and DTLS-server-only libraries, **without signing or
   launching**. This is not the full signed/bundled `macos/build.sh` pipeline.

Each stage has its original command/exit and tee exit recorded. Failure stops
later stages; no continue-on-error or success retry. Identity/compile logs,
XCTest case results, CTest JUnit, source manifests and product/library hashes
are allowlisted diagnostics. SDKs, firmware, rootfs, archives and output
binaries are not artifacts. The `always()` step attempts to retire only the
owned workspace mount after a failed command; cleanup failure also fails the
job. If runner termination prevents cleanup, the disposable VM is the final
resource boundary.

No `HostHTTPServerTests` full320, nested Python14, Chrome8, workerd, real
screen/audio/input, TCC, native signing, service/update installation or
Xcode16.4/SDK15.5 result is implied. Node/workerd/Chrome are **not installed or
silently skipped**; that complete suite is simply outside this first workflow.
`swift --disable-sandbox` here disables only SwiftPM's build sandbox in the
disposable compatibility guest, not user-system security or product checks.

## Trigger and review

Automatic execution accepts only ordinary `pull_request` opened/synchronize
events targeting `fix/global-findings-20261229`, limited to the experiment
paths. The job and preparation both require this public repository's **PR4**,
`refs/pull/4/merge`, and the exact same-repository head/base branch names.
Checkout explicitly selects the event's PR head SHA, and preparation verifies
the actual checkout against that SHA. The original event GITHUB_SHA/ref are
never overwritten: the allowlisted identity receipt distinguishes event merge
identity from the actual tested head and tree. It does not upload the event JSON.

There is no automatic push/create subscription, so one normal PR synchronize
update does not create a second push run. `workflow_dispatch` remains for when
its platform prerequisites are met; it requires the original exact experiment
branch ref and checkout matching the event SHA. It is not invoked by this change.
The first publication's push-filtered empty run/check receipts remain history;
they do not prove a missing push event, capacity failure or permission problem.
This correction adds real PR event coverage, not a retrospective cause claim.

Existing CI Checks and unsigned-Windows push workflows allow only main; their
PR triggers target main. PR4's base stays the fix branch, keeping the review to
experimental files and avoiding those main-targeted CI triggers. Do not merge
or publish this branch as a product fix.

No script here is an installation instruction for a user's Mac. Local review
is limited to source/patch/hash checks, actionlint, bash syntax and synthetic
tests of our archive boundary and stage exit propagation. The first real run
may fail on compatibility, missing APIs, disk capacity or tool layouts; preserve
that original result before deciding a narrowly justified follow-up.
