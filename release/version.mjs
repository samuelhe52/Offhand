import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const cargo = 'Cargo.toml';
const flutter = 'app/pubspec.yaml';
const workspaceVersion = /^version = "([^"]+)"$/m;
const appVersion = /^version: (.+)$/m;

function parts(version) {
  if (!/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version)) {
    throw new Error('Expected VERSION=X.Y.Z without a v prefix');
  }
  const numbers = version.split('.').map(Number);
  // Windows FILEVERSION components are unsigned 16-bit integers.
  if (numbers.some(n => n > 65535)) throw new Error('Version exceeds the Windows file version limit');
  return numbers;
}

export function currentVersion() {
  const version = readFileSync(cargo, 'utf8').match(workspaceVersion)?.[1];
  parts(version);
  if (readFileSync(flutter, 'utf8').match(appVersion)?.[1] !== version) {
    throw new Error('Rust and Flutter versions disagree');
  }
  return version;
}

export function requireNewer(next, previous) {
  const old = parts(previous);
  const change = parts(next).map((n, i) => n - old[i]).find(n => n !== 0);
  if (!(change > 0)) throw new Error(`Version must be newer than ${previous}`);
}

function bump(next) {
  const previous = currentVersion();
  requireNewer(next, previous);
  const rust = readFileSync(cargo, 'utf8');
  const dart = readFileSync(flutter, 'utf8');
  writeFileSync(cargo, rust.replace(workspaceVersion, `version = "${next}"`));
  try {
    writeFileSync(flutter, dart.replace(appVersion, `version: ${next}`));
    // Only update workspace packages, never refresh third-party dependencies.
    execFileSync('cargo', ['update', '--workspace', '--offline'], { stdio: 'inherit' });
  } catch (error) {
    writeFileSync(cargo, rust);
    writeFileSync(flutter, dart);
    throw error;
  }
  console.log(`Offhand ${previous} → ${next}`);
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { bump(process.env.VERSION); } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
