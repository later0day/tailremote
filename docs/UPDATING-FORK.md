# Fork update channel / 本分支更新说明

The distribution and updater repository is **later0day/tailremote**, channel **fork**:

- Releases / downloads / notes: https://github.com/later0day/tailremote/releases
- Manifest: https://github.com/later0day/tailremote/releases/latest/download/latest.json

This is a **software distribution channel**, separate from the Cloudflare Direct / Tailscale / LAN connection modes. For a Mac host without Tailscale, use the [Cloudflare deployment and browser guide](CLOUDFLARE-DEPLOYMENT.md); selecting that mode does not select another updater. The App's update source/notes identify this repository and fork channel. Do not use an upstream package or mirror to bypass a fork manifest error.

macOS, Windows and Linux reject another repository/channel, noncanonical package URLs, missing or invalid SHA-256, and redirects outside this repository's GitHub release paths and GitHub's release-asset CDN. They never fall back to `LewisOrton/tailremote`, `updates.tailremote.com` or `dl.tailremote.com`. TLS verification remains enabled. SHA-256 protects consistency with the manifest; it is not an independent publisher signature. Existing macOS code-signature / Team ID checks and Windows publisher checks remain in place. Unsigned fork packages do not acquire official publisher identity.

## Current publication boundary / 当前发布边界

Anonymous read-only checks on 2026-12-29 found the latest public fork release is **v2.5.2**. Its `latest.json` and `SHA256SUMS.txt` are readable, but that manifest has no repository/channel identity and still names upstream/CDN package URLs. It is deliberately rejected. These historical binaries predate current source fixes.

A development source build may still display **2.0.0**. This source generation therefore has an explicit update floor of **2.5.3**, in addition to normal newer-version comparison. This prevents v2.5.2 from being offered over the newer source tree. It does not claim that 2.5.3 exists or has been released. A manifest error is an update-channel error, not proof that the installed build is up to date. Until a reviewed eligible release exists, keep the reviewed source build; do not install the historical release to “fix” checking for updates.

本分支历史 v2.5.2 不含当前修复，且旧 manifest 仍指向上游。当前更新器会拒绝它，不回退官方，也不猜测无 hash 的下载地址。源码构建即使显示 2.0.0，也受 2.5.3 最低版本保护。本次修改不创建 tag / Release、不部署、不触发 App 更新。

The reviewed development candidate is a source build of `e7640ec71fc38e4ef7f18e0aaf81cab4eb69c88d`, with that `TailRemoteSourceRevision` in its signed Info.plist; its display version remains 2.0.0. This is provenance metadata for that candidate, not a claim that ordinary `build.sh` automatically embeds a Git SHA or that 2.5.3 has been published. That is a **historical candidate**, not an identity for every later source revision. Current `main` also contains subsequent helper/TailRTC changes; a documentation commit neither installs those changes nor redeploys the Worker. Keep source SHA, installed App/helper, Worker/web deployment and any uninstalled candidate separate in the [source/evidence index](CLOUDFLARE-DIRECT-VALIDATION.md#current-source-baseline). Use the [current main source instructions](../README.md#build-this-fork) until an eligible release exists. The 2026-12-30 fixes are integrated on the repair branch / draft PR3, with controlled Mac and native Windows results indexed in the [fix follow-up](CLOUDFLARE-DIRECT-VALIDATION.md#fixes-20261230). They are not merged into main or installed/deployed by this documentation update; no automatic update or live helper replacement is performed.

## Windows portable update failure and recovery

The repaired portable-copy path backs up overwritten files before applying changes. An apply failure does not restart the host/service, even after a complete rollback. Complete rollback and confirmed extraction-child quiescence allow temporary staging cleanup; an incomplete rollback or unconfirmed owned child/Job leaves recovery material and returns failure. Preserve that material for explicit recovery rather than automatically starting a potentially mixed installation. This is not a power-loss-atomic transaction or an automatic crash-recovery promise. The [native controlled regression](CLOUDFLARE-DIRECT-VALIDATION.md#fixes-20261230) is separate from a real signed update installation.

## Preparing an eligible release / 后续发布契约

After explicit release authorization, use a stable version **>=2.5.3**, newer than the installed build. Set the packaged app / host version to that same version. Build and validate the intended platforms before publishing; Cloudflare Direct host support in this fork is macOS only, with browser viewers on other systems.

The generator requires the actual macOS arm64 ZIP + DMG, Windows x64 ZIP + setup, Arch x86_64 and Debian amd64 / arm64 artifacts. macOS x86_64 is optional. It computes SHA-256 from each real file and emits `repository`, `channel`, canonical `releaseUrl`, and canonical versioned package URLs. An ARM64 BCJ tar.xz, when present, is offered only to macOS 14+; macOS 13 retains ZIP. The example below is a preparation command, not proof that those binaries exist:

```sh
node scripts/generate-latest-json.mjs --repo later0day/tailremote --version 2.5.3 --tag v2.5.3 --artifacts-dir ./reviewed-release-artifacts --output ./reviewed-latest.json
```

Publish the reviewed matching assets, `latest.json` and `SHA256SUMS.txt` together only after authorization. Verify the public latest alias and hashes afterwards. Do not rewrite an old release's version to disguise older binaries. There is no CDN publishing requirement or official-channel fallback for this fork.

## Local regression commands / 本地回归

- `node --test tests/generate-latest-json.test.mjs`
- macOS: `swift test --package-path macos --scratch-path <isolated-path> --filter 'ForkUpdatePolicyTests|UpdaterMenuTests'` (also isolate Mbed TLS/cache/config paths; do not overwrite a running app).
- `python3 tests/linux/test_updater_channel.py` runs the production Linux parser / command formatter with disposable files and mocked transport/install boundaries. It does not install a package or prove real GitHub binary download.
- Create a private build directory with `UPDATER_TEST_DIR=$(mktemp -d)`, then run `clang++ -std=c++17 -Wall -Wextra -Werror tests/windows/updater_channel_contract.cpp windows/host/json/Json.cpp -o "$UPDATER_TEST_DIR/updater-channel-test"` and execute that binary: portable production-parser / policy checks, not a Windows host build.
- Existing Linux native `test_update_check` covers parser, cancellation, update freshness and authenticated HTTP integration in its supported Linux test environment.

Linux and Windows native compilation / installation still require their real platform runners. A passing macOS test does not certify them. Public metadata reachability does not certify the binary contents or successful update installation.
