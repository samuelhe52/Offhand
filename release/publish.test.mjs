import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { checkReleases, missingAssets } from './publish.mjs';
import { requireNewer } from './version.mjs';
import { windowsArtifact } from './windows.mjs';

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

test('a green PR, another commit, or an expired Windows artifact cannot supply a release', () => {
  const run = { id: 5, head_sha: 'abc', head_branch: 'main', event: 'push', conclusion: 'success' };
  const file = { name: 'Offhand for Windows (untested)', workflow_run: run, digest: `sha256:${'a'.repeat(64)}` };
  assert.equal(windowsArtifact(run, [{ name: 'Screenshots' }, file], 'abc'), file);
  for (const change of [{ event: 'pull_request' }, { head_sha: 'def' }, { conclusion: 'failure' }]) {
    assert.throws(() => windowsArtifact({ ...run, ...change }, [file], 'abc'), /successful push/);
  }
  for (const change of [{ expired: true }, { digest: null }, { workflow_run: { ...run, id: 6 } }]) {
    assert.throws(() => windowsArtifact(run, [{ ...file, ...change }], 'abc'), /Windows artifact/);
  }
});
