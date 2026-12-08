const { basename } = require('node:path');

async function probe() {
  const targets = await fetch('http://127.0.0.1:9229/json/list', { signal: AbortSignal.timeout(3500) }).then(r => r.json());
  const url = new URL(targets[0].webSocketDebuggerUrl);
  if (url.protocol !== 'ws:' || url.hostname !== '127.0.0.1' || url.port !== '9229') throw new Error('unexpected debugger address');
  const ws = new WebSocket(url);
  const scripts = new Map();
  const safe = (value) => /^[A-Za-z0-9_.$:/<> -]{1,100}$/.test(value) ? value : '(unknown)';
  const timeout = setTimeout(() => {
    console.log('INSPECTOR did not report a paused stack');
    if (ws.readyState === 1) { ws.send(JSON.stringify({ id: 3, method: 'Debugger.resume' })); ws.close(); }
  }, 6500);
  ws.onopen = () => {
    console.log('INSPECTOR local socket ready');
    ws.send(JSON.stringify({ id: 1, method: 'Debugger.enable' }));
  };
  ws.onmessage = ({ data }) => {
    const event = JSON.parse(data);
    if (event.method === 'Debugger.scriptParsed') scripts.set(event.params.scriptId, basename(event.params.url ?? ''));
    if (event.id === 1) ws.send(JSON.stringify({ id: 2, method: 'Debugger.pause' }));
    if (event.method === 'Debugger.paused') {
      for (const frame of event.params.callFrames.slice(0, 12)) {
        const location = frame.location;
        console.log(`STACK ${safe(frame.functionName)} ${safe(scripts.get(location.scriptId) ?? basename(frame.url ?? ''))} ${location.lineNumber + 1}`);
      }
      ws.send(JSON.stringify({ id: 3, method: 'Debugger.resume' }));
    }
    if (event.id === 3) { clearTimeout(timeout); ws.close(); }
  };
  ws.onerror = () => { clearTimeout(timeout); console.log('INSPECTOR local socket error'); };
}

probe().catch(error => console.log(`INSPECTOR unavailable ${/^[A-Za-z0-9_-]+$/.test(error.name) ? error.name : 'Error'}`));
