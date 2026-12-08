#!/usr/local/bin/node
import { spawn } from 'node:child_process';
import { randomUUID, timingSafeEqual } from 'node:crypto';
import { chmod, cp, lstat, mkdir, mkdtemp, open, readFile, rename, rm } from 'node:fs/promises';
import http from 'node:http';
import net from 'node:net';
import { dirname, join } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { cliPath, getTar, releaseSelection, stageRelease, UpdateError } from './releases.mjs';

const installRoot = dirname(fileURLToPath(import.meta.url));
const guestAddress = '10.0.2.15';
const hostAddress = '10.0.2.2';
const webEntry = 'http://127.0.0.1:13080/';
const tokenPattern = /^dsh web: http:\/\/127\.0\.0\.1:13080\/\?token=([A-Za-z0-9_-]{24,128})$/;
const hash = /^[0-9a-f]{64}$/;
const validHome = /^(?:original|home-[0-9a-f-]{36})$/;
const maxControlBytes = 512;

function readStatus(port, requestPath, headers = {}) {
  return new Promise((resolve, reject) => {
    const request = http.get({
      host: '127.0.0.1', port, path: requestPath,
      headers: { host: '127.0.0.1:13080', ...headers },
      timeout: 2500,
    }, response => {
      response.resume();
      resolve({ status: response.statusCode, headers: response.headers });
    });
    request.once('timeout', () => request.destroy());
    request.once('error', reject);
  });
}

async function authenticatedHealth(port, token) {
  if ((await readStatus(port, '/')).status !== 401) return false;
  const exchange = await readStatus(port, `/?token=${token}`);
  const session = exchange.headers['set-cookie']?.[0]?.split(';')[0];
  if (exchange.status !== 303 || !session) return false;
  const browser = await readStatus(port, '/', { cookie: session });
  return browser.status === 200 && browser.headers['content-type']?.includes('text/html');
}

async function atomicJson(path, data) {
  const temporary = `${path}.${randomUUID()}.partial`;
  const file = await open(temporary, 'wx', 0o600);
  try {
    await file.writeFile(`${JSON.stringify(data)}\n`);
    await file.sync();
    await file.close();
    await rename(temporary, path);
  } finally {
    await file.close().catch(() => {});
    await rm(temporary, { force: true });
  }
}

async function readKey(path) {
  const keyFile = await open(path, 'r');
  try {
    const info = await keyFile.stat();
    if (!info.isBlockDevice()
        && (!info.isFile() || (info.mode & 0o077) || info.uid !== process.getuid())) {
      throw new Error('INVALID_CONTROL_KEY');
    }
    const buffer = Buffer.alloc(512);
    const { bytesRead } = await keyFile.read(buffer);
    const key = buffer.subarray(0, 64).toString('ascii');
    if (bytesRead < 65 || buffer[64] !== 10 || !hash.test(key)) throw new Error('INVALID_CONTROL_KEY');
    return Buffer.from(key, 'hex');
  } finally {
    await keyFile.close();
  }
}

function startServer(server, options) {
  return new Promise((resolve, reject) => {
    const fail = error => reject(error);
    server.once('error', fail);
    server.listen(options, () => {
      server.off('error', fail);
      server.on('error', () => {});
      resolve(server);
    });
  });
}

function controlServer(handle, key) {
  return net.createServer(socket => {
    socket.on('error', () => {});
    socket.setTimeout(2500, () => socket.destroy());
    if (key && socket.remoteAddress !== hostAddress) return socket.destroy();
    let input = '';
    socket.setEncoding('utf8');
    socket.on('data', chunk => {
      input += chunk;
      if (input.length > maxControlBytes) return socket.destroy();
      const end = input.indexOf('\n');
      if (end === -1) return;
      if (end !== input.length - 1) return socket.destroy();
      socket.removeAllListeners('data');
      let command = input.slice(0, end);
      if (key) {
        const provided = command.slice(0, 64);
        if (command[64] !== ' ' || !hash.test(provided)
            || !timingSafeEqual(key, Buffer.from(provided, 'hex'))) return socket.destroy();
        command = command.slice(65);
      }
      socket.end(`${JSON.stringify(handle(command))}\n`);
    });
  });
}

function webServer(port) {
  const server = net.createServer({ allowHalfOpen: true }, incoming => {
    if (incoming.remoteAddress !== hostAddress) return incoming.destroy();
    const upstream = net.createConnection({ host: '127.0.0.1', port, allowHalfOpen: true });
    const destroy = () => {
      upstream.destroy();
      incoming.destroy();
    };
    incoming.on('error', destroy);
    upstream.on('error', destroy);
    incoming.on('close', destroy);
    upstream.on('close', destroy);
    incoming.setTimeout(90000, destroy);
    upstream.setTimeout(90000, destroy);
    incoming.pipe(upstream);
    upstream.pipe(incoming);
  });
  server.maxConnections = 48;
  return server;
}

export class DshSupervisor {
  constructor({
    data, run, home, seed, workspace, npmPath, keyFile, webPort = 3090, trialPort = 3093,
    readyMs = 65000, remote = true, stage = stageRelease,
  }) {
    Object.assign(this, { data, run, home, seed, workspace, npmPath, keyFile, webPort, trialPort, readyMs, remote, stage });
    this.controlPath = join(run, 'control.sock');
    this.activePath = join(data, 'active.json');
    this.versions = join(data, 'versions');
    this.homes = join(data, 'homes');
    this.status = 'STARTING';
    this.updateStatus = 'IDLE';
    this.active = { id: 'seed', tag: 'seed', home: 'original' };
    this.servers = [];
    this.shuttingDown = false;
    this.cancellation = new AbortController();
  }

  summary() {
    return { status: this.status, updateStatus: this.updateStatus, version: this.active.tag,
      ...(this.updateError ? { error: this.updateError } : {}) };
  }

  control(command) {
    if (command === 'STATUS') return this.summary();
    if (command === 'ENTRY') {
      if (this.status === 'READY' && this.worker?.token) {
        return { ...this.summary(), entry: `${webEntry}?token=${this.worker.token}` };
      }
      return this.summary();
    }
    const request = /^UPDATE (\S+) (\S+)$/.exec(command);
    if (!request) return { ...this.summary(), error: 'BAD_REQUEST' };
    if (this.status !== 'READY' || this.updating) return { ...this.summary(), error: 'BUSY' };
    try {
      const selection = releaseSelection(request[1], request[2]);
      this.updateStatus = 'CHECKING';
      this.updateError = undefined;
      this.updating = this.update(selection).finally(() => { this.updating = undefined; });
      return this.summary();
    } catch (error) {
      return { ...this.summary(), error: error.code ?? 'INTERNAL' };
    }
  }

  async start() {
    await mkdir(this.data, { mode: 0o700, recursive: true });
    await mkdir(this.homes, { mode: 0o700, recursive: true });
    await mkdir(this.run, { mode: 0o700, recursive: true });
    await chmod(this.run, 0o700);
    const previous = await readFile(this.activePath, 'utf8').catch(error => {
      if (error.code !== 'ENOENT') throw error;
      return null;
    });
    if (previous) {
      const installed = JSON.parse(previous);
      if (!hash.test(installed.id) || !validHome.test(installed.home) || !/^[\w.-]{1,128}$/.test(installed.tag)) {
        throw new Error('INVALID_ACTIVE_VERSION');
      }
      this.active = installed;
    }
    // The local Unix socket lives in a mode-0700 directory and reveals no entry to unrelated UIDs.
    const stale = await lstat(this.controlPath).catch(error => {
      if (error.code !== 'ENOENT') throw error;
      return null;
    });
    if (stale) {
      if (!stale.isSocket()) throw new Error('INVALID_CONTROL_SOCKET');
      const alive = await requestControl(this.controlPath, 'STATUS').then(() => true, error => {
        if (error.code !== 'ECONNREFUSED') throw error;
        return false;
      });
      if (alive) throw new Error('CONTROL_ALREADY_RUNNING');
      await rm(this.controlPath);
    }
    this.servers.push(await startServer(controlServer(this.control.bind(this)), this.controlPath));
    if (this.remote) {
      const key = await readKey(this.keyFile);
      this.servers.push(await startServer(controlServer(this.control.bind(this), key), {
        host: guestAddress, port: 3092,
      }));
      this.servers.push(await startServer(webServer(this.webPort), { host: guestAddress, port: 3091 }));
    }
    try {
      await mkdir(this.workspace, { recursive: true, mode: 0o700 });
      await this.startActive(this.active);
    } catch {
      this.status = 'FAILED';
      console.error('AGENT_OS_GUEST_DSH_START_FAILED');
    }
    this.monitor = setInterval(() => this.checkWorker(), 8000);
    this.monitor.unref();
  }

  async close() {
    this.shuttingDown = true;
    this.cancellation.abort();
    clearInterval(this.monitor);
    this.status = 'STOPPING';
    for (const server of this.servers) server.close();
    await this.updating;
    await this.stopWorker(this.worker);
    this.status = 'STOPPED';
  }

  packageDirectory(version) {
    return version.id === 'seed' ? this.seed : join(this.versions, version.id);
  }

  dataHome(version) {
    return version.home === 'original' ? this.home : join(this.homes, version.home);
  }

  async spawnHarness(directory, home, workspace, port) {
    await mkdir(home, { recursive: true, mode: 0o700 });
    const child = spawn(process.execPath, [
      join(directory, cliPath), '--profile', 'web', '--patch', join(installRoot, 'web-compat.yml'),
      '--host', '127.0.0.1', '--port', String(port), '--public-url', webEntry, '--no-open',
    ], {
      cwd: workspace, detached: true,
      env: { ...process.env, DSH_HOME: home, DSH_TELEMETRY_MODE: 'DISABLED' },
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    const worker = { child, token: undefined, ended: undefined, exited: false };
    worker.ended = new Promise(resolve => {
      const finish = () => {
        worker.exited = true;
        worker.token = undefined;
        if (this.worker === worker && this.status === 'READY') this.status = 'FAILED';
        resolve();
      };
      child.once('error', finish);
      child.once('exit', finish);
    });
    let pending = '';
    child.stdout.setEncoding('utf8');
    child.stdout.on('data', chunk => {
      const lines = (pending + chunk).split('\n');
      pending = lines.pop().slice(-4096);
      for (const line of lines) {
        const token = tokenPattern.exec(line.trim())?.[1];
        if (token && !worker.exited) worker.token = token;
      }
    });
    const deadline = Date.now() + this.readyMs;
    while (!worker.exited && !this.shuttingDown && Date.now() < deadline) {
      if (worker.token && await authenticatedHealth(port, worker.token).catch(() => false)) return worker;
      await sleep(250);
    }
    await this.stopWorker(worker);
    throw new UpdateError('INCOMPATIBLE');
  }

  async stopWorker(worker) {
    if (!worker || worker.exited) return;
    for (const signal of ['SIGTERM', 'SIGKILL']) {
      try {
        process.kill(-worker.child.pid, signal);
      } catch (error) {
        if (error.code !== 'ESRCH') throw error;
      }
      await Promise.race([worker.ended, sleep(2000)]);
      if (worker.exited) return;
    }
    throw new UpdateError('ACTIVATION_FAILED');
  }

  async startActive(version) {
    this.worker = await this.spawnHarness(this.packageDirectory(version), this.dataHome(version), this.workspace, this.webPort);
    this.status = 'READY';
    console.log('AGENT_OS_GUEST_READY');
  }

  async checkWorker() {
    const worker = this.worker;
    if (!worker?.token || worker.exited || this.shuttingDown || this.status === 'STARTING') return;
    const alive = await readStatus(this.webPort, '/').then(({ status }) => status === 401, () => false);
    if (worker !== this.worker || worker.exited || this.shuttingDown || this.status === 'STARTING') return;
    worker.misses = alive ? 0 : (worker.misses ?? 0) + 1;
    if (alive) this.status = 'READY';
    else if (worker.misses >= 3) this.status = 'FAILED';
  }

  async update(selection) {
    let trial;
    let next;
    let activation = false;
    const previous = this.active;
    try {
      const tar = getTar(this.npmPath);
      const release = await this.stage(selection, this.versions, tar, fetch, this.cancellation.signal);
      if (release.id === this.active.id) {
        this.updateStatus = 'SUCCEEDED';
        return;
      }
      this.updateStatus = 'TESTING';
      trial = await mkdtemp(join(this.data, '.trial-'));
      const candidate = await this.spawnHarness(release.installation, join(trial, 'home'), trial, this.trialPort);
      await this.stopWorker(candidate);

      if (this.shuttingDown) throw new UpdateError('ACTIVATION_FAILED');
      this.updateStatus = 'ACTIVATING';
      this.status = 'STARTING';
      activation = true;
      await this.stopWorker(this.worker);
      next = { id: release.id, tag: release.tag, home: `home-${randomUUID()}` };
      // Activation works on a complete copy. The previous executable and its home remain a recoverable pair.
      await cp(this.dataHome(previous), this.dataHome(next), {
        recursive: true, force: false, errorOnExist: true, preserveTimestamps: true,
        async filter(source) {
          const item = await lstat(source);
          if (!(item.isFile() || item.isDirectory())) throw new UpdateError('INCOMPATIBLE');
          return true;
        },
      });
      await chmod(this.dataHome(next), 0o700);
      this.worker = await this.spawnHarness(release.installation, this.dataHome(next), this.workspace, this.webPort);
      if (this.worker.exited || this.shuttingDown) throw new UpdateError('ACTIVATION_FAILED');
      await atomicJson(this.activePath, next);
      this.active = next;
      this.status = 'READY';
      this.updateStatus = 'SUCCEEDED';
      console.log('AGENT_OS_GUEST_READY');
    } catch (error) {
      this.updateStatus = 'FAILED';
      this.updateError = error instanceof UpdateError ? error.code : 'INTERNAL';
      if (activation) {
        try {
          await this.stopWorker(this.worker);
          if (next) await rm(this.dataHome(next), { recursive: true, force: true });
        } catch {
          this.status = 'FAILED';
          this.updateError = 'ACTIVATION_FAILED';
          return;
        }
        if (!this.shuttingDown) {
          await this.startActive(previous).catch(() => { this.status = 'FAILED'; });
        }
      }
    } finally {
      if (trial) await rm(trial, { recursive: true, force: true }).catch(() => {});
    }
  }
}

function requestControl(path, command) {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection(path);
    let body = '';
    socket.setEncoding('utf8');
    socket.setTimeout(3000, () => socket.destroy(new Error('CONTROL_TIMEOUT')));
    socket.once('error', reject);
    socket.once('connect', () => socket.write(`${command}\n`));
    socket.on('data', chunk => {
      body += chunk;
      if (body.length > 4096) socket.destroy(new Error('INVALID_CONTROL_REPLY'));
    });
    socket.once('end', () => {
      try { resolve(JSON.parse(body)); } catch { reject(new Error('INVALID_CONTROL_REPLY')); }
    });
  });
}

async function main() {
  process.umask(0o077);
  const [command, repository, ref, extra] = process.argv.slice(2);
  const run = process.env.AGENTOS_RUN_DIR ?? '/run/agent-os';
  if (command === 'start' && !repository) {
    const supervisor = new DshSupervisor({
      run, data: process.env.AGENTOS_DATA_DIR ?? '/var/lib/agent-os',
      home: process.env.AGENTOS_DSH_HOME ?? '/root/.dsh',
      seed: process.env.AGENTOS_SEED_DIR ?? '/opt/deepseek-harness',
      workspace: process.env.AGENTOS_WORKSPACE ?? '/root/dsh-workspace',
      npmPath: process.env.AGENTOS_NPM_DIR ?? '/usr/local/lib/node_modules/npm',
      keyFile: process.env.AGENTOS_CONTROL_KEY_FILE ?? '/dev/vdc',
      remote: process.env.AGENTOS_LOCAL_ONLY !== '1',
    });
    for (const signal of ['SIGINT', 'SIGTERM']) {
      process.once(signal, () => supervisor.close().finally(() => process.exit()));
    }
    try {
      await supervisor.start();
    } catch (error) {
      await supervisor.close();
      throw error;
    }
    return;
  }
  let request = command?.toUpperCase();
  if (command === 'update' && repository && ref && !extra) {
    releaseSelection(repository, ref);
    request = `UPDATE ${repository} ${ref}`;
  } else if (!['status', 'entry'].includes(command) || repository) {
    throw new Error('USAGE_START_STATUS_ENTRY_OR_UPDATE_REPOSITORY_REF');
  }
  const result = await requestControl(join(run, 'control.sock'), request);
  console.log(JSON.stringify(result));
  if (result.error) process.exitCode = 1;
}

if (process.argv[1] && pathToFileURL(process.argv[1]).href === import.meta.url) {
  main().catch(error => {
    // Report a fixed category so tokens, URLs and user data never appear in supervisor logs.
    const failures = new Set([
      'INVALID_CONTROL_KEY', 'INVALID_CONTROL_SOCKET', 'CONTROL_ALREADY_RUNNING',
      'INVALID_ACTIVE_VERSION', 'USAGE_START_STATUS_ENTRY_OR_UPDATE_REPOSITORY_REF',
    ]);
    const reason = failures.has(error.message) ? error.message : 'INTERNAL';
    const code = error instanceof UpdateError ? error.code : reason;
    console.error(`AGENT_OS_GUEST_RUNTIME_ERROR=${code}`);
    process.exitCode = 1;
  });
}
