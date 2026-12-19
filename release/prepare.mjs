import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { assetName, checkPackage, combine, nativeName, publicKey, releaseInfo, writeManifest } from './manifest.mjs';
import { macSigningIdentity, packageVersion, verifyMacDistribution } from './packaging.mjs';

const root = process.cwd();
const desktop = join(root, 'desktop');
const cli = join(root, 'node_modules', '@tauri-apps', 'cli', 'tauri.js');
const { version } = JSON.parse(readFileSync(join(desktop, 'tauri.conf.json'), 'utf8'));
const [command, tag, ...dirs] = process.argv.slice(2);
const pubkey = process.env.SAYIT_UPDATE_PUBLIC_KEY?.trim();
const privateKey = process.env.TAURI_SIGNING_PRIVATE_KEY;
const password = process.env.TAURI_SIGNING_PRIVATE_KEY_PASSWORD ?? '';
// Never pass updater secrets to frontend scripts, Cargo or git. Preparing local
// packages must not trigger Apple notarization, even on a configured CI host.
const env = Object.fromEntries(Object.entries(process.env).filter(([key]) =>
  !/^(TAURI_(SIGNING_)?PRIVATE_KEY|APPLE_)/i.test(key)));

function assertSource(info) {
  const git = (...args) => execFileSync('git', args, { encoding: 'utf8', env }).trim();
  if (git('rev-parse', 'HEAD') !== info.revision || git('rev-parse', '--verify', `refs/tags/${tag}^{commit}`) !== info.revision
      || git('status', '--porcelain')) {
    throw new Error('Release requires a clean checkout of SAYIT_SOURCE_REVISION at the specified tag');
  }
}

async function build(info, output) {
  if (!privateKey?.trim()) throw new Error('Set TAURI_SIGNING_PRIVATE_KEY to the private key or its absolute path');
  const publisher = publicKey(pubkey);
  const rust = execFileSync('rustc', ['-vV'], { cwd: desktop, encoding: 'utf8', env });
  const arch = rust.match(/^host: (\w+)-/m)?.[1];
  const mac = process.platform === 'darwin';
  const signingIdentity = mac ? macSigningIdentity(info.debug, process.env.APPLE_SIGNING_IDENTITY) : undefined;
  const platform = `${process.platform === 'win32' ? 'windows' : process.platform}-${arch}`;
  const original = nativeName(info, platform);
  // Keep Cargo's intermediate cache, but never search a previous build's
  // bundle directory for this run's installer or signature.
  const target = join(output, 'target');
  mkdirSync(target);
  const config = join(target, 'updater.json');
  writeFileSync(config, JSON.stringify({
    bundle: { createUpdaterArtifacts: true, ...(mac ? { macOS: { signingIdentity } } : {}) },
    plugins: { updater: { pubkey, requireSignedVersion: true } },
  }));
  const buildEnv = { ...env, CARGO_TARGET_DIR: target, CARGO_BUILD_BUILD_DIR: join(root, 'target'), SAYIT_UPDATE_PUBLIC_KEY: pubkey };
  const options = ['--ci', '--config', config];
  if (info.debug) options.push('--debug');
  execFileSync(process.execPath, [cli, 'build', ...options, '--no-bundle', '--', '--locked'], {
    cwd: desktop, env: buildEnv, stdio: 'inherit',
  });
  const signingEnv = { ...buildEnv, TAURI_SIGNING_PRIVATE_KEY: privateKey, TAURI_SIGNING_PRIVATE_KEY_PASSWORD: password };
  execFileSync(process.execPath, [cli, 'bundle', ...options, '--bundles', mac ? 'app' : 'nsis'], {
    cwd: desktop, env: signingEnv, stdio: 'inherit',
  });
  const dir = join(target, info.debug ? 'debug' : 'release', 'bundle', mac ? 'macos' : 'nsis');
  if (mac && !info.debug) verifyMacDistribution(join(dir, 'SayIt Local.app'), env);
  for (const suffix of ['', '.sig']) {
    renameSync(join(dir, original + suffix), join(output, assetName(info, platform) + suffix));
  }
  rmSync(target, { recursive: true });
  return checkPackage(info, platform, output, publisher);
}

async function prepare() {
  if (!pubkey) throw new Error('Set SAYIT_UPDATE_PUBLIC_KEY to the contents of the fork .pub file');
  if (command !== 'merge' && (command !== 'build' || dirs.length)) throw new Error('Use build <tag|--debug> or merge <tag|--debug> <directories...>');
  if (command === 'build') {
    const metadata = execFileSync('cargo', ['metadata', '--no-deps', '--format-version', '1', '--locked', '--offline'], {
      cwd: desktop, env, encoding: 'utf8',
    });
    packageVersion(version, JSON.parse(metadata).packages);
  }
  const info = releaseInfo(version, tag, process.env.SAYIT_SOURCE_REVISION);
  if (!info.debug) assertSource(info);
  mkdirSync('.local', { recursive: true });
  const output = mkdtempSync(join(root, '.local', `${info.debug ? 'debug' : tag}-${command}-`));
  try {
    const data = command === 'build'
      ? await build(info, output)
      : await combine(info, pubkey, dirs, output, process.env.SAYIT_RELEASE_NOTES_FILE);
    if (!info.debug && command === 'build') assertSource(info);
    writeManifest(output, data, command);
    console.log(`Verified ${Object.keys(data.platforms).join(', ')}. Local files only: ${output}`);
  } catch (error) {
    rmSync(output, { recursive: true, force: true });
    throw error;
  }
}

prepare().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
