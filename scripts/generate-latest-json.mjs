#!/usr/bin/env node
import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';

function parseArgs(argv) {
  const args = {};
  for (let i = 2; i < argv.length; i++) {
    const key = argv[i];
    if (!key.startsWith('--')) continue;
    const name = key.slice(2);
    const next = argv[i + 1];
    if (next !== undefined && !next.startsWith('--')) {
      args[name] = next;
      i++;
    } else {
      args[name] = true;
    }
  }
  return args;
}

function sha256File(filePath) {
  const hash = createHash('sha256');
  hash.update(readFileSync(filePath));
  return hash.digest('hex');
}

const args = parseArgs(process.argv);
const version = String(args.version || '').replace(/^v/, '');
const tag = args.tag || `v${version}`;
const repo = args.repo || 'later0day/tailremote';
const artifactsDir = args['artifacts-dir'] || 'release-artifacts';
const outputPath = args.output || 'latest.json';
const notes = (typeof args.notes === 'string' && args.notes.trim()) ||
  (typeof args['notes-file'] === 'string' && existsSync(args['notes-file'])
    ? readFileSync(args['notes-file'], 'utf8').trim() : '') ||
  `TailRemote ${version}`;

if (repo !== 'later0day/tailremote') throw new Error('Unapproved update repository; expected later0day/tailremote');
if (args['r2-base']) throw new Error('External update fallback is not enabled for this fork');
const parts = version.split('.').map(Number);
if (!/^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$/.test(version)
    || parts.some(n => !Number.isSafeInteger(n) || n > 2147483647)
    || parts[0] < 2 || (parts[0] === 2 && parts[1] < 5)
    || (parts[0] === 2 && parts[1] === 5 && parts[2] < 3)) {
  throw new Error('Unsupported fork update version: use a stable version >=2.5.3; historical packages predate this source');
}
if (tag !== `v${version}`) throw new Error('Update tag must match the manifest version');

const files = existsSync(artifactsDir) ? readdirSync(artifactsDir) : [];

const matchers = [
  ['macos-arm64', (f) => f === `TailRemote-${version}-arm64.zip`],
  ['macos-x86_64', (f) => f === `TailRemote-${version}-x86_64.zip`],
  ['windows-x64-setup', (f) => f === `TailRemote-${version}-windows-x64-setup.exe`],
  ['windows-x64', (f) => f === `TailRemote-${version}-windows-x64.zip`],
  ['linux-arch-x86_64', (f) => f === `tailremote-${version}-1-x86_64.pkg.tar.zst`],
  ['linux-deb-amd64', (f) => f === `tailremote_${version}_amd64.deb`],
  ['linux-deb-arm64', (f) => f === `tailremote_${version}_arm64.deb`],
];

const required = [`TailRemote-${version}-arm64.zip`, `TailRemote-${version}-arm64.dmg`,
  `TailRemote-${version}-windows-x64.zip`, `TailRemote-${version}-windows-x64-setup.exe`,
  `tailremote-${version}-1-x86_64.pkg.tar.zst`, `tailremote_${version}_amd64.deb`, `tailremote_${version}_arm64.deb`];
const missing = required.filter(name => !files.includes(name));
if (missing.length) throw new Error('Missing release artifacts: ' + missing.join(', '));
const platforms = {};
for (const [platformKey, match] of matchers) {
  const filename = files.find(match);
  if (!filename) continue;
  const fullPath = join(artifactsDir, filename);
  platforms[platformKey] = {
    version,
    urls: [
      `https://github.com/${repo}/releases/download/${tag}/${filename}`,
    ],
    sha256: sha256File(fullPath),
  };
}

const macXz = `TailRemote-${version}-arm64.tar.xz`;
if (files.includes(macXz)) {
  // This archive uses the ARM64 BCJ filter: only macOS 14+ should select it.
  platforms['macos-arm64'].xzArm64Urls = [`https://github.com/${repo}/releases/download/${tag}/${macXz}`];
  platforms['macos-arm64'].xzArm64Sha256 = sha256File(join(artifactsDir, macXz));
}

let notesI18n = undefined;
if (args['notes-i18n-file'] && existsSync(args['notes-i18n-file'])) {
  notesI18n = JSON.parse(readFileSync(args['notes-i18n-file'], 'utf8'));
}

const manifest = {
  schemaVersion: 1,
  repository: repo,
  channel: 'fork',
  releaseUrl: `https://github.com/${repo}/releases/tag/${tag}`,
  version,
  pubDate: new Date().toISOString().slice(0, 10),
  notes,
  ...(notesI18n ? { notesI18n } : {}),
  platforms,
};

mkdirSync(dirname(outputPath), { recursive: true });
writeFileSync(outputPath, JSON.stringify(manifest, null, 2) + '\n', 'utf8');
console.log(`Generated ${outputPath} for v${version} with platforms: ${Object.keys(platforms).join(', ') || '(none)'}`);
