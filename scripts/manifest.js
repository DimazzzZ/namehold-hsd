'use strict';
// manifest.json of a bundle: write it, or check an unpacked bundle against it.
//
//   node manifest.js write <dir> <bundle id> <target> <node version> <hsd version> <node name>
//   node manifest.js check <dir>
//
// The manifest lists every file of the bundle except itself, by its path with
// `/` separators, with its size and SHA-256. `check` fails on a changed, a
// missing or an extra file.

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

function walk(dir, rel = '') {
  const out = [];
  for (const entry of fs.readdirSync(path.join(dir, rel), { withFileTypes: true })) {
    const relPath = rel ? `${rel}/${entry.name}` : entry.name;
    if (entry.isDirectory()) {
      out.push(...walk(dir, relPath));
    } else if (entry.isFile()) {
      if (relPath !== 'manifest.json') out.push(relPath);
    } else {
      throw new Error(`not a regular file: ${relPath}`);
    }
  }
  return out;
}

function hashFile(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

function files(dir) {
  const result = {};
  for (const rel of walk(dir).sort()) {
    const full = path.join(dir, ...rel.split('/'));
    result[rel] = { size: fs.statSync(full).size, sha256: hashFile(full) };
  }
  return result;
}

const [cmd, dir, ...rest] = process.argv.slice(2);
if (cmd === 'write' && rest.length === 5) {
  const [bundleId, target, nodeVersion, hsdVersion, nodeName] = rest;
  const manifest = {
    bundle: bundleId,
    target,
    node: nodeVersion,
    hsd: hsdVersion,
    entry: [nodeName, 'node_modules/hsd/bin/hsd'],
    files: files(dir),
  };
  fs.writeFileSync(path.join(dir, 'manifest.json'), JSON.stringify(manifest, null, 2) + '\n');
  console.log(`manifest: ${Object.keys(manifest.files).length} files`);
} else if (cmd === 'check' && rest.length === 0) {
  const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json'), 'utf8'));
  const actual = files(dir);
  const problems = [];
  for (const [rel, want] of Object.entries(manifest.files)) {
    const got = actual[rel];
    if (!got) problems.push(`missing: ${rel}`);
    else if (got.sha256 !== want.sha256 || got.size !== want.size) problems.push(`changed: ${rel}`);
  }
  for (const rel of Object.keys(actual)) {
    if (!manifest.files[rel]) problems.push(`extra: ${rel}`);
  }
  if (problems.length) {
    console.error(problems.slice(0, 20).join('\n'));
    process.exit(1);
  }
  console.log(`manifest OK: ${Object.keys(actual).length} files, bundle ${manifest.bundle}`);
} else {
  console.error('usage: manifest.js write <dir> <id> <target> <node> <hsd> <node name> | check <dir>');
  process.exit(2);
}
