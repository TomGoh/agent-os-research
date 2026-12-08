import { createHash } from 'node:crypto';
import { createReadStream } from 'node:fs';
import { mkdir, mkdtemp, readFile, rename, rm, stat } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join, posix } from 'node:path';
import { Readable, Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { createGunzip } from 'node:zlib';

export const cliPath = 'node_modules/@deepseek-ai/dsh/lib/bin.js';
export const releaseAsset = 'agentos-dsh-linux-arm64.tar.gz';
const manifestName = 'agentos-release.json';
const apiHosts = new Set(['api.github.com']);
const assetHosts = new Set([
  'github.com', 'release-assets.githubusercontent.com', 'objects.githubusercontent.com',
]);
const maxAssetBytes = 384 * 1024 * 1024;
const maxExtractBytes = 1024 * 1024 * 1024;
const maxApiBytes = 512 * 1024;
const sha1 = /^[0-9a-f]{40}$/;
const sha256 = /^[0-9a-f]{64}$/;
const versionTag = /^[0-9A-Za-z][0-9A-Za-z._-]{0,127}$/;

export class UpdateError extends Error {
  constructor(code) {
    super(code);
    this.code = code;
  }
}

export function releaseSelection(repository, ref) {
  const match = /^https:\/\/github\.com\/([A-Za-z0-9][A-Za-z0-9-]{0,38})\/([A-Za-z0-9_.-]{1,100})\/?$/.exec(repository);
  const name = match?.[2].replace(/\.git$/, '');
  if (!name || name === '.' || name === '..' || !versionTag.test(ref)) {
    throw new UpdateError('BAD_REQUEST');
  }
  return { repo: `${match[1]}/${name}`, ref };
}

async function getUrl(fetcher, url, hosts, signal, headers = {}) {
  for (let hops = 0; hops < 5; hops++) {
    if (url.protocol !== 'https:' || url.port || url.username || url.password
        || !hosts.has(url.hostname)) {
      throw new UpdateError('VERIFY_FAILED');
    }
    let response;
    try {
      response = await fetcher(url, {
        redirect: 'manual', signal, headers: { 'user-agent': 'Agent-OS-Guest', ...headers },
      });
    } catch {
      throw new UpdateError('DOWNLOAD_FAILED');
    }
    if (![301, 302, 303, 307, 308].includes(response.status)) return response;
    await response.body?.cancel().catch(() => {});
    const location = response.headers.get('location');
    if (!location) break;
    url = new URL(location, url);
  }
  throw new UpdateError('VERIFY_FAILED');
}

async function apiJson(fetcher, path, signal) {
  const response = await getUrl(fetcher, new URL(path, 'https://api.github.com'), apiHosts, signal, {
    accept: 'application/vnd.github+json',
  });
  if (!response.ok || !response.body) {
    await response.body?.cancel().catch(() => {});
    throw new UpdateError(response.status === 404 ? 'MISSING_RELEASE' : 'DOWNLOAD_FAILED');
  }
  let length = 0;
  const chunks = [];
  for await (const chunk of response.body) {
    length += chunk.length;
    if (length > maxApiBytes) throw new UpdateError('VERIFY_FAILED');
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks, length).toString('utf8'));
  } catch {
    throw new UpdateError('VERIFY_FAILED');
  }
}

async function openAsset(fetcher, url, length, expected, signal) {
  const response = await getUrl(fetcher, url, assetHosts, signal);
  if (!response.ok || !response.body) {
    await response.body?.cancel().catch(() => {});
    throw new UpdateError('DOWNLOAD_FAILED');
  }
  const digest = createHash('sha256');
  let bytes = 0;
  const verify = new Transform({
    transform(chunk, _encoding, next) {
      bytes += chunk.length;
      if (bytes > length) return next(new UpdateError('VERIFY_FAILED'));
      digest.update(chunk);
      return next(null, chunk);
    },
    flush(next) {
      if (bytes !== length || digest.digest('hex') !== expected) return next(new UpdateError('VERIFY_FAILED'));
      return next();
    },
  });
  return [Readable.fromWeb(response.body), verify];
}

export function getTar(npmPath) {
  return createRequire(join(npmPath, 'package.json'))('tar');
}

export async function unpackRelease(tar, archive, directory, commit, ref, signal) {
  let produced = 0;
  let expanded = 0;
  let rejected = false;
  const paths = new Set();
  try {
    const extractor = tar.x({
      cwd: directory, strict: true, noChmod: true, preserveOwner: false,
      filter(path, entry) {
        if (rejected) return false;
        const normalized = posix.normalize(path);
        const relative = normalized.replace(/\/$/, '');
        if (path === './' && entry.type === 'Directory') return false;
        if (posix.isAbsolute(path) || path.split('/').includes('..') || /[\\\x00-\x1f\x7f]/.test(path)
            || relative === '.' || !relative || paths.has(relative)
            || !['File', 'Directory'].includes(entry.type)
            || (entry.mode & 0o7000)) {
          rejected = true;
          return false;
        }
        paths.add(relative);
        produced += entry.size;
        if (paths.size > 150000 || produced > maxExtractBytes) {
          rejected = true;
          return false;
        }
        return true;
      },
    });
    const input = typeof archive === 'string' ? [createReadStream(archive)] : archive;
    await pipeline(...input, createGunzip(), new Transform({
      transform(chunk, _encoding, next) {
        expanded += chunk.length;
        if (expanded > maxExtractBytes + 128 * 1024 * 1024) {
          return next(new UpdateError('VERIFY_FAILED'));
        }
        return next(null, chunk);
      },
    }), extractor, { signal });
    if (rejected) throw new UpdateError('VERIFY_FAILED');
    const manifestPath = join(directory, manifestName);
    if ((await stat(manifestPath)).size > 4096 || !(await stat(join(directory, cliPath))).isFile()) {
      throw new UpdateError('INCOMPATIBLE');
    }
    const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
    if (manifest.schema !== 1 || manifest.platform !== 'linux-arm64-glibc'
        || manifest.commit !== commit || manifest.tag !== ref) {
      throw new UpdateError('INCOMPATIBLE');
    }
  } catch (error) {
    if (error instanceof UpdateError) throw error;
    if (error.code === 'ENOSPC') throw new UpdateError('NO_SPACE');
    if (signal?.aborted) throw new UpdateError('DOWNLOAD_FAILED');
    throw new UpdateError('VERIFY_FAILED');
  }
}

export async function stageRelease(selection, store, tar, fetcher = fetch, cancellation) {
  const { repo, ref } = selection;
  const timeout = AbortSignal.timeout(10 * 60 * 1000);
  const signal = cancellation ? AbortSignal.any([timeout, cancellation]) : timeout;
  const repoUrl = `/repos/${repo}`;
  const tag = encodeURIComponent(ref);
  const release = await apiJson(fetcher, `${repoUrl}/releases/tags/${tag}`, signal);
  const asset = Array.isArray(release.assets) && release.assets.find(({ name }) => name === releaseAsset);
  if (release.tag_name !== ref || release.draft !== false || !asset || asset.state !== 'uploaded') {
    throw new UpdateError('MISSING_RELEASE');
  }
  const id = typeof asset.digest === 'string' && asset.digest.startsWith('sha256:') && asset.digest.slice(7);
  if (!id || !sha256.test(id) || !Number.isSafeInteger(asset.size) || asset.size <= 0 || asset.size > maxAssetBytes) {
    throw new UpdateError('VERIFY_FAILED');
  }
  const url = new URL(`https://github.com/${repo}/releases/download/${tag}/${releaseAsset}`);
  const expectedSuffix = `/releases/download/${tag}/${releaseAsset}`;
  if (typeof asset.browser_download_url !== 'string' || !URL.canParse(asset.browser_download_url)) {
    throw new UpdateError('VERIFY_FAILED');
  }
  const original = new URL(asset.browser_download_url);
  if (original.origin !== url.origin || original.username || original.password
      || original.hash || original.search || !original.pathname.endsWith(expectedSuffix)
      || original.pathname.slice(0, -expectedSuffix.length).toLowerCase() !== `/${repo.toLowerCase()}`) {
    throw new UpdateError('VERIFY_FAILED');
  }
  const revision = await apiJson(fetcher, `${repoUrl}/commits/${tag}`, signal);
  if (!sha1.test(revision.sha)) throw new UpdateError('VERIFY_FAILED');

  await mkdir(store, { mode: 0o700, recursive: true });
  const staging = await mkdtemp(join(store, '.incoming-'));
  try {
    const payload = join(staging, 'payload');
    await mkdir(payload, { mode: 0o700 });
    // Extract into a private staging directory while reading the release. The
    // candidate is never used before the full compressed stream is verified.
    const archive = await openAsset(fetcher, url, asset.size, id, signal);
    await unpackRelease(tar, archive, payload, revision.sha, ref, signal);
    const installation = join(store, id);
    let created = false;
    try {
      await rename(payload, installation);
      created = true;
    } catch (error) {
      if (!['EEXIST', 'ENOTEMPTY'].includes(error.code)
          || (await stat(join(installation, cliPath)).catch(() => null))?.isFile() !== true) throw error;
    }
    return { id, installation, tag: ref, commit: revision.sha, created };
  } finally {
    await rm(staging, { recursive: true, force: true });
  }
}
