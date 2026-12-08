import assert from 'node:assert/strict';
import { execFile, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises';
import net from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { DshSupervisor } from './agentos-dsh.mjs';
import { cliPath, getTar, releaseAsset, releaseSelection, stageRelease, unpackRelease } from './releases.mjs';

const npmPath = join(execFileSync('npm', ['root', '-g'], { encoding: 'utf8' }).trim(), 'npm');
const tar = getTar(npmPath);
const repository = 'https://github.com/test-owner/dsh';
const tag = 'dsh-v0.2.4';
const commit = 'c'.repeat(40);
const marker = 'session-fixture';
const invoke = promisify(execFile);
const mock = `
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const token = 'test-bootstrap-value-valid';
const port = Number(process.argv[process.argv.indexOf('--port') + 1]);
const home = process.env.DSH_HOME;
if (home.includes('/homes/')) {
  fs.writeFileSync(path.join(home, '${marker}'), 'migrated');
  if (INCOMPATIBLE_AFTER_MIGRATION) process.exit(7);
}
http.createServer((req, res) => {
  if (req.url === '/?token=' + token) {
    res.writeHead(303, { 'set-cookie': 'mock=o; HttpOnly', location: '/' }).end();
  } else if (req.headers.cookie === 'mock=o') {
    res.writeHead(200, { 'content-type': 'text/html' }).end('<html>fixture</html>');
  } else {
    res.writeHead(401).end();
  }
}).listen(port, '127.0.0.1', () => console.log('dsh web: http://127.0.0.1:13080/?token=' + token));
`;

async function tmp() {
  return mkdtemp(join(tmpdir(), 'agentos-'));
}

async function createFixture(directory, incompatible = false) {
  const executable = join(directory, cliPath);
  await mkdir(dirname(executable), { recursive: true });
  await writeFile(executable, mock.replace('INCOMPATIBLE_AFTER_MIGRATION', String(incompatible)));
  await writeFile(join(directory, 'agentos-release.json'),
    JSON.stringify({ schema: 1, platform: 'linux-arm64-glibc', commit, tag }));
}

async function freePort() {
  const socket = net.createServer();
  await new Promise(resolve => socket.listen({ host: '127.0.0.1', port: 0 }, resolve));
  const port = socket.address().port;
  await new Promise(resolve => socket.close(resolve));
  return port;
}

async function installation(root, t, incompatible) {
  const seed = join(root, 'seed');
  const home = join(root, 'persisted-home');
  const data = join(root, 'supervisor');
  const id = 'a'.repeat(64);
  const target = join(data, 'versions', id);
  await mkdir(home);
  await writeFile(join(home, marker), 'preserved');
  await createFixture(seed);
  const supervisor = new DshSupervisor({
    data, run: join(root, 'run'), home, seed, workspace: join(root, 'workspace'), npmPath,
    webPort: await freePort(), trialPort: await freePort(), readyMs: 3500, remote: false,
    async stage() {
      await createFixture(target, incompatible);
      return { id, tag, installation: target, created: true };
    },
  });
  t.after(async () => {
    await supervisor.close();
    await rm(root, { recursive: true, force: true });
  });
  await supervisor.start();
  return { home, supervisor, target, statePath: join(data, 'active.json') };
}

test('accepts a pinned release and checks the archive digest', async t => {
  const root = await tmp();
  t.after(() => rm(root, { recursive: true, force: true }));
  const fixture = join(root, 'fixture');
  await createFixture(fixture);
  const file = join(root, releaseAsset);
  await tar.c({ file, gzip: true, cwd: fixture }, ['agentos-release.json', 'node_modules']);
  const archive = await readFile(file);
  const digest = createHash('sha256').update(archive).digest('hex');
  const url = `${repository}/releases/download/${tag}/${releaseAsset}`;
  let expectedDigest = digest;
  const fakeNetwork = (address, { signal }) => {
    assert.ok(!signal.aborted);
    if (address.href === url) return new Response(archive);
    if (address.pathname.endsWith(`/commits/${tag}`)) return Response.json({ sha: commit });
    assert.ok(address.pathname.endsWith(`/releases/tags/${tag}`));
    return Response.json({
      tag_name: tag, draft: false, assets: [{
        name: releaseAsset, state: 'uploaded', digest: `sha256:${expectedDigest}`,
        size: archive.length, browser_download_url: url,
      }],
    });
  };
  const selected = releaseSelection(repository, tag);
  const stored = await stageRelease(selected, join(root, 'versions'), tar, fakeNetwork);
  assert.equal(stored.id, digest);
  assert.ok((await readFile(join(stored.installation, cliPath))).length > 100);
  expectedDigest = 'f'.repeat(64);
  await assert.rejects(stageRelease(selected, join(root, 'versions'), tar, fakeNetwork),
    { code: 'VERIFY_FAILED' });
});

test('rejects links in release archives', async t => {
  const root = await tmp();
  t.after(() => rm(root, { recursive: true, force: true }));
  await symlink('/etc', join(root, 'bad-link'));
  const archive = join(root, releaseAsset);
  await tar.c({ file: archive, gzip: true, cwd: root }, ['bad-link']);
  const destination = join(root, 'destination');
  await mkdir(destination);
  await assert.rejects(unpackRelease(tar, archive, destination, commit, tag), { code: 'VERIFY_FAILED' });
  await assert.rejects(readFile(join(destination, 'bad-link', 'passwd')), { code: 'ENOENT' });
});

test('promotes a release without mutating previous data', async t => {
  const { home, supervisor, statePath } = await installation(await tmp(), t, false);
  const cli = fileURLToPath(new URL('./agentos-dsh.mjs', import.meta.url));
  const options = { env: { ...process.env, AGENTOS_RUN_DIR: supervisor.run } };
  const status = JSON.parse((await invoke(process.execPath, [cli, 'status'], options)).stdout);
  assert.equal(status.status, 'READY');
  assert.ok(!('entry' in status));
  const entry = JSON.parse((await invoke(process.execPath, [cli, 'entry'], options)).stdout).entry;
  assert.match(entry, /^http:\/\/127\.0\.0\.1:13080\/\?token=/);
  assert.equal(supervisor.control(`UPDATE ${repository} ${tag}`).updateStatus, 'CHECKING');
  assert.equal(supervisor.control(`UPDATE ${repository} ${tag}`).error, 'BUSY');
  await supervisor.updating;
  assert.equal(supervisor.control('STATUS').updateStatus, 'SUCCEEDED');
  const state = JSON.parse(await readFile(statePath, 'utf8'));
  assert.equal(state.tag, tag);
  assert.equal(await readFile(join(home, marker), 'utf8'), 'preserved');
  assert.equal(await readFile(join(supervisor.dataHome(state), marker), 'utf8'), 'migrated');
});

test('rolls back and removes only the failed installation', async t => {
  const { home, supervisor, target, statePath } = await installation(await tmp(), t, true);
  assert.equal(supervisor.control(`UPDATE ${repository} ${tag}`).updateStatus, 'CHECKING');
  await supervisor.updating;
  const status = supervisor.control('STATUS');
  assert.equal(status.status, 'READY');
  assert.equal(status.updateStatus, 'FAILED');
  assert.equal(status.version, 'seed');
  assert.match(supervisor.control('ENTRY').entry, /\?token=/);
  await assert.rejects(readFile(statePath), { code: 'ENOENT' });
  await assert.rejects(readFile(join(target, 'agentos-release.json')), { code: 'ENOENT' });
  assert.equal(await readFile(join(home, marker), 'utf8'), 'preserved');
});
