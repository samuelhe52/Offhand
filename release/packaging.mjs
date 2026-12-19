import { execFileSync } from 'node:child_process';

export function packageVersion(tauriVersion, packages) {
  const version = packages.find(pkg => pkg.name === 'sayit-desktop')?.version;
  if (version !== tauriVersion) {
    throw new Error(`desktop/Cargo.toml version ${version} must match desktop/tauri.conf.json version ${tauriVersion}`);
  }
  return version;
}

export function macSigningIdentity(debug, value) {
  if (debug) return '-';
  const identity = value?.trim();
  if (!identity || identity === '-') {
    throw new Error('Set APPLE_SIGNING_IDENTITY to a Developer ID Application identity for tagged builds');
  }
  return identity;
}

export function verifyMacDistribution(bundle, env) {
  // Require Apple's Developer ID intermediate and the Application leaf extension,
  // not merely a valid signature or a display name supplied by the caller.
  const requirement = 'anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists'
    + ' and certificate leaf[field.1.2.840.113635.100.6.1.13] exists';
  execFileSync('/usr/bin/codesign', ['--verify', '--deep', '--strict', `-R=${requirement}`, bundle], { env, stdio: 'pipe' });
}
