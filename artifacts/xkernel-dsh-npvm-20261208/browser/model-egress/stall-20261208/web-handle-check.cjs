async function main() {
  const response = await fetch('http://127.0.0.1:9229/json/list', { signal: AbortSignal.timeout(3000) });
  const targets = await response.json();
  const url = new URL(targets[0].webSocketDebuggerUrl);
  if (url.origin !== 'ws://127.0.0.1:9229') throw new Error('unexpected-debugger');
  const socket = new WebSocket(url);
  let sequence = 0;
  const pending = new Map();
  socket.addEventListener('message', e => {
    const reply = JSON.parse(e.data);
    pending.get(reply.id)?.(reply.result?.result?.value);
  });
  const evaluate = expression => new Promise(resolve => {
    const id = ++sequence;
    const deadline = setTimeout(() => { pending.delete(id); resolve(undefined); }, 2400);
    pending.set(id, value => { clearTimeout(deadline); pending.delete(id); resolve(value); });
    socket.send(JSON.stringify({ id, method: 'Runtime.evaluate', params: { expression, returnByValue: true } }));
  });
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  await evaluate(`(() => {
    const h = process._getActiveHandles().find(h => typeof h.address === 'function' && h.address()?.port === 3086 && h.listening);
    if (!h) return false;
    const m = { h, connections: 0, requests: 0, accepted: [] };
    m.onConnection = s => { m.connections++; m.accepted.push(s); };
    m.onRequest = () => { m.requests++; };
    h.on('connection', m.onConnection);
    h.on('request', m.onRequest);
    globalThis.__dshWebPortObservation = m;
    return true;
  })()`);
  const snapshot = `(() => {
    const m = globalThis.__dshWebPortObservation;
    if (!m) return [0, 0, 0, 0, 0, 0];
    return [Number(m.h.listening), m.h._connections ?? 0, m.connections, m.requests,
      m.accepted.reduce((n, s) => n + s.bytesRead, 0),
      m.accepted.reduce((n, s) => n + s.bytesWritten, 0)];
  })()`;
  for (let n = 0; n < 5; n++) {
    const values = await evaluate(snapshot);
    if (Array.isArray(values) && values.every(Number.isSafeInteger)) console.log(`WEB_HANDLES=${values.join(',')}`);
    else console.log('WEB_HANDLES=no-response');
    await new Promise(resolve => setTimeout(resolve, 1000));
  }
  await evaluate(`(() => {
    const m = globalThis.__dshWebPortObservation;
    if (m) {
      m.h.off('connection', m.onConnection);
      m.h.off('request', m.onRequest);
      delete globalThis.__dshWebPortObservation;
    }
    setTimeout(() => process.getBuiltinModule('node:inspector').close(), 250).unref();
    return true;
  })()`);
  socket.close();
}

const deadline = setTimeout(() => process.exit(1), 25000);
main().catch(() => console.log('WEB_HANDLES=inspector-unavailable')).finally(() => clearTimeout(deadline));
