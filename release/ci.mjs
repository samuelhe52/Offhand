import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

// The Windows desktop tests exercise the Rust panel protocol as well as the runner.
const panel = /^crates\/app\/src\/(app|commands|delivery|pipeline|policy|preferences|recorder|shell|view)(\/|\.rs$)/;
const shared = /^crates\/(app|input|keys|platform|routes|speech)\/src\/.+\.rs$/;
const widgets = /^app\/(lib\/(backup|customize|engines|pages|records|reports|shell)|test)\/.+\.dart$/;
const windowsTest = 'test/windows_test.dart';

export function scope(paths) {
  const full = { mac: 'full', windows: 'full' };
  if (!paths.length) return full;
  let mac, windows;
  for (const path of paths) {
    if (path.endsWith('.md')) continue;
    if (path.startsWith('app/macos/') || /^crates\/keys\/src\/macos(_focus)?\.rs$/.test(path) ||
        /^crates\/platform\/native\/(macos|input)\.m$/.test(path)) {
      mac = 'full';
    } else if (path.startsWith('app/windows/') || path === 'crates/keys/src/windows.rs' ||
        path === 'crates/platform/native/windows.cpp') {
      windows = 'full';
    } else if (widgets.test(path)) {
      // The Mac suite includes the Windows variant. Only its test and the
      // platform-specific font setup need a second run on a Windows host.
      mac ??= 'widgets';
      if (path === `app/${windowsTest}` || path === 'app/test/flutter_test_config.dart') {
        windows ??= 'widgets';
      }
    } else if (shared.test(path) && !panel.test(path)) {
      mac = 'full';
      if (windows !== 'full') windows = 'build';
    } else {
      // Includes the bridge, panel state, dependencies, build scripts and new areas.
      return full;
    }
  }
  return { mac, windows };
}

export function changedPaths(base, cwd = '.') {
  if (!/^[a-f0-9]{40}$/.test(base) || base === '0'.repeat(40)) return [];
  // Treat a rename as a deletion and an addition, even across platforms.
  const diff = spawnSync('git', ['diff', '--name-only', '--no-renames', '-z', base, 'HEAD', '--'],
    { cwd, encoding: 'utf8' });
  if (diff.status !== 0) {
    console.warn('Cannot compare revisions; running all checks.');
    return [];
  }
  return diff.stdout.split('\0').filter(Boolean);
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { mac, windows } = scope(changedPaths(process.env.BASE));
  const jobs = [];
  if (mac) jobs.push({ name: 'macOS', os: 'macos-latest', level: mac, tests: 'test' });
  if (windows) jobs.push({ name: 'Windows', os: 'windows-latest', level: windows, tests: windowsTest });
  console.log(`matrix=${JSON.stringify(jobs)}`);
}
