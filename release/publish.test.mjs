import { strict as assert } from 'node:assert';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { checkReleases, missingAssets } from './publish.mjs';
import { requireNewer } from './version.mjs';
import { requirePushCI, windowsArtifact, windowsRun } from './windows.mjs';

test('compares version components numerically and rejects invalid Windows versions', () => {
  requireNewer('1.10.0', '1.9.9');
  for (const version of ['1.9.9', '1.9.8', '1.09.10', 'v2.0.0', '2.0', '2.0.65536', '2.0.0-beta']) {
    assert.throws(() => requireNewer(version, '1.9.9'), /Version|VERSION/);
  }
});

test('only a stable draft for this exact commit can be resumed', () => {
  const draft = { tag_name: 'v1.0.0', draft: true, target_commitish: 'abc' };
  const check = releases => checkReleases(releases, '1.0.0', 'abc');
  assert.equal(check([draft, { tag_name: 'v0.9.0' }]), draft);
  for (const change of [{ draft: false }, { prerelease: true }]) {
    assert.throws(() => check([{ ...draft, ...change }]), /Conflicting/);
  }
  assert.throws(() => check([{ ...draft, target_commitish: 'def' }]), /draft: v1.0.0 is for def/);
  assert.throws(() => check([draft, draft]), /Conflicting/);
  assert.throws(() => check([{ tag_name: 'v1.0.1' }]), /newer/);
});

test('resume skips matching uploads but never overwrites or ignores a conflicting file', () => {
  const hashes = new Map([['app.dmg', 'aa'], ['app.zip', 'bb'], ['SHA256SUMS', 'cc']]);
  const uploaded = { name: 'app.dmg', state: 'uploaded', digest: 'sha256:aa' };
  assert.deepEqual(missingAssets([uploaded], hashes), ['app.zip', 'SHA256SUMS']);
  for (const change of [{ name: 'other' }, { state: 'starter' }, { digest: 'sha256:bb' }]) {
    assert.throws(() => missingAssets([{ ...uploaded, ...change }], hashes), /draft asset/);
  }
});

test('a release still needs successful push CI for the exact commit', () => {
  const run = { head_sha: 'abc', head_branch: 'main', event: 'push', conclusion: 'success' };
  requirePushCI(run, 'abc');
  for (const change of [{ event: 'pull_request' }, { event: 'workflow_dispatch' }, { head_branch: 'dev' },
    { head_sha: 'def' }, { conclusion: 'failure' }]) {
    assert.throws(() => requirePushCI({ ...run, ...change }, 'abc'), /successful push/);
  }
  assert.throws(() => requirePushCI(undefined, 'abc'), /successful push/);
});

test('a retry reuses the original run and cannot replace a prepared Windows build', t => {
  const folder = mkdtempSync(join(tmpdir(), 'offhand-release-'));
  t.after(() => rmSync(folder, { recursive: true, force: true }));
  const unexpected = () => assert.fail('dispatched a second build');
  windowsRun(folder, () => 51809541144);
  assert.equal(windowsRun(folder, unexpected), 51809541144);
  writeFileSync(join(folder, 'SHA256SUMS'), 'prepared');
  assert.equal(windowsRun(folder, unexpected), 51809541144);
  rmSync(join(folder, 'windows-run'));
  assert.throws(() => windowsRun(folder, unexpected), /Missing/);
});

test('a Windows dispatch after main moves must still supply the approved revision', () => {
  const run = { id: 5, path: '.github/workflows/windows.yml', head_sha: 'new-tip',
    head_branch: 'main', event: 'workflow_dispatch', conclusion: 'success' };
  const file = { name: 'Offhand-Windows-abc', workflow_run: run, digest: `sha256:${'a'.repeat(64)}` };
  assert.equal(windowsArtifact(run, [file], 'abc'), file);
  for (const change of [{ event: 'push' }, { head_branch: 'other' }, { path: '.github/workflows/ci.yml' },
    { conclusion: 'failure' }]) {
    assert.throws(() => windowsArtifact({ ...run, ...change }, [file], 'abc'), /successful Windows/);
  }
  for (const change of [{ name: 'Offhand-Windows-new-tip' }, { expired: true }, { digest: null },
    { workflow_run: { ...run, id: 6 } }, { workflow_run: { ...run, head_sha: 'abc' } }]) {
    assert.throws(() => windowsArtifact(run, [{ ...file, ...change }], 'abc'), /Windows artifact/);
  }
});
