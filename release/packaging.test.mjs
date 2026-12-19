import { strict as assert } from 'node:assert';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import * as policy from './packaging.mjs';

test('a stale desktop crate cannot be packaged as a new Tauri version', () => {
  const packages = [{ name: 'sayit-input', version: '0.3.1' }, { name: 'sayit-desktop', version: '0.3.0' }];
  assert.throws(() => policy.packageVersion('0.3.1', packages), /desktop\/Cargo.toml/);
  assert.equal(policy.packageVersion('0.3.0', packages), '0.3.0');
});

test('tagged Mac builds require a signing identity; debug ignores configured credentials', () => {
  for (const invalid of [undefined, '', '   ', '-', ' - ']) {
    assert.throws(() => policy.macSigningIdentity(false, invalid), /APPLE_SIGNING_IDENTITY/);
  }
  assert.equal(policy.macSigningIdentity(true, 'Developer ID Application: Example'), '-');
});

test('an intact ad hoc signature fails the Developer ID requirement', { skip: process.platform !== 'darwin' }, t => {
  mkdirSync('.local', { recursive: true });
  const root = mkdtempSync(join(process.cwd(), '.local', 'adhoc-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const path = join(root, 'test-executable');
  copyFileSync('/usr/bin/true', path);
  execFileSync('/usr/bin/codesign', ['--force', '-s', '-', '--identifier', 'io.github.samuelhe52.sayit', path], { stdio: 'pipe' });
  execFileSync('/usr/bin/codesign', ['--verify', '--strict', path]);
  assert.throws(() => policy.verifyMacDistribution(path), error => error.status === 3);
});
