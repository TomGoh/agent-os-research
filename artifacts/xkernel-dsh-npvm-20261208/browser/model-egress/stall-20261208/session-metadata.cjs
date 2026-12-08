// Extract only transport/progress fields inside the Guest. Never emit event text.
const fs = require('node:fs');
const path = require('node:path');
const zlib = require('node:zlib');

const root = '/root/.dsh/sessions';
const filenames = [];
function walk(directory, depth) {
  if (depth > 3 || filenames.length > 100) return;
  for (const file of fs.readdirSync(directory, { withFileTypes: true })) {
    const name = path.join(directory, file.name);
    if (depth === 0 && !file.name.toLowerCase().includes('unixbench')) continue;
    if (file.isDirectory()) walk(name, depth + 1);
    else if (file.isFile() && file.name === 'session.v4.jsonl.zstd') {
      const stat = fs.statSync(name);
      if (stat.size < 8 * 1024 * 1024) filenames.push({ name, modified: stat.mtimeMs });
    }
  }
}

const allowed = new Set(['step/start','step/end','request/context','llm/retry','llm/retry-started','turn/start','turn/end','assistant/attempt','assistant/message']);
const safe = value => typeof value === 'string' && /^[A-Za-z0-9_./-]{1,90}$/.test(value);
console.log('SESSION_METADATA_BEGIN');
try {
  walk(root, 0);
  filenames.sort((a,b) => b.modified - a.modified);
  console.log(`Matching session logs: ${filenames.length}`);
  if (filenames.length) {
    const bytes = zlib.zstdDecompressSync(fs.readFileSync(filenames[0].name), { maxOutputLength: 16 * 1024 * 1024 });
    const events = [];
    for (const line of bytes.toString('utf8').split('\n')) {
      let event;
      try { event = JSON.parse(line); } catch { continue; }
      if (!allowed.has(event?.type)) continue;
      const row = { type: event.type, seq: event.seq, time: event.time };
      const data = event.data ?? {};
      if (event.type === 'request/context') {
        if (safe(data.provider)) row.provider = data.provider;
        if (safe(data.model)) row.model = data.model;
      }
      if (event.type === 'llm/retry') {
        for (const key of ['retry','maxRetries','delayMs']) if (Number.isFinite(data[key])) row[key] = data[key];
        if (safe(data.failure?.code)) row.code = data.failure.code;
        if (Number.isFinite(data.failure?.status)) row.status = data.failure.status;
      }
      if (event.type === 'turn/end') {
        if (safe(data.reason?.kind)) row.kind = data.reason.kind;
        if (safe(data.reason?.error?.code)) row.code = data.reason.error.code;
        if (Number.isFinite(data.reason?.error?.status)) row.status = data.reason.error.status;
      }
      events.push(row);
    }
    for (const row of events.slice(-20)) console.log(JSON.stringify(row));
  }
} catch (error) {
  console.log(`Metadata probe failed: ${safe(error.code) ? error.code : 'Error'}`);
}
console.log('SESSION_METADATA_END');
