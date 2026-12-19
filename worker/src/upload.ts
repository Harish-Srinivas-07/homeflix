import { HttpError } from './http';
import type {
  CompletedPartRecord,
  Env,
  ItemKind,
  JobRow,
  LinkInspectionResult,
} from './types';

const DEFAULT_PART_SIZE_BYTES = 16 * 1024 * 1024; // 16 MiB
const DEFAULT_MAX_PARTS_PER_STEP = 3;
const DEFAULT_MAX_STEP_DURATION_MS = 15_000;
const MAX_NON_RANGE_BYTES = 150 * 1024 * 1024; // 150 MiB
const LEASE_TTL_SECONDS = 45;
const MAX_PART_RETRIES = 3;
const MAX_REDIRECT_HOPS = 5;

export interface StepUploadOptions {
  maxParts?: number;
  maxDurationMs?: number;
}

function isDisallowedIpv4Uint32(ip: number): boolean {
  const a = (ip >>> 24) & 0xff;
  const b = (ip >>> 16) & 0xff;
  if (a === 0 || a === 10 || a === 127) return true; // 0.0.0.0/8, 10/8, 127/8
  if (a === 100 && b >= 64 && b <= 127) return true; // CGNAT 100.64.0.0/10
  if (a === 169 && b === 254) return true; // Link-local & metadata 169.254.0.0/16
  if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
  if (a === 192 && b === 168) return true; // 192.168.0.0/16
  if (a >= 224) return true; // Multicast & reserved
  return false;
}

function parseIpv4Part(part: string): number | null {
  if (/^0x[0-9a-f]+$/i.test(part)) return Number.parseInt(part, 16);
  if (/^0[0-7]+$/.test(part)) return Number.parseInt(part, 8);
  if (/^\d+$/.test(part)) return Number.parseInt(part, 10);
  return null;
}

function parseIpv4Loose(host: string): number | null {
  const parts = host.split('.');
  if (parts.length < 1 || parts.length > 4) return null;
  const nums: number[] = [];
  for (const p of parts) {
    const n = parseIpv4Part(p);
    if (n === null || !Number.isFinite(n) || n < 0) return null;
    nums.push(n);
  }
  if (nums.length === 1) return nums[0] <= 0xffffffff ? nums[0] >>> 0 : null;
  if (nums.length === 2) {
    if (nums[0] > 0xff || nums[1] > 0xffffff) return null;
    return (((nums[0] << 24) | nums[1]) >>> 0);
  }
  if (nums.length === 3) {
    if (nums[0] > 0xff || nums[1] > 0xff || nums[2] > 0xffff) return null;
    return (((nums[0] << 24) | (nums[1] << 16) | nums[2]) >>> 0);
  }
  if (nums.some((n) => n > 0xff)) return null;
  return (((nums[0] << 24) | (nums[1] << 16) | (nums[2] << 8) | nums[3]) >>> 0);
}

function expandIpv6(raw: string): number[] | null {
  let addr = raw.toLowerCase();
  // Strip IPv4 dotted tail if present (e.g. ::ffff:127.0.0.1).
  const lastColon = addr.lastIndexOf(':');
  if (lastColon >= 0 && addr.slice(lastColon + 1).includes('.')) {
    const v4 = parseIpv4Loose(addr.slice(lastColon + 1));
    if (v4 === null) return null;
    const hi = ((v4 >>> 16) & 0xffff).toString(16);
    const lo = (v4 & 0xffff).toString(16);
    addr = `${addr.slice(0, lastColon + 1)}${hi}:${lo}`;
  }

  const halves = addr.split('::');
  if (halves.length > 2) return null;
  const parseGroups = (s: string) => (s ? s.split(':') : []);
  const left = parseGroups(halves[0]);
  const right = halves.length === 2 ? parseGroups(halves[1]) : [];
  if (halves.length === 1 && left.length !== 8) return null;
  const missing = 8 - (left.length + right.length);
  if (missing < 0) return null;
  const groups = [
    ...left,
    ...Array<string>(halves.length === 2 ? missing : 0).fill('0'),
    ...right,
  ];
  if (groups.length !== 8) return null;
  const out: number[] = [];
  for (const g of groups) {
    if (!/^[0-9a-f]{1,4}$/.test(g)) return null;
    out.push(Number.parseInt(g, 16));
  }
  return out;
}

function isDisallowedHost(hostname: string): boolean {
  const host = hostname.toLowerCase().replace(/^\[|\]$/g, '').replace(/\.+$/, '');
  if (!host) return true;
  if (
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal') ||
    host === 'metadata.google.internal'
  ) {
    return true;
  }

  // IPv6 (including IPv4-mapped ::ffff:a.b.c.d / ::ffff:7f00:1)
  if (host.includes(':')) {
    const groups = expandIpv6(host);
    if (!groups) return true;
    const allZero = groups.slice(0, 7).every((g) => g === 0);
    if (allZero && (groups[7] === 0 || groups[7] === 1)) return true; // :: or ::1
    if ((groups[0] & 0xfe00) === 0xfc00) return true; // fc00::/7 ULA
    if ((groups[0] & 0xffc0) === 0xfe80) return true; // fe80::/10 link-local
    if ((groups[0] & 0xff00) === 0xff00) return true; // ff00::/8 multicast
    // IPv4-mapped (::ffff:0:0/96) or IPv4-compatible (::/96)
    const isMapped =
      groups.slice(0, 5).every((g) => g === 0) &&
      (groups[5] === 0xffff || groups[5] === 0);
    if (isMapped) {
      const v4 = (((groups[6] << 16) | groups[7]) >>> 0);
      return isDisallowedIpv4Uint32(v4);
    }
    return false;
  }

  const v4 = parseIpv4Loose(host);
  if (v4 !== null) {
    return isDisallowedIpv4Uint32(v4);
  }
  return false;
}

export function assertValidHttpUrl(rawUrl: string): URL {
  let parsed: URL;
  try {
    parsed = new URL(rawUrl.trim());
  } catch {
    throw new HttpError(400, 'Invalid source URL', 'invalid_url');
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new HttpError(400, 'Source URL must use http or https', 'invalid_url');
  }
  if (parsed.username || parsed.password) {
    throw new HttpError(400, 'Source URL must not contain credentials', 'invalid_url');
  }
  if (isDisallowedHost(parsed.hostname)) {
    throw new HttpError(
      400,
      'Source URL host is not allowed (private, loopback, or metadata address)',
      'invalid_url',
    );
  }
  return parsed;
}

async function safeFetch(
  rawUrl: string,
  init: RequestInit,
  maxRedirects = MAX_REDIRECT_HOPS,
): Promise<Response> {
  let current = assertValidHttpUrl(rawUrl);
  for (let hop = 0; hop <= maxRedirects; hop++) {
    const resp = await fetch(current.toString(), {
      ...init,
      redirect: 'manual',
    });
    if (resp.status >= 300 && resp.status < 400) {
      const location = resp.headers.get('Location');
      await resp.body?.cancel();
      if (!location) {
        return resp;
      }
      if (hop >= maxRedirects) {
        throw new HttpError(400, 'Too many redirects from source URL', 'too_many_redirects');
      }
      current = assertValidHttpUrl(new URL(location, current).toString());
      continue;
    }
    return resp;
  }
  throw new HttpError(400, 'Too many redirects from source URL', 'too_many_redirects');
}

function parseContentRangeTotal(header: string | null): number | null {
  if (!header) return null;
  const match = /^bytes\s+\d+-\d+\/(\d+|\*)$/i.exec(header.trim());
  if (!match || match[1] === '*') return null;
  const total = Number.parseInt(match[1], 10);
  return Number.isFinite(total) && total > 0 ? total : null;
}

/**
 * Inspect top-level ISO BMFF / MP4 box headers in the first few kilobytes to
 * detect whether `moov` appears before `mdat` (faststart) or after.
 */
export function detectMp4FaststartHint(
  bytes: Uint8Array,
): 'ok' | 'moov_after_mdat' | 'unknown' {
  if (bytes.byteLength < 12) return 'unknown';
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const decoder = new TextDecoder('ascii');
  let offset = 0;
  let sawFtyp = false;

  while (offset + 8 <= bytes.byteLength) {
    const size32 = view.getUint32(offset, false);
    const boxType = decoder.decode(bytes.subarray(offset + 4, offset + 8));

    if (offset === 0 && boxType !== 'ftyp') {
      return 'unknown';
    }
    if (boxType === 'ftyp') sawFtyp = true;
    if (boxType === 'moov') return 'ok';
    if (boxType === 'mdat') return sawFtyp ? 'moov_after_mdat' : 'unknown';

    let boxSize = size32;
    if (size32 === 1) {
      if (offset + 16 > bytes.byteLength) break;
      const hi = view.getUint32(offset + 8, false);
      const lo = view.getUint32(offset + 12, false);
      boxSize = hi * 2 ** 32 + lo;
    } else if (size32 === 0) {
      break;
    }
    if (boxSize < 8) break;
    offset += boxSize;
  }

  return 'unknown';
}

export async function inspectSourceUrl(rawUrl: string): Promise<LinkInspectionResult> {
  const url = assertValidHttpUrl(rawUrl);

  let headResp: Response | null = null;
  try {
    headResp = await safeFetch(url.toString(), {
      method: 'HEAD',
    });
  } catch (err) {
    if (err instanceof HttpError) throw err;
    headResp = null;
  }

  let sizeBytes: number | null = null;
  let contentType: string | null = null;
  let acceptRanges = false;
  let status = headResp?.status ?? 0;

  if (headResp && headResp.ok) {
    const lenStr = headResp.headers.get('Content-Length');
    if (lenStr) {
      const parsed = Number.parseInt(lenStr, 10);
      if (Number.isFinite(parsed) && parsed > 0) sizeBytes = parsed;
    }
    contentType = headResp.headers.get('Content-Type');
    const acceptRangesHeader = (headResp.headers.get('Accept-Ranges') ?? '').toLowerCase();
    acceptRanges = acceptRangesHeader
      .split(',')
      .some((token) => token.trim() === 'bytes');
  }

  // Probe the first 4 KB with a Range request to verify actual range support
  // and check MP4 faststart atom ordering.
  let faststartHint: 'ok' | 'moov_after_mdat' | 'unknown' = 'unknown';
  try {
    const probeResp = await safeFetch(url.toString(), {
      method: 'GET',
      headers: {
        Range: 'bytes=0-4095',
        'Accept-Encoding': 'identity',
      },
      cf: {
        cacheEverything: false,
        cacheTtl: -1,
      },
    });
    if (status === 0 || !headResp?.ok) {
      status = probeResp.status;
    }
    if (probeResp.status === 206) {
      acceptRanges = true;
      sizeBytes = sizeBytes ?? parseContentRangeTotal(probeResp.headers.get('Content-Range'));
      contentType = contentType ?? probeResp.headers.get('Content-Type');
      const chunk = new Uint8Array(await probeResp.arrayBuffer());
      faststartHint = detectMp4FaststartHint(chunk);
    } else if (probeResp.ok) {
      acceptRanges = false;
      const lenStr = probeResp.headers.get('Content-Length');
      if (lenStr && sizeBytes === null) {
        const parsed = Number.parseInt(lenStr, 10);
        if (Number.isFinite(parsed) && parsed > 0) sizeBytes = parsed;
      }
      contentType = contentType ?? probeResp.headers.get('Content-Type');
      await probeResp.body?.cancel();
    } else {
      await probeResp.body?.cancel();
    }
  } catch (err) {
    if (err instanceof HttpError) throw err;
    // Leave fallback values from HEAD
  }

  const reachable = status >= 200 && status < 400;
  return {
    url: url.toString(),
    reachable,
    status,
    size_bytes: sizeBytes,
    content_type: contentType,
    accept_ranges: acceptRanges,
    faststart_hint: faststartHint,
  };
}

function parseCompletedParts(raw: string | null | undefined): CompletedPartRecord[] {
  if (!raw) return [];
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed.filter(
      (p): p is CompletedPartRecord =>
        typeof p === 'object' &&
        p !== null &&
        typeof (p as CompletedPartRecord).partNumber === 'number' &&
        typeof (p as CompletedPartRecord).etag === 'string' &&
        typeof (p as CompletedPartRecord).bytes === 'number',
    );
  } catch {
    return [];
  }
}

async function uploadRangePart(
  multipart: R2MultipartUpload,
  partNumber: number,
  url: string,
  start: number,
  end: number,
): Promise<CompletedPartRecord> {
  const expectedLength = end - start + 1;
  let lastError: unknown;
  for (let attempt = 1; attempt <= MAX_PART_RETRIES; attempt++) {
    try {
      const resp = await safeFetch(url, {
        method: 'GET',
        headers: {
          Range: `bytes=${start}-${end}`,
          'Accept-Encoding': 'identity',
        },
        cf: {
          cacheEverything: false,
          cacheTtl: -1,
        },
      });

      const contentLengthHeader = resp.headers.get('Content-Length');
      const contentLength = contentLengthHeader
        ? Number.parseInt(contentLengthHeader, 10)
        : Number.NaN;

      const isValidPartial =
        resp.status === 206 ||
        (resp.status === 200 && start === 0 && contentLength === expectedLength);

      if (!isValidPartial) {
        await resp.body?.cancel();
        throw new Error(
          `Source returned HTTP ${resp.status} for range ${start}-${end} (expected 206)`,
        );
      }

      if (
        Number.isFinite(contentLength) &&
        contentLength > 0 &&
        contentLength !== expectedLength
      ) {
        await resp.body?.cancel();
        throw new Error(
          `Unexpected Content-Length ${contentLength} for range ${start}-${end} (expected ${expectedLength})`,
        );
      }

      if (resp.body && typeof FixedLengthStream === 'function') {
        const fixed = new FixedLengthStream(expectedLength);
        const [uploaded] = await Promise.all([
          multipart.uploadPart(partNumber, fixed.readable),
          resp.body.pipeTo(fixed.writable),
        ]);
        return {
          partNumber,
          etag: uploaded.etag,
          bytes: expectedLength,
        };
      }

      const buffer = new Uint8Array(await resp.arrayBuffer());
      if (buffer.byteLength !== expectedLength) {
        throw new Error(
          `Range body size mismatch for ${start}-${end}: got ${buffer.byteLength}, expected ${expectedLength}`,
        );
      }
      const uploaded = await multipart.uploadPart(partNumber, buffer);
      return {
        partNumber,
        etag: uploaded.etag,
        bytes: buffer.byteLength,
      };
    } catch (err) {
      if (err instanceof HttpError) throw err;
      lastError = err;
      if (attempt < MAX_PART_RETRIES) {
        await new Promise((resolve) => setTimeout(resolve, attempt * 500));
      }
    }
  }
  throw lastError instanceof Error ? lastError : new Error('Range fetch failed');
}

function resolvePartSize(env: Env): number {
  const parsed = Number.parseInt(env.UPLOAD_PART_SIZE_BYTES ?? '', 10);
  // R2 requires each non-final multipart part to be at least 5 MiB.
  if (Number.isFinite(parsed) && parsed >= 5 * 1024 * 1024) {
    return parsed;
  }
  return DEFAULT_PART_SIZE_BYTES;
}

function resolveParallel(env: Env, url: string): number {
  const n = Number.parseInt(env.UPLOAD_PARALLEL ?? '1', 10);
  let p = Number.isFinite(n) ? Math.min(4, Math.max(1, n)) : 1;
  if (/seedr\.cc/i.test(url)) p = Math.min(p, 2); // seedr 429s above ~2
  return p;
}

function slugifySegment(value: string | null | undefined): string {
  if (!value) return '';
  return value
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 48);
}

export function inferR2VideoKey(options: {
  itemId: string;
  kind: ItemKind;
  title?: string | null;
  seriesTitle?: string | null;
  season?: number | null;
  episode?: number | null;
  sourceUrl: string;
  contentType: string | null;
}): string {
  const lowerUrl = options.sourceUrl.split('?')[0].toLowerCase();
  let ext = 'mp4';
  if (lowerUrl.endsWith('.mkv') || options.contentType?.includes('matroska')) {
    ext = 'mkv';
  } else if (lowerUrl.endsWith('.webm') || options.contentType?.includes('webm')) {
    ext = 'webm';
  } else if (lowerUrl.endsWith('.mov') || options.contentType?.includes('quicktime')) {
    ext = 'mov';
  }

  if (options.kind === 'episode') {
    const seriesSlug = slugifySegment(options.seriesTitle ?? options.title);
    const s = options.season !== null && options.season !== undefined
      ? `s${String(options.season).padStart(2, '0')}`
      : '';
    const e = options.episode !== null && options.episode !== undefined
      ? `e${String(options.episode).padStart(2, '0')}`
      : '';
    const epPrefix = s || e ? `${s}${e}-` : '';
    return seriesSlug
      ? `series/${seriesSlug}/${epPrefix}${options.itemId}.${ext}`
      : `series/${epPrefix}${options.itemId}.${ext}`;
  }

  const movieSlug = slugifySegment(options.title);
  return movieSlug
    ? `movies/${movieSlug}-${options.itemId}.${ext}`
    : `movies/${options.itemId}.${ext}`;
}

export type JobWithTitleRow = JobRow & { item_title: string | null };

export async function ensureJobLeasesTable(db: D1Database): Promise<void> {
  await db
    .prepare(
      `CREATE TABLE IF NOT EXISTS job_leases (
        job_id TEXT PRIMARY KEY REFERENCES jobs(id) ON DELETE CASCADE,
        owner TEXT NOT NULL,
        expires_at TEXT NOT NULL
      )`,
    )
    .run();
}

async function tryAcquireJobLease(
  db: D1Database,
  jobId: string,
  owner: string,
): Promise<boolean> {
  await ensureJobLeasesTable(db);
  await db
    .prepare(
      `INSERT INTO job_leases (job_id, owner, expires_at)
       VALUES (?, ?, datetime('now', '+${LEASE_TTL_SECONDS} seconds'))
       ON CONFLICT(job_id) DO UPDATE SET
         owner = excluded.owner,
         expires_at = excluded.expires_at
       WHERE job_leases.expires_at <= datetime('now')`,
    )
    .bind(jobId, owner)
    .run();

  const row = await db
    .prepare('SELECT owner FROM job_leases WHERE job_id = ? LIMIT 1')
    .bind(jobId)
    .first<{ owner: string }>();

  return row?.owner === owner;
}

async function releaseJobLease(
  db: D1Database,
  jobId: string,
  owner?: string,
): Promise<void> {
  await ensureJobLeasesTable(db);
  if (owner) {
    await db
      .prepare('DELETE FROM job_leases WHERE job_id = ? AND owner = ?')
      .bind(jobId, owner)
      .run();
  } else {
    await db.prepare('DELETE FROM job_leases WHERE job_id = ?').bind(jobId).run();
  }
}

export async function getJobWithTitle(
  db: D1Database,
  jobId: string,
): Promise<JobWithTitleRow | null> {
  return db
    .prepare(
      `SELECT j.*, i.title AS item_title
       FROM jobs j
       LEFT JOIN items i ON i.id = j.item_id
       WHERE j.id = ? LIMIT 1`,
    )
    .bind(jobId)
    .first<JobWithTitleRow>();
}

export async function stepUploadJob(
  env: Env,
  jobId: string,
  options: StepUploadOptions = {},
): Promise<JobWithTitleRow | null> {
  const initialJob = await env.DB.prepare('SELECT * FROM jobs WHERE id = ? LIMIT 1')
    .bind(jobId)
    .first<JobRow>();

  if (!initialJob) return null;
  if (initialJob.status === 'completed') {
    return getJobWithTitle(env.DB, jobId);
  }

  const leaseOwner = crypto.randomUUID();
  const acquired = await tryAcquireJobLease(env.DB, jobId, leaseOwner);
  if (!acquired) {
    return getJobWithTitle(env.DB, jobId);
  }

  const startedAt = Date.now();
  const maxParts = Math.max(1, options.maxParts ?? DEFAULT_MAX_PARTS_PER_STEP);
  const maxDurationMs = Math.max(3_000, options.maxDurationMs ?? DEFAULT_MAX_STEP_DURATION_MS);

  try {
    const job = await env.DB.prepare('SELECT * FROM jobs WHERE id = ? LIMIT 1')
      .bind(jobId)
      .first<JobRow>();
    if (!job) return null;
    if (job.status === 'completed') {
      return getJobWithTitle(env.DB, jobId);
    }

    await env.DB.prepare(
      "UPDATE jobs SET status = 'running', error = NULL, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(jobId)
      .run();

    await env.DB.prepare("UPDATE items SET status = 'processing' WHERE id = ?")
      .bind(job.item_id)
      .run();

    const itemRow = await env.DB.prepare(
      'SELECT kind, title, series_title, season, episode, r2_key FROM items WHERE id = ? LIMIT 1',
    )
      .bind(job.item_id)
      .first<{
        kind: ItemKind;
        title: string;
        series_title: string | null;
        season: number | null;
        episode: number | null;
        r2_key: string | null;
      }>();

    // Fast resume path when a multipart upload has already been initialized.
    if (job.r2_upload_id && job.bytes_total !== null && job.bytes_total > 0 && itemRow?.r2_key) {
      await continueMultipartUpload(env, job, itemRow.r2_key, job.bytes_total, {
        maxParts,
        maxDurationMs,
        startedAt,
      });
      return getJobWithTitle(env.DB, jobId);
    }

    const inspection = await inspectSourceUrl(job.source_url);
    if (!inspection.reachable) {
      throw new Error(`Source URL unreachable (HTTP ${inspection.status})`);
    }

    const contentType = inspection.content_type ?? 'video/mp4';
    const r2Key =
      itemRow?.r2_key ||
      inferR2VideoKey({
        itemId: job.item_id,
        kind: itemRow?.kind ?? 'movie',
        title: itemRow?.title,
        seriesTitle: itemRow?.series_title,
        season: itemRow?.season,
        episode: itemRow?.episode,
        sourceUrl: job.source_url,
        contentType,
      });

    await env.DB.prepare('UPDATE items SET r2_key = ? WHERE id = ?')
      .bind(r2Key, job.item_id)
      .run();

    const totalBytes = inspection.size_bytes;
    if (totalBytes !== null) {
      await env.DB.prepare(
        "UPDATE jobs SET bytes_total = ?, updated_at = datetime('now') WHERE id = ?",
      )
        .bind(totalBytes, jobId)
        .run();
    }

    if (inspection.accept_ranges && totalBytes !== null && totalBytes > 0) {
      await continueMultipartUpload(env, job, r2Key, totalBytes, {
        contentType,
        maxParts,
        maxDurationMs,
        startedAt,
      });
      return getJobWithTitle(env.DB, jobId);
    }

    if (totalBytes !== null && totalBytes > MAX_NON_RANGE_BYTES) {
      throw new Error(
        `Source server does not support HTTP Range requests; files over ${Math.round(MAX_NON_RANGE_BYTES / (1024 * 1024))} MB cannot be streamed in a single Worker invocation on Cloudflare Free Tier`,
      );
    }

    // Fallback for small files when the source server does not support Range requests.
    const resp = await safeFetch(job.source_url, {
      method: 'GET',
      headers: { 'Accept-Encoding': 'identity' },
      cf: { cacheEverything: false, cacheTtl: -1 },
    });
    if (!resp.ok || !resp.body) {
      throw new Error(`Streamed GET failed with HTTP ${resp.status}`);
    }

    const fallbackTotal =
      totalBytes ??
      (() => {
        const raw = resp.headers.get('Content-Length');
        const n = raw ? Number.parseInt(raw, 10) : Number.NaN;
        return Number.isFinite(n) && n > 0 ? n : null;
      })();

    if (fallbackTotal === null) {
      await resp.body.cancel();
      throw new Error(
        'Source server does not support Range requests and did not send Content-Length',
      );
    }

    if (fallbackTotal > MAX_NON_RANGE_BYTES) {
      await resp.body.cancel();
      throw new Error(
        `Source server does not support HTTP Range requests; files over ${Math.round(MAX_NON_RANGE_BYTES / (1024 * 1024))} MB cannot be streamed in a single Worker invocation on Cloudflare Free Tier`,
      );
    }

    let obj: R2Object | null;
    if (typeof FixedLengthStream === 'function') {
      const fixed = new FixedLengthStream(fallbackTotal);
      const [putObj] = await Promise.all([
        env.MEDIA_BUCKET.put(r2Key, fixed.readable, {
          httpMetadata: { contentType },
        }),
        resp.body.pipeTo(fixed.writable),
      ]);
      obj = putObj;
    } else {
      obj = await env.MEDIA_BUCKET.put(r2Key, resp.body, {
        httpMetadata: { contentType },
      });
    }
    const finalSize = obj?.size ?? fallbackTotal;

    await env.DB.prepare(
      "UPDATE jobs SET status = 'completed', bytes_done = ?, bytes_total = ?, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(finalSize, finalSize, jobId)
      .run();

    await env.DB.prepare(
      "UPDATE items SET status = 'ready', size_bytes = ? WHERE id = ?",
    )
      .bind(finalSize, job.item_id)
      .run();

    return getJobWithTitle(env.DB, jobId);
  } catch (err) {
    const message = err instanceof Error ? err.message : 'Upload job failed';
    if (message.includes('NoSuchUpload')) {
      await env.DB.prepare(
        "UPDATE jobs SET r2_upload_id = NULL, parts_json = '[]', bytes_done = 0, status = 'failed', error = ?, updated_at = datetime('now') WHERE id = ?",
      )
        .bind('Multipart upload expired in R2; tap Retry Upload to restart.', jobId)
        .run();
    } else {
      await env.DB.prepare(
        "UPDATE jobs SET status = 'failed', error = ?, updated_at = datetime('now') WHERE id = ?",
      )
        .bind(message, jobId)
        .run();
    }

    await env.DB.prepare("UPDATE items SET status = 'failed' WHERE id = ?")
      .bind(initialJob.item_id)
      .run();

    return getJobWithTitle(env.DB, jobId);
  } finally {
    await releaseJobLease(env.DB, jobId, leaseOwner).catch(() => {});
  }
}

async function continueMultipartUpload(
  env: Env,
  job: JobRow,
  r2Key: string,
  totalBytes: number,
  opts: {
    contentType?: string;
    maxParts: number;
    maxDurationMs: number;
    startedAt: number;
  },
): Promise<void> {
  let completedParts = parseCompletedParts(job.parts_json);
  let uploadId = job.r2_upload_id;
  let multipart: R2MultipartUpload;

  if (uploadId) {
    multipart = env.MEDIA_BUCKET.resumeMultipartUpload(r2Key, uploadId);
  } else {
    multipart = await env.MEDIA_BUCKET.createMultipartUpload(r2Key, {
      httpMetadata: { contentType: opts.contentType ?? 'video/mp4' },
    });
    uploadId = multipart.uploadId;
    completedParts = [];
    await env.DB.prepare(
      "UPDATE jobs SET r2_upload_id = ?, parts_json = '[]', bytes_done = 0, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(uploadId, job.id)
      .run();
  }

  // Keep consistent part boundaries if resuming an upload started with a prior part size.
  const firstPart = completedParts.find((p) => p.partNumber === 1);
  const partSize =
    firstPart && firstPart.bytes >= 5 * 1024 * 1024
      ? firstPart.bytes
      : resolvePartSize(env);
  const totalParts = Math.ceil(totalBytes / partSize);

  const completedMap = new Map<number, CompletedPartRecord>();
  for (const p of completedParts) {
    completedMap.set(p.partNumber, p);
  }
  let bytesDone = completedParts.reduce((acc, p) => acc + p.bytes, 0);

  const parallel = resolveParallel(env, job.source_url);
  const pending: number[] = [];
  for (let n = 1; n <= totalParts && pending.length < opts.maxParts * parallel; n++) {
    if (!completedMap.has(n)) pending.push(n);
  }

  const persist = async () => {
    const ordered = Array.from(completedMap.values()).sort(
      (a, b) => a.partNumber - b.partNumber,
    );
    await env.DB.prepare(
      "UPDATE jobs SET bytes_done = ?, parts_json = ?, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(bytesDone, JSON.stringify(ordered), job.id)
      .run();
  };

  const run = (n: number) => {
    const start = (n - 1) * partSize;
    const end = Math.min(start + partSize - 1, totalBytes - 1);
    return uploadRangePart(multipart, n, job.source_url, start, end);
  };

  for (let i = 0; i < pending.length; i += parallel) {
    if (i > 0 && Date.now() - opts.startedAt >= opts.maxDurationMs) break;

    const latest = await env.DB.prepare('SELECT status FROM jobs WHERE id = ? LIMIT 1')
      .bind(job.id)
      .first<{ status: string }>();
    if (!latest || (latest.status !== 'running' && latest.status !== 'pending')) return;

    const batch = pending.slice(i, i + parallel);
    const settled = await Promise.allSettled(batch.map(run));
    const failed: number[] = [];
    settled.forEach((r, idx) => {
      if (r.status === 'fulfilled') {
        completedMap.set(batch[idx], r.value);
        bytesDone += r.value.bytes;
      } else {
        failed.push(batch[idx]);
      }
    });
    await persist(); // save good parts before any retry

    // fallback: failed parts (429 etc.) retried one by one
    for (const n of failed) {
      const rec = await run(n);
      completedMap.set(n, rec);
      bytesDone += rec.bytes;
      await persist();
    }
  }

  if (completedMap.size < totalParts) {
    // More parts remain; leave job in 'running' state for the next /step or cron tick.
    await env.DB.prepare(
      "UPDATE jobs SET updated_at = datetime('now') WHERE id = ?",
    )
      .bind(job.id)
      .run();
    return;
  }

  const latestBeforeComplete = await env.DB.prepare(
    'SELECT status FROM jobs WHERE id = ? LIMIT 1',
  )
    .bind(job.id)
    .first<{ status: string }>();
  if (
    !latestBeforeComplete ||
    (latestBeforeComplete.status !== 'running' &&
      latestBeforeComplete.status !== 'pending')
  ) {
    return;
  }

  const finalParts = Array.from(completedMap.values())
    .sort((a, b) => a.partNumber - b.partNumber)
    .map((p) => ({ partNumber: p.partNumber, etag: p.etag }));

  await multipart.complete(finalParts);

  await env.DB.prepare(
    "UPDATE jobs SET status = 'completed', bytes_done = ?, bytes_total = ?, updated_at = datetime('now') WHERE id = ?",
  )
    .bind(totalBytes, totalBytes, job.id)
    .run();

  await env.DB.prepare(
    "UPDATE items SET status = 'ready', size_bytes = ? WHERE id = ?",
  )
    .bind(totalBytes, job.item_id)
    .run();
}

export async function cancelUploadJob(
  env: Env,
  jobId: string,
): Promise<JobWithTitleRow | null> {
  const job = await env.DB.prepare('SELECT * FROM jobs WHERE id = ? LIMIT 1')
    .bind(jobId)
    .first<JobRow>();
  if (!job) return null;
  if (job.status === 'completed') {
    return getJobWithTitle(env.DB, jobId);
  }

  const item = await env.DB.prepare('SELECT r2_key FROM items WHERE id = ? LIMIT 1')
    .bind(job.item_id)
    .first<{ r2_key: string | null }>();

  if (job.r2_upload_id && item?.r2_key) {
    try {
      await env.MEDIA_BUCKET.resumeMultipartUpload(item.r2_key, job.r2_upload_id).abort();
    } catch {
      // Best effort cleanup of incomplete multipart upload in R2.
    }
  }

  await releaseJobLease(env.DB, jobId).catch(() => {});

  await env.DB.prepare(
    "UPDATE jobs SET status = 'failed', error = 'Stopped by user', r2_upload_id = NULL, parts_json = '[]', updated_at = datetime('now') WHERE id = ?",
  )
    .bind(jobId)
    .run();

  await env.DB.prepare("UPDATE items SET status = 'failed' WHERE id = ?")
    .bind(job.item_id)
    .run();

  return getJobWithTitle(env.DB, jobId);
}

export async function prepareJobRetry(
  env: Env,
  jobId: string,
  newSourceUrl?: string,
): Promise<void> {
  await releaseJobLease(env.DB, jobId).catch(() => {});
  if (newSourceUrl && newSourceUrl.trim()) {
    await env.DB.prepare(
      "UPDATE jobs SET source_url = ?, status = 'pending', error = NULL, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(newSourceUrl.trim(), jobId)
      .run();
  } else {
    await env.DB.prepare(
      "UPDATE jobs SET status = 'pending', error = NULL, updated_at = datetime('now') WHERE id = ?",
    )
      .bind(jobId)
      .run();
  }
}

export async function runScheduledUploadMaintenance(env: Env): Promise<void> {
  await ensureJobLeasesTable(env.DB);
  const { results } = await env.DB.prepare(
    `SELECT j.id
     FROM jobs j
     LEFT JOIN job_leases l ON l.job_id = j.id
     WHERE j.status IN ('pending', 'running')
       AND (l.expires_at IS NULL OR l.expires_at <= datetime('now'))
       AND j.updated_at <= datetime('now', '-20 seconds')
     ORDER BY j.updated_at ASC
     LIMIT 2`,
  ).all<{ id: string }>();

  const startedAt = Date.now();
  for (const row of results ?? []) {
    const remainingMs = 20_000 - (Date.now() - startedAt);
    if (remainingMs < 3_000) break;
    await stepUploadJob(env, row.id, {
      maxParts: 6,
      maxDurationMs: remainingMs,
    });
  }
}

export async function runUploadJob(env: Env, jobId: string): Promise<void> {
  await stepUploadJob(env, jobId, {
    maxParts: DEFAULT_MAX_PARTS_PER_STEP,
    maxDurationMs: DEFAULT_MAX_STEP_DURATION_MS,
  });
}
