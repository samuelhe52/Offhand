import { execFileSync } from 'node:child_process';
import { closeSync, openSync } from 'node:fs';

export function windowsArtifact(run, artifacts, commit) {
  if (run?.head_sha !== commit || run.head_branch !== 'main' || run.event !== 'push' ||
      run.conclusion !== 'success') {
    throw new Error(`Need successful push CI on main for ${commit}`);
  }
  const artifact = artifacts.find(a => a.name === 'Offhand for Windows (untested)');
  if (!artifact || artifact.expired || artifact.workflow_run.id !== run.id ||
      artifact.workflow_run.head_sha !== commit || !/^sha256:[a-f0-9]{64}$/.test(artifact.digest)) {
    throw new Error(`Missing or invalid Windows artifact for CI run ${run.id}`);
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
