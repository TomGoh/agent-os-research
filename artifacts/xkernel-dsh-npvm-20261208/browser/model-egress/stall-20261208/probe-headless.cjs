const { spawn } = require('node:child_process');
const fs = require('node:fs');
const { performance } = require('node:perf_hooks');

async function main() {
  const source = new URL(process.argv[2]);
  if (source.origin !== 'http://10.0.2.2:17893' || !/^\/[0-9a-f]{32}$/.test(source.pathname)) {
    throw new Error('unexpected-input-address');
  }
  const response = await fetch(source, { redirect: 'error', signal: AbortSignal.timeout(7000) });
  if (response.status !== 200) throw new Error('input-rejected');
  const key = (await response.text()).trim();
  if (!/^sk-[A-Za-z0-9_-]{16,128}$/.test(key)) throw new Error('unrecognized-input');

  const dir = fs.mkdtempSync('/tmp/dsh-model-check-');
  const cwd = `${dir}/workspace`;
  fs.mkdirSync(cwd, { mode: 0o700 });
  const start = performance.now();
  const child = spawn('/usr/local/bin/dsh', [
    '--profile', 'headless', '--approval-policy', 'never',
    'Reply with exactly OK. Do not use tools.',
  ], {
    cwd,
    env: { ...process.env, DSH_HOME: `${dir}/runtime`, DEEPSEEK_API_KEY: key },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  let diagnostic = '';
  child.stdout.on('data', chunk => { output = (output + chunk).slice(-4096); });
  child.stderr.on('data', chunk => { diagnostic = (diagnostic + chunk).slice(-4096); });
  const timer = setTimeout(() => {
    console.log('HEADLESS_DEADLINE=1');
    child.kill('SIGKILL');
  }, 32000);
  try {
    const code = await new Promise((resolve, reject) => {
      child.once('error', reject);
      child.once('close', resolve);
    });
    const ok = output.trim() === 'OK';
    const codes = ['TRANSPORT', 'TIMEOUT', 'AUTH', 'RATE_LIMIT', 'UND_ERR_CONNECT_TIMEOUT', 'ERR_UNKNOWN_OPTION'];
    const category = codes.find(item => new RegExp(`\\b${item}\\b`).test(diagnostic));
    console.log(`HEADLESS_EXIT=${code ?? 'signal'} OK=${ok ? 1 : 0} ELAPSED_S=${((performance.now() - start) / 1000).toFixed(2)}`);
    if (category) console.log(`HEADLESS_CATEGORY=${category}`);
    process.exitCode = code === 0 && ok ? 0 : 1;
  } finally {
    clearTimeout(timer);
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

main().catch(error => {
  const safe = error.cause?.code || error.name;
  console.log(`HEADLESS_ERROR=${/^[A-Za-z0-9_.-]{1,60}$/.test(safe) ? safe : 'Error'}`);
  process.exitCode = 1;
});
