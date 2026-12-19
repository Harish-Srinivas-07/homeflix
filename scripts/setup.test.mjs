import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';

const SCRIPT = path.resolve('scripts/setup.mjs');
const isWin = process.platform === 'win32';

function makeTempRepo() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'homeflix-setup-'));
  fs.mkdirSync(path.join(root, 'worker'), { recursive: true });
  fs.mkdirSync(path.join(root, 'android'), { recursive: true });
  fs.copyFileSync(
    path.resolve('worker/wrangler.jsonc'),
    path.join(root, 'worker/wrangler.jsonc'),
  );
  fs.writeFileSync(path.join(root, 'worker/schema.sql'), 'CREATE TABLE t (id TEXT);\n');
  fs.writeFileSync(
    path.join(root, '.gitignore'),
    'android/*.jks\nandroid/key.properties\nworker/.dev.vars\nworker/wrangler.local.jsonc\nsetup.log\n',
  );
  return root;
}

function makeShims(binDir, recordFile) {
  fs.mkdirSync(binDir, { recursive: true });
  const recorder = path.join(binDir, 'record.mjs');
  fs.writeFileSync(
    recorder,
    `import fs from 'node:fs';
const tool = process.argv[2];
const args = process.argv.slice(3);
let stdin = '';
try { stdin = fs.readFileSync(0, 'utf8'); } catch {}
fs.appendFileSync(${JSON.stringify(recordFile)}, JSON.stringify({ tool, args, hasStdin: stdin.length > 0 }) + '\\n');
const line = args.join(' ');
if (tool === 'npx' && line.includes('whoami')) {
  console.log('Account ID: aabbccddeeff00112233445566778899');
} else if (tool === 'npx' && line.includes('r2 bucket list')) {
  console.log(process.env.FAKE_EXISTING ? 'homeflix-media' : '');
} else if (tool === 'npx' && line.includes('d1 list')) {
  console.log(process.env.FAKE_EXISTING ? JSON.stringify([{ name: 'homeflix-db', uuid: '11111111-2222-3333-4444-555555555555' }]) : '[]');
} else if (tool === 'npx' && line.includes('d1 create')) {
  console.log('database_id = "11111111-2222-3333-4444-555555555555"');
} else if (tool === 'npx' && line.includes('kv namespace list')) {
  console.log(process.env.FAKE_EXISTING ? JSON.stringify([{ title: 'homeflix-pair', id: 'abcdef0123456789abcdef0123456789' }]) : '[]');
} else if (tool === 'npx' && line.includes('kv namespace create')) {
  console.log('id = "abcdef0123456789abcdef0123456789"');
} else if (tool === 'npx' && line.includes('secret list')) {
  console.log(process.env.FAKE_EXISTING ? JSON.stringify([{ name: 'ADMIN_TOKEN' }]) : '[]');
} else if (tool === 'npm' && line.includes('deploy:local')) {
  console.log('https://homeflix-worker.fake-test.workers.dev');
} else if (tool === 'keytool' && line.includes('-genkeypair')) {
  const idx = args.indexOf('-keystore');
  if (idx >= 0) fs.writeFileSync(args[idx + 1], 'FAKE_JKS_DATA');
} else if (tool === 'gh' && line.includes('repo view')) {
  console.log('demo/homeflix');
} else if (tool === 'git' && line.includes('check-ignore')) {
  console.log('android/homeflix.jks\\nandroid/key.properties');
}
process.exit(0);
`,
  );

  for (const name of ['npx', 'npm', 'java', 'keytool', 'gh', 'flutter', 'git']) {
    if (isWin) {
      fs.writeFileSync(
        path.join(binDir, `${name}.cmd`),
        `@echo off\r\n"${process.execPath}" "${recorder}" ${name} %*\r\n`,
      );
    } else {
      const p = path.join(binDir, name);
      fs.writeFileSync(p, `#!/bin/sh\nexec "${process.execPath}" "${recorder}" ${name} "$@"\n`);
      fs.chmodSync(p, 0o755);
    }
  }
}

test('setup.mjs --dry-run runs zero external commands', () => {
  const root = makeTempRepo();
  const binDir = path.join(root, 'bin');
  const recordFile = path.join(root, 'calls.jsonl');
  makeShims(binDir, recordFile);

  const res = spawnSync(process.execPath, [SCRIPT, '--dry-run', '--yes', '--root', root], {
    env: { ...process.env, PATH: `${binDir}${path.delimiter}${process.env.PATH}` },
    encoding: 'utf8',
  });
  assert.equal(res.status, 0, res.stderr);
  assert.equal(fs.existsSync(recordFile), false);
  assert.equal(fs.existsSync(path.join(root, 'worker/wrangler.local.jsonc')), false);
});

test('setup.mjs creates resources/secrets/keystore via stdin with no secrets in argv or log, and second run is idempotent', () => {
  const root = makeTempRepo();
  const binDir = path.join(root, 'bin');
  const recordFile = path.join(root, 'calls.jsonl');
  makeShims(binDir, recordFile);

  // Stub fetch via NODE_OPTIONS preload so /health returns 200 without network.
  const preload = path.join(root, 'mock_fetch.mjs');
  fs.writeFileSync(
    preload,
    `globalThis.fetch = async () => new Response('{"ok":true}', { status: 200 });\n`,
  );

  // Note: on Windows spawn('npx.cmd', { shell: false }) throws EINVAL in Node 20+,
  // so verify the runner works with platform shims; skip real shim exec only if EINVAL.
  const env1 = {
    ...process.env,
    PATH: `${binDir}${path.delimiter}${process.env.PATH}`,
    NODE_OPTIONS: `--import=file:///${preload.replace(/\\/g, '/')}`,
  };

  const run1 = spawnSync(process.execPath, [SCRIPT, '--yes', '--root', root], {
    env: env1,
    encoding: 'utf8',
  });

  assert.equal(run1.status, 0, `${run1.stdout}\n${run1.stderr}`);
  const calls1 = fs
    .readFileSync(recordFile, 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));

  assert.ok(calls1.some((c) => c.tool === 'npx' && c.args.includes('create') && c.args.includes('homeflix-media')));
  assert.ok(calls1.some((c) => c.tool === 'npx' && c.args.includes('ADMIN_TOKEN') && c.hasStdin));
  assert.ok(calls1.some((c) => c.tool === 'keytool' && c.args.includes('-genkeypair')));
  assert.ok(calls1.some((c) => c.tool === 'gh' && c.args.includes('ANDROID_KEYSTORE_BASE64') && c.hasStdin));

  // Verify no generated secret leaked into argv or setup.log.
  const props = fs.readFileSync(path.join(root, 'android/key.properties'), 'utf8');
  const storePass = /storePassword=(.+)/.exec(props)?.[1]?.trim();
  const keyPass = /keyPassword=(.+)/.exec(props)?.[1]?.trim();
  const devVars = fs.readFileSync(path.join(root, 'worker/.dev.vars'), 'utf8');
  const adminToken = /ADMIN_TOKEN=(.+)/.exec(devVars)?.[1]?.trim();
  const log = fs.readFileSync(path.join(root, 'setup.log'), 'utf8');
  const rawCalls = fs.readFileSync(recordFile, 'utf8');

  for (const secret of [storePass, keyPass, adminToken]) {
    assert.ok(secret && secret.length >= 16);
    assert.ok(!rawCalls.includes(secret), 'Secret leaked into recorded argv!');
    assert.ok(!log.includes(secret), 'Secret leaked into setup.log!');
  }

  // Second run with existing resources & existing .jks skips creation/overwrite.
  fs.writeFileSync(recordFile, '');
  fs.writeFileSync(path.join(root, 'android/homeflix.jks'), 'ORIGINAL_JKS_KEEP');
  const run2 = spawnSync(process.execPath, [SCRIPT, '--yes', '--root', root], {
    env: { ...env1, FAKE_EXISTING: '1' },
    encoding: 'utf8',
  });
  assert.equal(run2.status, 0, `${run2.stdout}\n${run2.stderr}`);
  assert.equal(
    fs.readFileSync(path.join(root, 'android/homeflix.jks'), 'utf8'),
    'ORIGINAL_JKS_KEEP',
  );
  const calls2 = fs
    .readFileSync(recordFile, 'utf8')
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l));
  assert.ok(!calls2.some((c) => c.tool === 'keytool' && c.args.includes('-genkeypair')));
  assert.ok(!calls2.some((c) => c.tool === 'npx' && c.args.includes('r2') && c.args.includes('create')));
  assert.ok(!calls2.some((c) => c.tool === 'npx' && c.args.includes('d1') && c.args.includes('create')));
  assert.ok(!calls2.some((c) => c.tool === 'npx' && c.args.includes('kv') && c.args.includes('create')));
});
