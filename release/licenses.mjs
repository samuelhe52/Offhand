import { execFileSync } from 'node:child_process';
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { pathToFileURL } from 'node:url';

// Flutter adds this file to the notices it collects from the Dart packages.
export const licenses = 'app/licenses.txt';
const platforms = ['aarch64-apple-darwin', 'x86_64-pc-windows-msvc'];
const separator = `\n${'-'.repeat(80)}\n`;

// These crates are published without the license of their repository.
const missing = [
  [/^(objc2(-.+)?|block2|dispatch2)$/, 'release/licenses/objc2.txt'],
  [/^dasp_sample$/, 'release/licenses/dasp.txt'],
];

function shippedCrates() {
  const { packages, resolve } = JSON.parse(execFileSync('cargo', ['metadata', '--locked', '--format-version', '1',
    ...platforms.flatMap(platform => ['--filter-platform', platform])],
  { encoding: 'utf8', maxBuffer: 1 << 28, stdio: ['ignore', 'pipe', 'inherit'] }));
  const crates = new Map(packages.map(p => [p.id, p]));
  const nodes = new Map(resolve.nodes.map(n => [n.id, n]));
  const found = new Set([packages.find(p => p.name === 'offhand-bridge').id]);
  // A set also visits what is added to it on the way.
  for (const id of found) {
    for (const dep of nodes.get(id).deps) {
      if (dep.dep_kinds.some(({ kind }) => kind === null)) found.add(dep.pkg);
    }
  }
  return [...found].map(id => crates.get(id)).filter(p => p.source);
}

// Bundled C and C++ libraries keep their licenses in folders of their own.
function licenseFiles({ name, license, manifest_path }) {
  const folder = dirname(manifest_path);
  const files = readdirSync(folder, { recursive: true, withFileTypes: true })
    .filter(f => f.isFile() && /^(un)?licen[cs]e|^copying|^copyright|^notice|^third-party|_licen[cs]e$/i.test(f.name)
      && !/\.(rs|c|h|py|toml)$/i.test(f.name))
    .map(f => join(f.parentPath, f.name));
  if (!files.length) {
    const file = missing.find(([crate]) => crate.test(name))?.[1];
    if (!file) throw new Error(`${name} has no license file. Add its text to release/licenses.`);
    return [file];
  }
  // Where MIT is one of the choices, it is enough.
  const mit = files.filter(f => dirname(f) === folder && /mit/i.test(f.slice(folder.length)));
  const nested = files.filter(f => dirname(f) !== folder);
  return mit.length && /\bMIT\b/.test(license) && !/AND/.test(license) ? [...mit, ...nested] : files;
}

export function collectLicenses() {
  const texts = new Map();
  for (const crate of shippedCrates()) {
    for (const file of licenseFiles(crate)) {
      const text = readFileSync(file, 'utf8').replace(/\r\n?/g, '\n').replace(/[ \t]+$/gm, '').trim();
      if (text.includes(separator)) throw new Error(`${file} contains Flutter's separator`);
      if (!texts.has(text)) texts.set(text, new Set());
      texts.get(text).add(crate.name);
    }
  }
  const entries = Array.from(texts, ([text, names]) => `${[...names].sort().join('\n')}\n\n${text}`).sort();
  const own = readFileSync('LICENSE', 'utf8').replace(/\r\n?/g, '\n').trim();
  return [`Offhand\n\n${own}`, ...entries].join(separator) + '\n';
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) writeFileSync(licenses, collectLicenses());
