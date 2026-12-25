import { strict as assert } from 'node:assert';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { collectLicenses, licenses } from './licenses.mjs';
import * as policy from './packaging.mjs';

test('an intact ad hoc signature fails the Developer ID requirement', { skip: process.platform !== 'darwin' }, t => {
  mkdirSync('.local', { recursive: true });
  const root = mkdtempSync(join(process.cwd(), '.local', 'adhoc-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const path = join(root, 'test-executable');
  copyFileSync('/usr/bin/true', path);
  execFileSync('/usr/bin/codesign', ['--force', '-s', '-', '--identifier', 'io.github.samuelhe52.offhand', path], { stdio: 'pipe' });
  execFileSync('/usr/bin/codesign', ['--verify', '--strict', path]);
  assert.throws(() => policy.verifyMacDistribution(path), error => error.status === 3);
});

test('the app ships the licenses of the Rust and C++ code it is built with', () => {
  assert.ok(readFileSync(licenses, 'utf8') === collectLicenses(), 'Run make licenses');
});

// Backups and problem reports name the core's version, About shows the app's.
test('the app and its core have the same version', () => {
  const version = (file, pattern) => readFileSync(file, 'utf8').match(pattern)[1];
  assert.equal(version('app/pubspec.yaml', /^version: (.+)$/m), version('Cargo.toml', /^version = "(.+)"$/m));
});
