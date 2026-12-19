// Run the actual production entry for both Tauri URLs. Keep stylesheet loads
// pending so Vite records its choices without mounting Svelte or starting IPC.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const root = pathToFileURL('dist/');
const html = readFileSync(new URL('index.html', root), 'utf8');
const entry = html.match(/<script[^>]*type="module"[^>]*src="\/?([^"]+)"/)?.[1];
assert(entry, 'Missing production module entry');
for (const [search, expected, unexpected] of [['?overlay', 'Overlay', 'App'], ['', 'App', 'Overlay']]) {
  const styles = [];
  globalThis.location = { search };
  globalThis.document = {
    createElement: () => ({ relList: { supports: () => true }, addEventListener() {} }),
    getElementsByTagName: () => [],
    querySelector: () => null,
    head: { appendChild(link) { if (link.rel === 'stylesheet') styles.push(link.href); } },
  };
  await import(new URL(entry + '?window=' + expected, root));
  const has = name => styles.some(path => path.includes('/' + name + '-'));
  assert(has(expected) && has('Wave') && !has(unexpected),
    `Wrong stylesheets for ${expected}: ${styles.join(', ')}`);
}
console.log('Verified production stylesheets for both windows');
