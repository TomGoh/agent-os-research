const fs = require('node:fs');
const path = require('node:path');
const { createHash } = require('node:crypto');
const { zstdDecompressSync } = require('node:zlib');

const root = '/root/.dsh/sessions';
const promptHash = '770dd87097223db070c915c67b8c89c662faa76147433a2d173eb900ae2eed56';
const allowed = new Set(['turn/start', 'step/start', 'llm/retry', 'assistant/attempt', 'assistant/message', 'step/end', 'turn/end']);

function sessionFiles() {
  const results = [];
  for (const project of fs.readdirSync(root, { withFileTypes: true })) {
    if (!project.isDirectory() || !project.name.toLowerCase().includes('unixbench')) continue;
    const directory = path.join(root, project.name);
    for (const session of fs.readdirSync(directory, { withFileTypes: true })) {
      if (!session.isDirectory()) continue;
      const file = path.join(directory, session.name, 'session.v4.jsonl.zstd');
      const stat = fs.statSync(file, { throwIfNoEntry: false });
      if (stat?.isFile() && stat.size < 8 * 1024 * 1024) results.push({ file, modified: stat.mtimeMs });
    }
  }
  return results.sort((a, b) => b.modified - a.modified);
}

function textOf(message) {
  const blocks = message?.content;
  if (!Array.isArray(blocks)) return '';
  return blocks.filter(b => b.type === 'text' && typeof b.text === 'string').map(b => b.text).join('').trim();
}

function summarize(log) {
  const result = [];
  let start = null;
  let matching = null;
  for (const event of log) {
    if (event.type === 'turn/start') {
      start = event;
      matching = null;
    }
    if (event.type === 'user/message' && event.data?.source?.kind === 'user') {
      const digest = createHash('sha256').update(textOf(event.data)).digest('hex');
      if (digest === promptHash) {
        matching = { seq: event.seq, startSeq: start?.seq, turn: start?.data?.turn, now: event.time, assistantChars: 0, retries: [], end: 'running' };
        result.push(matching);
      }
    }
    if (!matching || !allowed.has(event.type)) continue;
    if (event.type === 'assistant/message' && event.data?.interrupted !== true) {
      matching.assistantChars += textOf(event.data?.message ?? event.data).length;
    }
    if (event.type === 'llm/retry') {
      const code = event.data?.failure?.code;
      if (typeof code === 'string' && /^[A-Z0-9_]{1,45}$/.test(code)) matching.retries.push(code);
    }
    if (event.type === 'turn/end') {
      const end = event.data?.reason?.kind;
      matching.end = typeof end === 'string' && /^[a-z-]{1,25}$/.test(end) ? end : 'unknown';
      matching.finishedSeq = event.seq;
      matching.elapsedMs = event.time - matching.now;
      matching = null;
    }
  }
  return result.slice(-5);
}

try {
  const latest = sessionFiles().at(0);
  if (!latest) throw new Error('Missing UnixBench session');
  const contents = zstdDecompressSync(fs.readFileSync(latest.file), { maxOutputLength: 20 * 1024 * 1024 }).toString('utf8');
  const log = contents.trimEnd().split('\n').map(line => JSON.parse(line));
  const result = { lastSeq: log.at(-1)?.seq, matchingTurns: summarize(log) };
  console.log(`BROWSER_TURN_RESULT=${JSON.stringify(result)}`);
} catch (error) {
  console.log(`BROWSER_TURN_ERROR=${error.name}`);
  process.exitCode = 1;
}
