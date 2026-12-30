#!/usr/bin/env bun
// Checks the hand-written ABIs in ./abi against the Solidity build. Each `abi/<Contract>.ts`
// exports `<Contract>ABI` with only the functions, events and errors the workflows use; every
// one of them must be in the forge artifact of `<Contract>` with the same types, names and
// mutability. Run via `npm run check-abis`. A new ABI file needs no registration here.

import {existsSync, readdirSync, readFileSync} from 'node:fs';
import {basename, dirname, relative, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = resolve(HERE, '../../..');
const OUT_DIR = resolve(REPO_ROOT, 'out');
const ABI_DIR = resolve(HERE, 'abi');

function runForgeBuild() {
  console.log('▸ forge build');
  const r = spawnSync('forge', ['build'], {stdio: 'inherit', cwd: REPO_ROOT});
  if (r.status !== 0) {
    console.error('forge build failed');
    process.exit(r.status ?? 1);
  }
}

/// ABIs of every build artifact named `<name>.json`, whichever .sol file declares the contract.
function artifactAbis(name) {
  return readdirSync(OUT_DIR)
    .map((dir) => resolve(OUT_DIR, dir, `${name}.json`))
    .filter(existsSync)
    .map((path) => JSON.parse(readFileSync(path, 'utf8')).abi);
}

function param({type, name = '', components}, withIndexed, indexed) {
  return {
    type,
    name,
    ...(withIndexed ? {indexed: !!indexed} : {}),
    ...(components ? {components: components.map((c) => param(c, false))} : {}),
  };
}

/// An ABI item reduced to what both sides state: no `internalType`, no `anonymous`.
function normalize(item) {
  const isEvent = item.type === 'event';
  return JSON.stringify({
    type: item.type,
    name: item.name,
    inputs: (item.inputs ?? []).map((p) => param(p, isEvent, p.indexed)),
    ...(item.type === 'function'
      ? {
          outputs: (item.outputs ?? []).map((p) => param(p, false)),
          mutability: item.stateMutability,
        }
      : {}),
  });
}

/// Problems of one ABI file; empty if every item is in the build as written.
async function checkOne(file) {
  const name = basename(file, '.ts');
  const abi = (await import(resolve(ABI_DIR, file)))[`${name}ABI`];
  if (!abi) return [`no \`${name}ABI\` export`];
  const artifacts = artifactAbis(name);
  if (artifacts.length === 0) return [`no build artifact named ${name}.json`];

  const built = new Set(artifacts.flat().map(normalize));
  return abi
    .filter((item) => !built.has(normalize(item)))
    .map((item) => `${item.type} ${item.name} is not in ${name} as written`);
}

runForgeBuild();
let failed = false;
for (const file of readdirSync(ABI_DIR).filter((f) => f.endsWith('.ts'))) {
  const path = relative(REPO_ROOT, resolve(ABI_DIR, file));
  const problems = await checkOne(file);
  if (problems.length === 0) console.log(`✓ ${path}`);
  for (const problem of problems) console.error(`✗ ${path}: ${problem}`);
  failed ||= problems.length > 0;
}
if (failed) {
  console.error('Fix the signature in the ABI file to match the Solidity interface.');
  process.exit(1);
}
