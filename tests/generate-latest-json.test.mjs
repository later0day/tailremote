import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptPath = join(dirname(fileURLToPath(import.meta.url)), '..', 'scripts', 'generate-latest-json.mjs');

function run(args) {
  return execFileSync(process.execPath, [scriptPath, ...args], { encoding: 'utf8' });
}

function makeArtifacts(version, { omit = [] } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'tr-latest-json-'));
  const artifacts = [
    [`TailRemote-${version}-arm64.zip`, 'maczip'],
    [`TailRemote-${version}-arm64.dmg`, 'macdmg'],
    [`TailRemote-${version}-arm64.tar.xz`, 'macota'],
    [`TailRemote-${version}-windows-x64-setup.exe`, 'winsetup'],
    [`TailRemote-${version}-windows-x64.zip`, 'winzip'],
    [`tailremote-${version}-1-x86_64.pkg.tar.zst`, 'archpkg'],
    [`tailremote_${version}_amd64.deb`, 'debamd'],
    [`tailremote_${version}_arm64.deb`, 'debarm'],
  ];
  for (const [name, content] of artifacts) {
    if (omit.includes(name)) continue;
    writeFileSync(join(dir, name), content);
  }
  return dir;
}

test('manifest includes every platform key the updaters parse', () => {
  const version = '9.9.9';
  const dir = makeArtifacts(version);
  const out = join(dir, 'latest.json');
  try {
    run(['--version', version, '--artifacts-dir', dir, '--output', out, '--repo', 'LewisOrton/tailremote']);
    const manifest = JSON.parse(readFileSync(out, 'utf8'));
    // Keys must cover: macos UpdaterTypes (macos-arm64), windows Updater.cpp (windows-x64-setup /
    // windows-x64), linux tr_update.c (linux-deb-amd64 / linux-deb-arm64 / linux-arch-x86_64).
    for (const key of ['macos-arm64', 'windows-x64-setup', 'windows-x64', 'linux-deb-amd64', 'linux-deb-arm64', 'linux-arch-x86_64']) {
      assert.ok(manifest.platforms[key], `manifest missing platforms["${key}"]`);
    }
    assert.equal(manifest.version, version);
    assert.match(manifest.pubDate, /^\d{4}-\d{2}-\d{2}$/);
    // SHA-256 must be the real digest of the artifact bytes.
    const expected = createHash('sha256').update('maczip').digest('hex');
    assert.equal(manifest.platforms['macos-arm64'].sha256, expected);
    // URLs point at the pinned repo and R2 mirror, using the GitHub release tag.
    assert.ok(manifest.platforms['macos-arm64'].urls.includes(
      `https://github.com/LewisOrton/tailremote/releases/download/v${version}/TailRemote-${version}-arm64.zip`));
    assert.ok(manifest.platforms['macos-arm64'].urls.some((u) => u.startsWith('https://dl.tailremote.com/releases/')));
    // Linux deb entries carry the artifact-specific filenames (underscores), not the Arch name.
    assert.ok(manifest.platforms['linux-deb-amd64'].urls[0].endsWith(`tailremote_${version}_amd64.deb`));
    assert.ok(manifest.platforms['linux-deb-arm64'].urls[0].endsWith(`tailremote_${version}_arm64.deb`));
    assert.ok(manifest.platforms['linux-arch-x86_64'].urls[0].endsWith(`tailremote-${version}-1-x86_64.pkg.tar.zst`));
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('fails when a required artifact is missing', () => {
  const version = '9.9.9';
  const dir = makeArtifacts(version, { omit: [`TailRemote-${version}-arm64.zip`] });
  try {
    assert.throws(() => run(['--version', version, '--artifacts-dir', dir, '--output', join(dir, 'x.json')]),
      /Missing release artifacts/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('linux deb sha256 flows into the update command check clause', () => {
  // Guard the contract the deb updaters depend on: a deb platform entry with a
  // sha256 lets tr_update_format_command() emit the `sha256sum -c` guard.
  const version = '9.9.9';
  const dir = makeArtifacts(version);
  const out = join(dir, 'latest.json');
  try {
    run(['--version', version, '--artifacts-dir', dir, '--output', out]);
    const manifest = JSON.parse(readFileSync(out, 'utf8'));
    for (const [key, content] of [['linux-deb-amd64', 'debamd'], ['linux-deb-arm64', 'debarm']]) {
      const sha = manifest.platforms[key]?.sha256;
      assert.ok(sha && /^[0-9a-f]{64}$/.test(sha), `${key} has no valid sha256`);
      assert.equal(sha, createHash('sha256').update(content).digest('hex'));
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
