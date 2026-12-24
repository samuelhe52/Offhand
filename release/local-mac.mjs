import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { verifyMacDistribution } from './packaging.mjs';

const action = process.argv[2];
const { productName, identifier } = JSON.parse(readFileSync('desktop/tauri.conf.json'));
const name = productName + '.app';
const installed = join('/Applications', name);
const target = resolve('target');
const bundle = join(target, 'release/bundle/macos', name);
const env = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
  !/^APPLE_/i.test(key)));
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

function verify(app, id = identifier) {
  verifyMacDistribution(app, env);
  run('codesign', '--verify', '-R=identifier "' + id + '"', app);
  console.log('Verified Developer ID, bundle identity, audio input and Apple Events for', app);
}

function install() {
  const staging = mkdtempSync('/Applications/.offhand-');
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
      if (!rule) throw new Error('The installed app was not signed with a certificate. Quit it, move it out of /Applications, install again and grant the permissions once more.');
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

// The Flutter app. macOS ties its permissions to the certificate, so an ad hoc
// signature would lose them with every build.
function signNext() {
  const app = 'app/build/macos/Build/Products/Release/Offhand Next.app';
  const signer = identity();
  const sign = (path, ...options) => run('codesign', '--force', '--sign', signer,
    '--options', 'runtime', '--timestamp=none', ...options, path);
  const frameworks = join(app, 'Contents/Frameworks');
  for (const name of readdirSync(frameworks)) sign(join(frameworks, name));
  sign(app, '--entitlements', 'app/macos/Runner/Release.entitlements');
  verify(app, identifier + '.next');
}

function main() {
  if (process.platform !== 'darwin') throw new Error('This target requires macOS');
  if (action === 'sign-next') return signNext();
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
}

try { main(); } catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
