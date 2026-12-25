import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { currentVersion, requireNewer } from './version.mjs';
import { downloadWindows, requirePushCI, sha256, windowsArtifact, windowsRun } from './windows.mjs';

const repository = 'samuelhe52/Offhand';
const read = (command, ...args) => execFileSync(command, args, { encoding: 'utf8' }).trim();
const api = (path, ...args) => JSON.parse(read('gh', 'api', `repos/${repository}/${path}`, ...args));
const release = (...args) => execFileSync('gh', ['release', ...args, '--repo', repository], { stdio: 'inherit' });

export function checkReleases(releases, version, commit) {
  const tag = `v${version}`;
  const matches = releases.filter(r => r.tag_name === tag);
  const [draft] = matches;
  if (matches.length > 1 || (draft && (!draft.draft || draft.prerelease))) {
    throw new Error(`Conflicting release for ${tag}`);
  }
  if (draft && draft.target_commitish !== commit) {
    throw new Error(`Conflicting draft: ${tag} is for ${draft.target_commitish}. Continue from that commit or delete the draft`);
  }
  for (const r of releases) {
    if (!r.draft && !r.prerelease && /^v\d+\.\d+\.\d+$/.test(r.tag_name)) {
      requireNewer(version, r.tag_name.slice(1));
    }
  }
  return draft;
}

function preflight(version, commit) {
  if (read('git', 'status', '--porcelain') || read('git', 'rev-parse', 'HEAD') !== commit) {
    throw new Error(`Release from a clean checkout of ${commit}`);
  }
  // Other work may land on main during CI and notarization.
  read('git', 'fetch', '--quiet', 'origin', 'main');
  if (read('git', 'rev-list', '--count', 'origin/main..HEAD') !== '0') {
    throw new Error(`${commit} is not on main at GitHub`);
  }
  const tag = `v${version}`;
  if (read('git', 'tag', '--list', tag) ||
      api(`git/matching-refs/tags/${tag}`).some(r => r.ref === `refs/tags/${tag}`)) {
    throw new Error(`Tag ${tag} already exists`);
  }
  const [run] = api(`actions/workflows/ci.yml/runs?branch=main&event=push&head_sha=${commit}&per_page=1`).workflow_runs;
  requirePushCI(run, commit);
  return checkReleases(api('releases?per_page=100', '--paginate', '--slurp').flat(), version, commit);
}

function startWindowsBuild(commit) {
  const { workflow_run_id: id, html_url } = api('actions/workflows/windows.yml/dispatches',
    '-H', 'X-GitHub-Api-Version: 2026-03-10', '-f', 'ref=main', '-f', `inputs[commit]=${commit}`);
  console.log(`Windows release build: ${html_url}`);
  return id;
}

function windowsBuild(id, commit) {
  const run = api(`actions/runs/${id}`);
  const { artifacts } = api(`actions/runs/${id}/artifacts`);
  return windowsArtifact(run, artifacts, commit);
}

function prepare(folder, version, commit, id) {
  const mac = `Offhand-${version}-macos-arm64.dmg`;
  const windows = `Offhand-${version}-windows-x64.zip`;
  const manifest = join(folder, 'SHA256SUMS');
  // A retry must reuse the exact notarized bytes, not sign a second build.
  const resume = existsSync(manifest);
  if (!resume) {
    // Notarize locally while the Windows runner builds the same revision.
    execFileSync(process.execPath, ['release/local-mac.mjs', 'dist', folder], { stdio: 'inherit' });
    execFileSync('gh', ['run', 'watch', String(id), '--repo', repository, '--exit-status', '--compact'],
      { stdio: 'inherit' });
  }
  const artifact = windowsBuild(id, commit);
  if (!resume) downloadWindows(repository, artifact, join(folder, windows));
  const hashes = new Map([[mac, sha256(join(folder, mac))], [windows, artifact.digest.slice(7)]]);
  const sums = Array.from(hashes, ([name, digest]) => `${digest}  ${name}\n`).join('');
  if (resume) {
    if (readFileSync(manifest, 'utf8') !== sums || sha256(join(folder, windows)) !== hashes.get(windows)) {
      throw new Error(`Release files changed in ${folder}; inspect before retrying`);
    }
  } else {
    writeFileSync(manifest, sums);
  }
  hashes.set('SHA256SUMS', sha256(manifest));
  return { hashes, digest: artifact.digest };
}

export function missingAssets(assets, hashes) {
  const missing = new Set(hashes.keys());
  for (const asset of assets) {
    if (!missing.delete(asset.name) || asset.state !== 'uploaded' || asset.digest !== `sha256:${hashes.get(asset.name)}`) {
      throw new Error(`Unexpected or mismatched draft asset: ${asset.name}`);
    }
  }
  return [...missing];
}

function main() {
  const version = currentVersion();
  const tag = `v${version}`;
  const commit = read('git', 'rev-parse', 'HEAD');
  const { NOTES: notes, DRY_RUN: dryRun } = process.env;
  if (dryRun && dryRun !== '1') throw new Error('Use DRY_RUN=1 or omit it');
  if (notes && !readFileSync(notes, 'utf8').trim()) throw new Error('Empty release notes');
  const existing = preflight(version, commit);
  const folder = join('.local/releases', commit);
  if (existing && !existsSync(join(folder, 'SHA256SUMS'))) {
    throw new Error(`Resume the draft from the original release files in ${folder}`);
  }
  mkdirSync(folder, { recursive: true });
  const id = windowsRun(folder, () => startWindowsBuild(commit));
  const { hashes, digest } = prepare(folder, version, commit, id);
  console.log(`Prepared ${tag} from ${commit} in ${folder}`);

  // Notarization can take long enough for the checkout, releases or CI run to change.
  let draft = preflight(version, commit);
  if (windowsBuild(id, commit).digest !== digest) throw new Error('The Windows build changed');
  if (dryRun) return;
  if (!draft) {
    release('create', tag, '--draft', '--target', commit, '--title', `Offhand ${version}`,
      ...(notes ? ['--notes-file', notes] : ['--generate-notes']));
    draft = preflight(version, commit);
  }
  if (!draft) throw new Error(`No draft found for ${tag}`);
  const missing = missingAssets(draft.assets, hashes);
  if (missing.length) release('upload', tag, ...missing.map(name => join(folder, name)));
  const result = api(`releases/${draft.id}`);
  if (!result.draft || result.tag_name !== tag || result.target_commitish !== commit ||
      missingAssets(result.assets, hashes).length) throw new Error('Draft verification failed');
  console.log(`Review the unpublished draft: ${result.html_url}`);
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  try { main(); } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
