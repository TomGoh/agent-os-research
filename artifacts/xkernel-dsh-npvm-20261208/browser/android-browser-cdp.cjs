const { execFileSync } = require('node:child_process');

const adb = ['-s', '10.42.27.18:5555'];
const origin = 'http://127.0.0.1:13080';

async function browserPage(action, { browser = 'chrome' } = {}) {
  let socketName = 'chrome_devtools_remote';
  if (browser === 'via') {
    const pid = execFileSync('adb', [...adb, 'shell', '-T', 'pidof', 'mark.via.gp'], { encoding: 'utf8', timeout: 5000 }).trim();
    if (!/^\d+$/.test(pid)) throw new Error('Could not uniquely identify the Via process');
    socketName = `webview_devtools_remote_${pid}`;
  }
  const port = execFileSync('adb', [...adb, 'forward', 'tcp:0', `localabstract:${socketName}`], {
    encoding: 'utf8', timeout: 5000,
  }).trim();
  const openSockets = [];
  try {
    const targets = await fetch(`http://127.0.0.1:${port}/json/list`, { signal: AbortSignal.timeout(5000) }).then(r => r.json());
    for (const target of targets) {
      if (target.type !== 'page' || !target.url.startsWith(`${origin}/`)) continue;
      const url = new URL(target.webSocketDebuggerUrl);
      if (url.origin !== `ws://127.0.0.1:${port}`) continue;
      const socket = new WebSocket(url);
      openSockets.push(socket);
      await new Promise((resolve, reject) => {
        socket.addEventListener('open', resolve, { once: true });
        socket.addEventListener('error', () => reject(new Error('CDP connection failed')), { once: true });
      });
      const pending = new Map();
      const events = new Map();
      let seq = 0;
      socket.addEventListener('message', ({ data }) => {
        const reply = JSON.parse(data);
        pending.get(reply.id)?.(reply);
        if (reply.method) events.get(reply.method)?.(reply.params);
      });
      const call = (method, params) => new Promise((resolve, reject) => {
        const id = ++seq;
        const deadline = setTimeout(() => { pending.delete(id); reject(new Error(`${method} timed out`)); }, 4500);
        pending.set(id, reply => {
          pending.delete(id);
          clearTimeout(deadline);
          if (reply.error) reject(new Error(`${method} failed`));
          else resolve(reply.result);
        });
        socket.send(JSON.stringify({ id, method, params }));
      });
      const evaluate = async expression => {
        const result = await call('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true });
        if (result.exceptionDetails) throw new Error('Browser DOM read failed');
        return result.result.value;
      };
      if (await evaluate('document.visibilityState === "visible"')) {
        const on = (method, handler) => events.set(method, handler);
        return await action({ call, evaluate, on });
      }
    }
    throw new Error('No visible Android DSH browser tab');
  } finally {
    for (const socket of openSockets) socket.close();
    execFileSync('adb', [...adb, 'forward', '--remove', `tcp:${port}`], { timeout: 5000, stdio: 'ignore' });
  }
}

module.exports = { browserPage };
