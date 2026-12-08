const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const deps = '/opt/deepseek-harness/node_modules';
const read = file => { try { return fs.readFileSync(file, 'utf8'); } catch { return null; } };
const record = (key, value) => console.log(`${key}=${value}`);

function run(binary, args, options = {}) {
  return spawnSync(binary, args, { encoding: 'utf8', timeout: 2500, ...options });
}

async function watch(directory) {
  return await new Promise(resolve => {
    let timer;
    const watching = fs.watch(directory, (_event, name) => {
      if (name !== 'node-watch') return;
      clearTimeout(timer);
      watching.close();
      resolve(true);
    });
    timer = setTimeout(() => { watching.close(); resolve(false); }, 1500);
    fs.writeFileSync(path.join(directory, 'node-watch'), 'event');
  });
}

async function pseudoTerminal() {
  const nodePty = require(`${deps}/node-pty`);
  return await new Promise(resolve => {
    const shell = nodePty.spawn('/usr/bin/bash', ['--noprofile', '--norc', '-c',
      'printf "PTY_READY"; IFS= read -r v; printf "PTY_GOT:%s\\n" "$v"; stty size'],
    { name: 'xterm', cols: 80, rows: 24, cwd: '/tmp', env: { PATH: '/usr/bin:/bin', TERM: 'xterm' } });
    let written = false;
    let output = '';
    const deadline = setTimeout(() => { shell.kill('SIGKILL'); resolve('timeout'); }, 3500);
    shell.onData(text => {
      output = (output + text).slice(-2000);
      if (!written && output.includes('PTY_READY')) {
        written = true;
        shell.resize(100, 30);
        shell.write('dsh-input\r');
      }
    });
    shell.onExit(({ exitCode }) => {
      clearTimeout(deadline);
      resolve(`exit:${exitCode},input:${Number(output.includes('PTY_GOT:dsh-input'))},resize:${Number(output.includes('30 100'))}`);
    });
  });
}

async function main() {
  record('node', process.version);
  record('libuv', process.versions.uv);
  const memory = Buffer.alloc(16 * 1024 * 1024, 1);
  record('node_alloc_mib', memory.length / (1024 * 1024));
  try { record('node_rss_bytes', process.memoryUsage().rss); }
  catch (error) { record('node_memory_error', error.code || error.name); }
  record('node_cpus', os.cpus().length);
  const stat = read('/proc/self/stat')?.split(') ').at(-1)?.trim().split(/\s+/);
  if (stat && stat.length >= 22) record('proc_self_stat_rss_pages', stat[21]);
  for (const file of [`/proc/self/task/${process.pid}/syscall`, '/proc/self/mem', '/proc/net/unix', '/proc/net/tcp']) {
    record(`path_${file.replace(String(process.pid), 'self')}`, Number(fs.existsSync(file)));
  }
  const dir = fs.mkdtempSync('/tmp/dsh-node-audit-');
  try {
    const file = path.join(dir, 'sample.txt');
    fs.writeFileSync(file, 'test data\ndsh-search-token\n');
    const rg = run(`${deps}/@vscode/ripgrep-linux-arm64/bin/rg`, ['-F', 'dsh-search-token', file]);
    record('bundled_rg', `exit:${rg.status},found:${Number(rg.stdout === 'dsh-search-token\n')}`);
    const child = run('/usr/bin/bash', ['-c', 'printf DSH_CHILD_OK'], { detached: true });
    record('node_spawn_detached', `exit:${child.status},stdout:${Number(child.stdout === 'DSH_CHILD_OK')}`);
    record('node_fs_watch', Number(await watch(dir)));
    try { record('node_pty', await pseudoTerminal()); }
    catch (error) { record('node_pty_error', error.code || error.name); }
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

main().catch(error => { record('node_probe_error', error.code || error.name); process.exitCode = 1; });
