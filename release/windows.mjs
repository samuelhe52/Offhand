import { execFileSync } from 'node:child_process';
import { closeSync, existsSync, openSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

export function requirePushCI(run, commit) {
  if (run?.head_sha !== commit || run.head_branch !== 'main' || run.event !== 'push' ||
      run.conclusion !== 'success') {
    throw new Error(`Need successful push CI on main for ${commit}`);
  }
}

export function windowsRun(folder, dispatch) {
  const record = join(folder, 'windows-run');
  const resume = existsSync(record);
  if (!resume && existsSync(join(folder, 'SHA256SUMS'))) {
    throw new Error(`Missing ${record} for prepared release`);
  }
  const id = resume ? Number(readFileSync(record, 'utf8')) : dispatch();
  if (!Number.isSafeInteger(id) || id <= 0) throw new Error(`Invalid Windows run ID for ${folder}`);
  if (!resume) writeFileSync(record, String(id), { flag: 'wx' });
  return id;
}

export function windowsArtifact(run, artifacts, commit) {
  if (run.path !== '.github/workflows/windows.yml' || run.head_branch !== 'main' ||
      run.event !== 'workflow_dispatch' || run.conclusion !== 'success') {
    throw new Error(`Need a successful Windows release build on main for ${commit}`);
  }
  // Dispatch records the tip of main. The workflow names the ZIP after the
  // revision it actually checked out, which can be an earlier commit.
  const artifact = artifacts.find(a => a.name === `Offhand-Windows-${commit}`);
  if (!artifact || artifact.expired || artifact.workflow_run?.id !== run.id ||
      artifact.workflow_run.head_sha !== run.head_sha || !/^sha256:[a-f0-9]{64}$/.test(artifact.digest)) {
    throw new Error(`Missing or invalid Windows artifact for run ${run.id}`);
  }
  return artifact;
}

export function sha256(file) {
  return execFileSync('shasum', ['-a', '256', file], { encoding: 'utf8' }).split(' ')[0];
}

// Actions already serves the smoke-tested directory as a ZIP. Preserve its digest.
export function downloadWindows(repository, artifact, file) {
  const fd = openSync(file, 'w');
  try {
    execFileSync('gh', ['api', `repos/${repository}/actions/artifacts/${artifact.id}/zip`],
      { stdio: ['ignore', fd, 'inherit'] });
  } finally {
    closeSync(fd);
  }
  if (`sha256:${sha256(file)}` !== artifact.digest) throw new Error('Windows ZIP digest mismatch');
  const entries = new Set(execFileSync('unzip', ['-Z1', file], { encoding: 'utf8' }).split('\n'));
  for (const path of ['Offhand.exe', 'flutter_windows.dll', 'offhand_bridge.dll', 'transcribe.dll',
    'data/app.so', 'data/icudtl.dat', 'data/flutter_assets/assets/icon.png']) {
    if (!entries.has(path)) throw new Error(`Windows ZIP is missing ${path}`);
  }
}
