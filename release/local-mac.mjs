import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { verifyMacDistribution } from './packaging.mjs';
import { currentVersion } from './version.mjs';

const action = process.argv[2];
const identifier = 'io.github.samuelhe52.offhand';
const name = 'Offhand.app';
const installed = join('/Applications', name);
const bundle = join('app/build/macos/Build/Products/Release', name);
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
  const [, hash, label] = matches[0];
  return { hash, label };
}

function verify(app) {
  verifyMacDistribution(app, env);
  run('codesign', '--verify', '-R=identifier "' + identifier + '"', app);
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

// macOS ties permissions to the certificate, so an ad hoc signature would lose
// them with every build.
function release(signer, timestamp) {
  rmSync(bundle, { recursive: true, force: true });
  run('make', 'app');
  const sign = (path, ...options) => run('codesign', '--force', '--sign', signer.hash,
    '--options', 'runtime', timestamp, ...options, path);
  const frameworks = join(bundle, 'Contents/Frameworks');
  for (const framework of readdirSync(frameworks)) sign(join(frameworks, framework));
  sign(bundle, '--entitlements', 'app/macos/Runner/Release.entitlements');
  verify(bundle);
}

function distribute(output = '.local/dist') {
  const profile = process.env.NOTARY_PROFILE;
  if (!profile) throw new Error('Set NOTARY_PROFILE to a notarytool Keychain profile');
  read('create-dmg', '--help');
  const version = currentVersion();
  const signer = identity();
  release(signer, '--timestamp');
  const built = read('plutil', '-extract', 'CFBundleShortVersionString', 'raw', '-o', '-',
    join(bundle, 'Contents/Info.plist'));
  if (built !== version) throw new Error(`Built ${built}, expected ${version}`);

  mkdirSync(output, { recursive: true });
  const staging = mkdtempSync(join(output, '.dmg-'));
  const zip = join(staging, 'Offhand.zip');
  const image = join(staging, 'Offhand.dmg');
  const final = join(output, `Offhand-${version}-macos-arm64.dmg`);
  function notarize(submission, target) {
    run('xcrun', 'notarytool', 'submit', submission, '--keychain-profile', profile, '--wait');
    run('xcrun', 'stapler', 'staple', target);
    run('xcrun', 'stapler', 'validate', target);
  }
  try {
    run('ditto', '-c', '-k', '--keepParent', bundle, zip);
    notarize(zip, bundle);
    verify(bundle);
    run('spctl', '--assess', '--type', 'execute', '--verbose=2', bundle);

    run('create-dmg', bundle, staging, '--no-version-in-filename', `--identity=${signer.label}`);
    run('codesign', '--verify', '--strict', image);
    notarize(image, image);
    run('spctl', '--assess', '--type', 'open', '--context', 'context:primary-signature', '--verbose=2', image);
    renameSync(image, final);
    console.log('Verified', final);
  } finally {
    rmSync(staging, { recursive: true, force: true });
  }
}

function main() {
  if (process.platform !== 'darwin') throw new Error('This target requires macOS');
  if (action === 'verify') return verify(installed);
  if (action === 'install') return install();
  if (action === 'release') return release(identity(), '--timestamp=none');
  if (action === 'dist') return distribute(process.argv[3]);
  throw new Error('Expected release, install, verify or dist');
}

try { main(); } catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
