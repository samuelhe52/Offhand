import { strict as assert } from 'node:assert';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { assetName, combine, manifest, releaseInfo, writeManifest } from './manifest.mjs';

const version = '0.3.0';
const revision = '1234567890abcdef'.repeat(2) + '12345678';

test('production metadata requires an exact tag and immutable source revision', () => {
  assert.throws(() => releaseInfo(version, 'v0.3.1', revision), /tag/);
  for (const invalid of [undefined, 'main', revision.slice(0, 12), revision + '0']) {
    assert.throws(() => releaseInfo(version, 'v0.3.0', invalid), /revision/);
  }
  assert.equal(releaseInfo(version, 'v0.3.0', revision).revision, revision);
});

test('offline merge verifies the exact Tauri artifacts, version and publisher', async t => {
  mkdirSync('.local', { recursive: true });
  const root = mkdtempSync(join(process.cwd(), '.local', 'updater-test-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const key = join(root, 'disposable.key');
  const cli = (...args) => execFileSync(process.execPath, ['node_modules/@tauri-apps/cli/tauri.js', 'signer', ...args], {
    stdio: 'ignore', env: { ...process.env, TAURI_SIGNING_PRIVATE_KEY: undefined, TAURI_SIGNING_PRIVATE_KEY_PASSWORD: '' },
  });
  cli('generate', '--ci', '--write-keys', key);
  const pubkey = readFileSync(`${key}.pub`, 'utf8');
  const info = releaseInfo(version, '--debug');
  const mac = 'darwin-aarch64';
  const win = 'windows-x86_64';
  function prepare(platform, signedVersion = version, release = info) {
    const dir = mkdtempSync(join(root, platform));
    const file = join(dir, assetName(release, platform));
    const original = join(dir, platform === mac ? 'SayIt Local.app.tar.gz' : `SayIt Local_${version}_x64-setup.exe`);
    writeFileSync(original, `package for ${platform}`);
    cli('sign', '--private-key-path', key, '--app-version', signedVersion, original);
    renameSync(original, file);
    renameSync(`${original}.sig`, `${file}.sig`);
    const signature = readFileSync(`${file}.sig`, 'utf8');
    const json = manifest(release, platform, signature);
    writeManifest(dir, json, 'build');
    return { dir, file, json };
  }
  const a = prepare(mac);
  const b = prepare(win);
  const notesFile = join(root, 'highlights.txt');
  const notes = 'Faster dictation.\n\n修复了听写问题。';
  writeFileSync(notesFile, notes + '\n');
  const merge = (dirs, key = pubkey, release = info, file = release.debug ? undefined : notesFile) =>
    combine(release, key, dirs, mkdtempSync(join(root, 'merged-')), file);
  const production = releaseInfo(version, 'v0.3.0', revision);
  const apple = prepare(mac, version, production);
  const windows = prepare(win, version, production);
  assert.equal(existsSync(join(apple.dir, 'latest.json')), false);
  await assert.rejects(merge([apple.dir], pubkey, production), /windows-x86_64/);
  await assert.rejects(merge([windows.dir], pubkey, production), /darwin-aarch64/);
  const full = await merge([windows.dir, apple.dir], pubkey, production);
  assert.deepEqual(full.platforms, { ...apple.json.platforms, ...windows.json.platforms });
  assert.equal(full.notes, notes);
  await assert.rejects(merge([apple.dir, windows.dir], pubkey, production, ''), /SAYIT_RELEASE_NOTES_FILE/);
  const debug = await merge([a.dir]);
  assert.deepEqual(debug.platforms, a.json.platforms);
  assert.equal(debug.notes, undefined);
  assert.equal((await merge([a.dir], pubkey, info, notesFile)).notes, notes);
  writeFileSync(notesFile, '  \n');
  await assert.rejects(merge([apple.dir, windows.dir], pubkey, production), /empty/i);
  writeFileSync(notesFile, notes);
  const merged = await merge([a.dir, b.dir]);
  assert.equal(merged.version, version);
  assert.deepEqual(merged.platforms, { ...a.json.platforms, ...b.json.platforms });
  assert.match(merged.platforms[mac].url, /^https:\/\/github\.com\/samuelhe52\/SayIt\/releases\/download\/v0\.3\.0\/[^/]+\.app\.tar\.gz$/);
  assert.match(merged.platforms[win].url, /windows-x86_64.*\.exe$/);
  await assert.rejects(merge([a.dir, a.dir]), /duplicate/i);
  await assert.rejects(merge([a.dir], readFileSync('fixtures/update/unrelated.key.pub', 'utf8')), /signature/i);
  await assert.rejects(merge([a.dir], pubkey, releaseInfo(version, 'v0.3.0', revision)), /manifest/i);
  await assert.rejects(merge([prepare(mac, '0.2.7').dir]), /version/i);
  writeFileSync(a.file, 'changed');
  await assert.rejects(merge([a.dir]), /signature/i);
  const backup = b.json.platforms[win].signature;
  writeFileSync(`${b.file}.sig`, a.json.platforms[mac].signature);
  await assert.rejects(merge([b.dir]), /signature/i);
  writeFileSync(`${b.file}.sig`, backup);
  b.json.platforms[win].url = 'https://example.org/untrusted.exe';
  writeFileSync(join(b.dir, 'platform.json'), JSON.stringify(b.json));
  await assert.rejects(merge([b.dir]), /manifest/i);
});
