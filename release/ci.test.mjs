import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { changedPaths, scope } from './ci.mjs';

const full = { mac: 'full', windows: 'full' };
const page = 'app/lib/pages/home.dart';
const mac = 'app/macos/Runner/Panel/Pill.swift';
const windows = 'app/windows/runner/pill_window.cpp';
const windowsTest = 'app/test/windows_test.dart';
const rust = 'crates/routes/src/writing/prompt.rs';

test('Markdown does not hide code changes or start a desktop job by itself', () => {
  const docs = ['README.md', 'docs-ai/032-ci/000-plan.md'];
  assert.deepEqual(scope(docs), { mac: undefined, windows: undefined });
  assert.deepEqual(scope([...docs, mac]), { mac: 'full', windows: undefined });
  assert.deepEqual(scope(['crates/platform/native/windows.cpp']), { mac: undefined, windows: 'full' });
});

test('ordinary Flutter pages and tests use only the Mac runner', () => {
  assert.deepEqual(scope([page]), { mac: 'widgets', windows: undefined });
  assert.deepEqual(scope(['app/test/flow_test.dart']), { mac: 'widgets', windows: undefined });
  assert.deepEqual(scope([page, mac]), { mac: 'full', windows: undefined });
});

test('the Windows widget test and font setup also run on Windows', () => {
  for (const path of [windowsTest, 'app/test/flutter_test_config.dart']) {
    assert.deepEqual(scope([page, path]), { mac: 'widgets', windows: 'widgets' });
  }
});

test('each platform keeps the strongest requirement regardless of diff order', () => {
  assert.deepEqual(scope([windows, page]), { mac: 'widgets', windows: 'full' });
  assert.deepEqual(scope([rust, page]), { mac: 'full', windows: 'build' });
  for (const paths of [[windowsTest, rust], [rust, windowsTest]]) {
    assert.deepEqual(scope(paths), { mac: 'full', windows: 'build' });
  }
  for (const paths of [[windowsTest, windows], [windows, windowsTest]]) {
    assert.deepEqual(scope(paths), { mac: 'widgets', windows: 'full' });
  }
  assert.deepEqual(scope([rust, windows]), full);
  assert.deepEqual(scope([windows, rust]), full);
  assert.deepEqual(scope([mac, windows]), full);
});

test('panel inputs, dependency changes and unclassified files always get desktop tests', () => {
  for (const path of ['crates/app/src/view.rs', 'crates/app/src/recorder/host.rs',
    'crates/app/src/commands.rs', 'crates/bridge/strings/en.json', 'crates/bridge/src/palette.rs',
    'app/lib/core.dart', 'Cargo.lock', 'crates/routes/Cargo.toml', 'app/pubspec.yaml',
    'app/pubspec.lock', '.github/workflows/ci.yml', 'new-area/source.rs']) {
    assert.deepEqual(scope([page, path]), full, path);
  }
});

test('manual, weekly, empty and missing-base comparisons cannot opt out of checks', () => {
  assert.deepEqual(scope([]), full);
  assert.deepEqual(scope(changedPaths(undefined)), full);
  assert.deepEqual(scope(changedPaths('0'.repeat(40))), full);
});
