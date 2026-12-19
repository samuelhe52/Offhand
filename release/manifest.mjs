import { createHash, createPublicKey, verify } from 'node:crypto';
import { constants, copyFileSync, createReadStream, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { isDeepStrictEqual } from 'node:util';

const repo = 'https://github.com/samuelhe52/SayIt';

export function releaseInfo(version, tag, revision) {
  if (tag === '--debug') return { version, debug: true };
  if (tag !== `v${version}`) throw new Error(`Expected tag v${version} or --debug`);
  if (!/^[a-f0-9]{40}$/.test(revision)) throw new Error('SAYIT_SOURCE_REVISION must be a full commit revision');
  return { version, revision, debug: false };
}

// Every supported installer must be discoverable on the single GitHub latest feed.
const installers = new Map([
  ['darwin-aarch64', () => 'SayIt Local.app.tar.gz'],
  ['windows-x86_64', version => `SayIt Local_${version}_x64-setup.exe`],
]);

export function nativeName({ version }, platform) {
  const filename = installers.get(platform);
  if (!filename) throw new Error('Unsupported updater platform');
  return filename(version);
}

export function assetName(info, platform) {
  const suffix = platform.startsWith('darwin-') ? '.app.tar.gz' : '-setup.exe';
  return `SayIt-Local-${info.version}-${platform}${info.debug ? '-debug' : ''}${suffix}`;
}

export function manifest(info, platform, signature) {
  const url = `${repo}/releases/download/v${info.version}/${assetName(info, platform)}`;
  return {
    version: info.version,
    ...(info.debug ? { debug: true } : { source: `${repo}/tree/${info.revision}` }),
    platforms: { [platform]: { url, signature } },
  };
}

function decode(value) {
  const bytes = Buffer.from(value, 'base64');
  if (bytes.toString('base64') !== value) throw new Error('Invalid base64 in updater key or signature');
  return bytes;
}

export function publicKey(value) {
  const [, encoded] = decode(value).toString().split(/\r?\n/);
  const bytes = decode(encoded ?? '');
  if (bytes.length !== 42 || bytes.toString('ascii', 0, 2) !== 'Ed') throw new Error('Invalid SAYIT_UPDATE_PUBLIC_KEY');
  const key = createPublicKey({ format: 'jwk', key: { kty: 'OKP', crv: 'Ed25519', x: bytes.subarray(10).toString('base64url') } });
  return { key, id: bytes.subarray(2, 10) };
}

// Tauri CLI only warns on key mismatch. Check both minisign signatures: the ED
// packet covers the BLAKE2b-512 digest; the global signature binds the version.
export async function checkPackage(info, platform, dir, publisher) {
  const file = join(dir, assetName(info, platform));
  const signature = readFileSync(`${file}.sig`, 'utf8').trim();
  const [, encoded, line, global] = decode(signature).toString().split(/\r?\n/);
  const packet = decode(encoded ?? '');
  const comment = line?.match(/^trusted comment: (timestamp:\d+\tfile:[^\t]+\tversion:[^\t]+)$/)?.[1];
  if (!comment?.endsWith(`\tfile:${nativeName(info, platform)}\tversion:${info.version}`)) {
    throw new Error('Signature does not bind the expected package and version');
  }
  const sig = packet.subarray(10);
  if (packet.length !== 74 || packet.toString('ascii', 0, 2) !== 'ED' || !packet.subarray(2, 10).equals(publisher.id)
      || !verify(null, Buffer.concat([sig, Buffer.from(comment)]), publisher.key, decode(global))) {
    throw new Error('Invalid updater publisher or version signature');
  }
  const hash = createHash('blake2b512');
  for await (const chunk of createReadStream(file)) hash.update(chunk);
  if (!verify(null, hash.digest(), publisher.key, sig)) throw new Error('Invalid updater package signature');
  return manifest(info, platform, signature);
}

export async function combine(info, pubkey, dirs, output, notesFile) {
  if (!info.debug && !notesFile) throw new Error('Set SAYIT_RELEASE_NOTES_FILE to a UTF-8 text file');
  const notes = notesFile ? new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(notesFile)).trimEnd() : '';
  if (notesFile && !notes) throw new Error('Release notes file is empty');
  const publisher = publicKey(pubkey);
  let merged;
  for (const dir of dirs) {
    const input = JSON.parse(readFileSync(join(dir, 'platform.json'), 'utf8'));
    const [platform] = Object.keys(input.platforms);
    nativeName(info, platform); // Only supported platform names may enter a path.
    if (merged?.platforms[platform]) throw new Error(`Duplicate platform: ${platform}`);
    if (!isDeepStrictEqual(input, manifest(info, platform, input.platforms[platform]?.signature))) {
      throw new Error(`Unexpected manifest for ${platform}`);
    }
    const name = assetName(info, platform);
    for (const asset of [name, `${name}.sig`]) {
      copyFileSync(join(dir, asset), join(output, asset), constants.COPYFILE_EXCL | constants.COPYFILE_FICLONE);
    }
    const expected = await checkPackage(info, platform, output, publisher);
    if (input.platforms[platform].signature !== expected.platforms[platform].signature) {
      throw new Error(`Manifest does not match ${platform} signature`);
    }
    if (!merged) merged = expected;
    else Object.assign(merged.platforms, expected.platforms);
  }
  if (!merged) throw new Error('Provide one or more per-platform build directories');
  if (!info.debug) {
    for (const platform of installers.keys()) {
      if (!merged.platforms[platform]) throw new Error(`Cannot prepare latest.json: missing ${platform} build`);
    }
  }
  if (notes) merged.notes = notes;
  return merged;
}

export function writeManifest(dir, data, command) {
  const name = command === 'merge' ? 'latest.json' : 'platform.json';
  writeFileSync(join(dir, name), JSON.stringify(data, null, 2) + '\n', { flag: 'wx' });
}
