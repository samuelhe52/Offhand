import { strict as assert } from 'node:assert';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

// Compile only the preinstall hook, with no installer payload or system changes.
test('Windows blocks a legacy destination without blocking fork upgrades', { skip: process.platform !== 'win32' }, t => {
  mkdirSync('.local', { recursive: true });
  const dir = mkdtempSync(join(process.cwd(), '.local', 'installer-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const config = JSON.parse(readFileSync('desktop/tauri.windows.conf.json', 'utf8'));
  const hook = join(process.cwd(), 'desktop', config.bundle.windows.nsis.installerHooks);
  writeFileSync(join(dir, 'probe.nsi'), `
Unicode true
Name "Destination guard"
OutFile "probe.exe"
RequestExecutionLevel user
SilentInstall silent
!include "${hook}"
!define MAINBINARYNAME "sayit-desktop"
Section
  !insertmacro NSIS_HOOK_PREINSTALL
  SetErrorLevel 0
SectionEnd
`);
  execFileSync('makensis', ['/INPUTCHARSET', 'UTF8', 'probe.nsi'], { cwd: dir });
  function check(files, expected) {
    const destination = mkdtempSync(join(dir, 'custom path '));
    for (const name of files) writeFileSync(join(destination, name), 'marker');
    const result = spawnSync(join(dir, 'probe.exe'), [`/D=${destination}`], { cwd: dir, windowsVerbatimArguments: true });
    assert.equal(result.status, expected, result.error?.message ?? files.join(', '));
  }
  check([], 0);
  check(['sayit-desktop.exe', 'uninstall.exe'], 0);
  check(['SayIt.exe', 'uninstall.exe'], 2);
  check(['sayit.exe'], 2);
  check(['uninstall.exe'], 2);
});
