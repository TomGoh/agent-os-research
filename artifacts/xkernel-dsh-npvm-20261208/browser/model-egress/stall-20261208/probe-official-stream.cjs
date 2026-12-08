const { performance } = require('node:perf_hooks');

async function main() {
  const local = new URL(process.argv[2]);
  if (local.origin !== 'http://10.0.2.2:17893' || !/^\/[0-9a-f]{32}$/.test(local.pathname)) {
    throw new Error('invalid private test URL');
  }
  const bridge = await fetch(local, { redirect: 'error', signal: AbortSignal.timeout(8000) });
  if (bridge.status !== 200) throw new Error('private input request rejected');
  const key = (await bridge.text()).trim();
  if (!/^sk-[A-Za-z0-9_-]{16,128}$/.test(key)) throw new Error('unrecognized key');
  const start = performance.now();
  const timing = () => ((performance.now() - start) / 1000).toFixed(2);
  const response = await fetch('https://api.deepseek.com/anthropic/v1/messages', {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(22000),
    headers: { 'accept': 'text/event-stream', 'content-type': 'application/json',
      'anthropic-version': '2023-06-01', 'authorization': `Bearer ${key}`, 'x-api-key': key },
    body: JSON.stringify({ model: 'deepseek-flash', stream: true, max_tokens: 16,
      thinking: { type: 'disabled' }, messages: [{ role: 'user', content: 'Reply with OK.' }] }),
  });
  console.log(`GUEST_OFFICIAL_HTTP=${response.status} headers_s=${timing()}`);
  if (!response.ok) {
    await response.body?.cancel();
    process.exitCode = 1;
    return;
  }
  const decoder = new TextDecoder();
  let pending = '';
  let delta = false;
  for await (const chunk of response.body) {
    pending += decoder.decode(chunk, { stream: true });
    if (pending.length > 65536) throw new Error('unframed stream');
    let end;
    while ((end = pending.indexOf('\n')) !== -1) {
      const line = pending.slice(0, end).trim();
      pending = pending.slice(end + 1);
      if (!delta && line === 'event: content_block_delta') {
        delta = true;
        console.log(`GUEST_FIRST_DELTA_S=${timing()}`);
      }
      if (line === 'event: message_stop') {
        console.log(`GUEST_STREAM_STOP_S=${timing()}`);
        if (!delta) process.exitCode = 1;
        return;
      }
    }
  }
  throw new Error('missing terminal stream event');
}

main().catch(error => {
  const name = error.cause?.code || error.name;
  console.log(`GUEST_STREAM_ERROR=${/^[A-Za-z0-9_.-]{1,60}$/.test(name) ? name : 'Error'}`);
  process.exitCode = 1;
});
