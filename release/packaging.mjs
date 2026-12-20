import { execFileSync } from 'node:child_process';
import { join } from 'node:path';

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
  const entitlements = execFileSync('/usr/bin/codesign', ['-d', '--entitlements', '-', '--xml', bundle], { env, stdio: 'pipe' });
  const permissions = JSON.parse(execFileSync('/usr/bin/plutil', ['-convert', 'json', '-o', '-', '-'],
    { env, input: entitlements, encoding: 'utf8' }));
  if (permissions['com.apple.security.device.audio-input'] !== true) throw new Error('Missing microphone entitlement');
  if (permissions['com.apple.security.automation.apple-events'] !== true) throw new Error('Missing Apple Events entitlement');
  const usage = execFileSync('/usr/bin/plutil', ['-extract', 'NSAppleEventsUsageDescription', 'raw',
    '-expect', 'string', join(bundle, 'Contents/Info.plist')], { env, encoding: 'utf8' });
  if (!usage.trim()) throw new Error('Missing Apple Events usage description');
}
