import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { verifyMacDistribution } from './packaging.mjs';

const action = process.argv[2];
const { productName, identifier, version } = JSON.parse(readFileSync('desktop/tauri.conf.json'));
const name = productName + '.app';
const installed = join('/Applications', name);
const target = resolve('target');
const bundle = join(target, 'release/bundle/macos', name);
const env = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
  !/^(TAURI_(SIGNING_)?PRIVATE_KEY|APPLE_)/i.test(key)));
const read = (command, ...args) => execFileSync(command, args, { env, encoding: 'utf8' }).trim();
const run = (command, ...args) => execFileSync(command, args, { env, stdio: 'inherit' });

function identity() {
  const requested = process.env.APPLE_SIGNING_IDENTITY?.trim();
  const matches = [...read('security', 'find-identity', '-v', '-p', 'codesigning')
    .matchAll(/([A-F0-9]{40}) "(Developer ID Application: [^"]+)"/g)]
    .filter(([, hash, label]) => requested === undefined || requested === hash || requested === label);
  if (matches.length !== 1) {
    throw new Error('Select one valid Developer ID Application certificate with APPLE_SIGNING_IDENTITY (full name or SHA-1).');
  }
  console.log('Signing with', matches[0][2]);
  return matches[0][1];
}

function verify(app) {
  verifyMacDistribution(app, env);
  run('codesign', '--verify', '-R=identifier "' + identifier + '"', app);
  const entitlements = read('codesign', '-d', '--entitlements', '-', '--xml', app);
  const permissions = execFileSync('plutil', ['-convert', 'json', '-o', '-', '-'],
    { input: entitlements, encoding: 'utf8' });
  if (JSON.parse(permissions)['com.apple.security.device.audio-input'] !== true) throw new Error('Missing microphone entitlement');
  console.log('Verified Developer ID, bundle identity and audio input for', app);
}

function install() {
  const staging = mkdtempSync('/Applications/.sayit-');
  const candidate = join(staging, name);
  let keepBackup = false;
  try {
    run('ditto', bundle, candidate);
    verify(candidate);
    if (existsSync(installed)) {
      // A valid signature from a different team can still lose existing privacy grants.
      const requirement = join(staging, 'installed.req');
      run('codesign', '-d', '-r', requirement, installed);
      const rule = readFileSync(requirement, 'utf8').match(/^designated => (.+)$/m)?.[1];
      if (!rule) throw new Error('The installed app has no explicit signing requirement. See the README for migration from ad hoc signing.');
      try {
        run('codesign', '--verify', '-R=' + rule, candidate);
      } catch {
        throw new Error('Signing identity changed. Refusing to replace the installed app and lose privacy grants.');
      }
    }
    keepBackup = true;
    try {
      run('swift', 'release/install-mac.swift', candidate, installed, identifier);
    } catch (error) {
      // The helper exits with 2 only if it stopped before replacing anything.
      if (error.status === 2) keepBackup = false;
      throw error;
    }
    verify(installed);
    keepBackup = false;
  } finally {
    if (keepBackup) console.error('Retained staging directory:', staging);
    else rmSync(staging, { recursive: true, force: true });
  }
}

function main() {
  if (process.platform !== 'darwin') throw new Error('This target requires macOS');
  if (action === 'verify') return verify(installed);
  if (action === 'install') return install();
  if (action !== 'release') throw new Error('Expected release, install or verify');
  const signer = identity();
  env.CARGO_TARGET_DIR = target;
  rmSync(bundle, { recursive: true, force: true });
  run('npm', 'run', 'bundle', '--', '--bundles', 'app', '--no-sign', '--', '--locked');
  run('codesign', '--force', '--sign', signer, '--options', 'runtime', '--timestamp=none',
    '--entitlements', 'desktop/Entitlements.plist', bundle);
  verify(bundle);
  if (read('plutil', '-extract', 'CFBundleShortVersionString', 'raw', join(bundle, 'Contents/Info.plist')) !== version)
    throw new Error('Unexpected bundle version');
}

try { main(); } catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
