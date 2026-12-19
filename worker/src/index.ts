import { generateRandomToken, requireAdmin, requireDevice, sha256Hex } from './auth';
import { HttpError, errorResponse, jsonResponse, parseGenres, parseJsonBody } from './http';
import {
  R2_URI_PREFIX,
  createPresignedR2GetUrl,
  createSignedWorkerStreamUrl,
  isSafeStreamKey,
  resolvePosterOrBackdropUrl,
  verifyStreamSignature,
} from './r2_sign';
import { searchTmdb } from './tmdb';
import { ensureSchema } from './schema';
import type {
  DeviceRow,
  Env,
  ItemKind,
  ItemRow,
  JobRow,
} from './types';
import {
  cancelUploadJob,
  getJobWithTitle,
  inferR2VideoKey,
  inspectSourceUrl,
  prepareJobRetry,
  runScheduledUploadMaintenance,
  stepUploadJob,
} from './upload';

interface PairingKvRecord {
  pollId: string;
  code: string;
  status: 'pending' | 'approved';
  deviceToken?: string;
  deviceId?: string;
}

function generateSixDigitCode(): string {
  const arr = new Uint32Array(1);
  crypto.getRandomValues(arr);
  return String(arr[0] % 1_000_000).padStart(6, '0');
}

function resolveIntSetting(raw: string | undefined, fallback: number): number {
  const parsed = Number.parseInt(raw ?? '', 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

function inferStreamContentType(key: string): string {
  const lower = key.toLowerCase();
  if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  return 'application/octet-stream';
}

function parseSingleByteRange(
  rangeHeader: string,
  totalSize: number,
): { start: number; end: number } | null {
  const match = /^bytes=(\d*)-(\d*)$/i.exec(rangeHeader.trim());
  if (!match) return null;
  const [, rawStart, rawEnd] = match;
  if (!rawStart && !rawEnd) return null;
  if (!rawStart) {
    const suffix = Number.parseInt(rawEnd, 10);
    if (!Number.isFinite(suffix) || suffix <= 0) return null;
    const start = Math.max(0, totalSize - suffix);
    return { start, end: totalSize - 1 };
  }
  const start = Number.parseInt(rawStart, 10);
  const end = rawEnd ? Number.parseInt(rawEnd, 10) : totalSize - 1;
  if (!Number.isFinite(start) || !Number.isFinite(end)) return null;
  if (start < 0 || start >= totalSize || end < start) return null;
  return { start, end: Math.min(end, totalSize - 1) };
}

async function handleSignedStream(
  request: Request,
  env: Env,
  url: URL,
): Promise<Response> {
  const key = (url.searchParams.get('key') ?? '').replace(/^\/+/, '');
  const exp = url.searchParams.get('exp') ?? '';
  const sig = url.searchParams.get('sig') ?? '';

  if (!isSafeStreamKey(key) || !(await verifyStreamSignature(env, key, exp, sig))) {
    throw new HttpError(403, 'Invalid or expired stream link', 'stream_forbidden');
  }

  const head = await env.MEDIA_BUCKET.head(key);
  if (!head) {
    throw new HttpError(404, 'Media object not found', 'not_found');
  }

  const totalSize = head.size;
  const contentType = head.httpMetadata?.contentType ?? inferStreamContentType(key);
  const baseHeaders = new Headers({
    'Accept-Ranges': 'bytes',
    'Content-Type': contentType,
    'Cache-Control': 'private, max-age=3600, no-transform',
  });
  if (head.httpEtag) baseHeaders.set('ETag', head.httpEtag);

  const rangeHeader = request.headers.get('Range');
  if (rangeHeader) {
    const parsed = parseSingleByteRange(rangeHeader, totalSize);
    if (!parsed) {
      baseHeaders.set('Content-Range', `bytes */${totalSize}`);
      return new Response(null, { status: 416, headers: baseHeaders });
    }
    const length = parsed.end - parsed.start + 1;
    baseHeaders.set('Content-Range', `bytes ${parsed.start}-${parsed.end}/${totalSize}`);
    baseHeaders.set('Content-Length', String(length));

    if (request.method.toUpperCase() === 'HEAD') {
      return new Response(null, { status: 206, headers: baseHeaders });
    }
    const obj = await env.MEDIA_BUCKET.get(key, {
      range: { offset: parsed.start, length },
    });
    if (!obj) {
      throw new HttpError(404, 'Media object not found', 'not_found');
    }
    return new Response(obj.body, { status: 206, headers: baseHeaders });
  }

  baseHeaders.set('Content-Length', String(totalSize));
  if (request.method.toUpperCase() === 'HEAD') {
    return new Response(null, { status: 200, headers: baseHeaders });
  }
  const obj = await env.MEDIA_BUCKET.get(key);
  if (!obj) {
    throw new HttpError(404, 'Media object not found', 'not_found');
  }
  return new Response(obj.body, { status: 200, headers: baseHeaders });
}

async function serializeItem(
  env: Env,
  row: ItemRow,
  ttlSeconds: number,
  workerOrigin?: string,
): Promise<Record<string, unknown>> {
  const [posterUrl, backdropUrl] = await Promise.all([
    resolvePosterOrBackdropUrl(env, row.poster_url, ttlSeconds, workerOrigin),
    resolvePosterOrBackdropUrl(env, row.backdrop_url, ttlSeconds, workerOrigin),
  ]);

  return {
    id: row.id,
    kind: row.kind,
    title: row.title,
    series_title: row.series_title,
    year: row.year,
    overview: row.overview,
    genres: parseGenres(row.genres),
    tmdb_id: row.tmdb_id,
    poster_url: posterUrl,
    backdrop_url: backdropUrl,
    r2_key: row.r2_key,
    size_bytes: row.size_bytes,
    duration_s: row.duration_s,
    season: row.season,
    episode: row.episode,
    status: row.status,
    created_at: row.created_at,
  };
}

function normalizeGenresInput(input: unknown): string {
  if (Array.isArray(input)) {
    const clean = input
      .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
      .map((s) => s.trim());
    return JSON.stringify(clean);
  }
  if (typeof input === 'string') {
    return JSON.stringify(parseGenres(input));
  }
  return '[]';
}

function validateItemKind(raw: unknown): ItemKind {
  if (raw === 'movie' || raw === 'episode') return raw;
  throw new HttpError(400, "kind must be 'movie' or 'episode'", 'invalid_kind');
}

async function handleRoute(
  request: Request,
  env: Env,
  ctx: ExecutionContext,
): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const method = request.method.toUpperCase();
  const playbackTtl = resolveIntSetting(env.PLAYBACK_URL_TTL_SECONDS, 21600);
  const pairTtl = resolveIntSetting(env.PAIR_CODE_TTL_SECONDS, 600);

  if (method === 'GET' && path === '/health') {
    return jsonResponse({ ok: true, service: 'homeflix-worker' });
  }

  if ((method === 'GET' || method === 'HEAD') && path === '/stream') {
    return handleSignedStream(request, env, url);
  }

  // ---------------------------------------------------------------------------
  // Unauthenticated TV Pairing Flow (KV-backed, admin approval required)
  // ---------------------------------------------------------------------------
  if (method === 'POST' && path === '/pair/start') {
    const clientIp = request.headers.get('CF-Connecting-IP')?.trim() || 'unknown';
    if (env.PAIR_RATE_LIMITER) {
      const { success } = await env.PAIR_RATE_LIMITER.limit({ key: clientIp });
      if (!success) {
        throw new HttpError(429, 'Too many pairing requests; try again shortly', 'rate_limited');
      }
    } else {
      // KV fallback cap (best-effort): max 5 pairing codes per IP per minute.
      const minuteBucket = Math.floor(Date.now() / 60_000);
      const rlKey = `pair:rl:${clientIp}:${minuteBucket}`;
      const current = Number.parseInt((await env.PAIR_KV.get(rlKey)) ?? '0', 10) || 0;
      if (current >= 5) {
        throw new HttpError(429, 'Too many pairing requests; try again shortly', 'rate_limited');
      }
      await env.PAIR_KV.put(rlKey, String(current + 1), { expirationTtl: 120 });
    }

    const pollId = crypto.randomUUID();
    const code = generateSixDigitCode();
    const record: PairingKvRecord = {
      pollId,
      code,
      status: 'pending',
    };

    // Store lookup by both code (for Admin claim) and pollId (for TV polling).
    await Promise.all([
      env.PAIR_KV.put(`pair:code:${code}`, JSON.stringify(record), {
        expirationTtl: pairTtl,
      }),
      env.PAIR_KV.put(`pair:poll:${pollId}`, JSON.stringify(record), {
        expirationTtl: pairTtl,
      }),
    ]);

    return jsonResponse({
      code,
      poll_id: pollId,
      expires_in_s: pairTtl,
    });
  }

  if (method === 'GET' && path === '/pair/poll') {
    const pollId = url.searchParams.get('poll_id')?.trim();
    if (!pollId) {
      throw new HttpError(400, 'Missing poll_id query parameter', 'missing_poll_id');
    }

    const raw = await env.PAIR_KV.get(`pair:poll:${pollId}`);
    if (!raw) {
      throw new HttpError(404, 'Pairing session expired or unknown', 'pair_expired');
    }

    const record = JSON.parse(raw) as PairingKvRecord;
    if (record.status !== 'approved' || !record.deviceToken) {
      return jsonResponse({ status: 'pending' });
    }

    // Consume and delete token from KV immediately after single delivery.
    await env.PAIR_KV.delete(`pair:poll:${pollId}`);

    return jsonResponse({
      status: 'approved',
      device_id: record.deviceId,
      device_token: record.deviceToken,
    });
  }

  // ---------------------------------------------------------------------------
  // Admin Routes
  // ---------------------------------------------------------------------------
  if (path.startsWith('/admin/')) {
    requireAdmin(request, env);

    // Inspect source video URL (HEAD + range + faststart check)
    if (method === 'POST' && path === '/admin/check-link') {
      const body = await parseJsonBody<{ source_url?: string }>(request);
      if (!body.source_url) {
        throw new HttpError(400, 'source_url is required', 'missing_source_url');
      }
      const inspection = await inspectSourceUrl(body.source_url);
      return jsonResponse(inspection);
    }

    // TMDB Search proxy
    if (method === 'GET' && path === '/admin/tmdb/search') {
      const query = url.searchParams.get('q') ?? '';
      const results = await searchTmdb(env, query);
      return jsonResponse({
        results,
        tmdb_configured: Boolean(env.TMDB_API_KEY?.trim()),
      });
    }

    // Upload custom poster image directly to private R2 bucket
    if (method === 'POST' && path === '/admin/posters') {
      const contentType = request.headers.get('Content-Type') ?? 'image/jpeg';
      if (!contentType.startsWith('image/')) {
        throw new HttpError(400, 'Poster upload must have an image/* Content-Type', 'invalid_poster');
      }
      const ext = contentType.includes('png')
        ? 'png'
        : contentType.includes('webp')
          ? 'webp'
          : 'jpg';
      const posterKey = `posters/${crypto.randomUUID()}.${ext}`;
      const body = await request.arrayBuffer();
      if (body.byteLength === 0) {
        throw new HttpError(400, 'Empty poster body', 'empty_poster');
      }

      await env.MEDIA_BUCKET.put(posterKey, body, {
        httpMetadata: { contentType },
      });

      const r2Uri = `${R2_URI_PREFIX}${posterKey}`;
      const signedUrl = await resolvePosterOrBackdropUrl(
        env,
        r2Uri,
        playbackTtl,
        url.origin,
      );
      return jsonResponse({
        r2_key: posterKey,
        poster_url: r2Uri,
        preview_url: signedUrl,
      }, 201);
    }

    // Create item directly
    if (method === 'POST' && path === '/admin/items') {
      const body = await parseJsonBody<Record<string, unknown>>(request);
      const id = crypto.randomUUID();
      const kind = validateItemKind(body.kind ?? 'movie');
      const title = typeof body.title === 'string' ? body.title.trim() : '';
      if (!title) {
        throw new HttpError(400, 'title is required', 'missing_title');
      }

      const status =
        body.status === 'ready' || body.status === 'failed' || body.status === 'processing'
          ? body.status
          : 'processing';

      await env.DB.prepare(
        `INSERT INTO items (
          id, kind, title, series_title, year, overview, genres, tmdb_id,
          poster_url, backdrop_url, r2_key, size_bytes, duration_s, season, episode, status
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
        .bind(
          id,
          kind,
          title,
          typeof body.series_title === 'string' ? body.series_title.trim() || null : null,
          typeof body.year === 'number' ? body.year : null,
          typeof body.overview === 'string' ? body.overview.trim() || null : null,
          normalizeGenresInput(body.genres),
          typeof body.tmdb_id === 'number' ? body.tmdb_id : null,
          typeof body.poster_url === 'string' ? body.poster_url.trim() || null : null,
          typeof body.backdrop_url === 'string' ? body.backdrop_url.trim() || null : null,
          typeof body.r2_key === 'string' ? body.r2_key.trim() || null : null,
          typeof body.size_bytes === 'number' ? body.size_bytes : null,
          typeof body.duration_s === 'number' ? body.duration_s : null,
          typeof body.season === 'number' ? body.season : null,
          typeof body.episode === 'number' ? body.episode : null,
          status,
        )
        .run();

      const created = await env.DB.prepare('SELECT * FROM items WHERE id = ? LIMIT 1')
        .bind(id)
        .first<ItemRow>();
      return jsonResponse(
        { item: await serializeItem(env, created!, playbackTtl, url.origin) },
        201,
      );
    }

    // List all items for admin (includes processing & failed)
    if (method === 'GET' && path === '/admin/items') {
      const { results } = await env.DB.prepare(
        'SELECT * FROM items ORDER BY created_at DESC',
      ).all<ItemRow>();
      const items = await Promise.all(
        (results ?? []).map((row) => serializeItem(env, row, playbackTtl, url.origin)),
      );
      return jsonResponse({ items });
    }

    // Edit or delete item
    const adminItemMatch = /^\/admin\/items\/([^/]+)$/.exec(path);
    if (adminItemMatch) {
      const itemId = decodeURIComponent(adminItemMatch[1]);
      const existing = await env.DB.prepare('SELECT * FROM items WHERE id = ? LIMIT 1')
        .bind(itemId)
        .first<ItemRow>();
      if (!existing) {
        throw new HttpError(404, 'Item not found', 'not_found');
      }

      if (method === 'PATCH') {
        const body = await parseJsonBody<Record<string, unknown>>(request);
        const nextKind = body.kind !== undefined ? validateItemKind(body.kind) : existing.kind;
        const nextTitle =
          typeof body.title === 'string' && body.title.trim()
            ? body.title.trim()
            : existing.title;
        const nextSeriesTitle =
          body.series_title !== undefined
            ? typeof body.series_title === 'string'
              ? body.series_title.trim() || null
              : null
            : existing.series_title;
        const nextYear =
          body.year !== undefined
            ? typeof body.year === 'number'
              ? body.year
              : null
            : existing.year;
        const nextOverview =
          body.overview !== undefined
            ? typeof body.overview === 'string'
              ? body.overview.trim() || null
              : null
            : existing.overview;
        const nextGenres =
          body.genres !== undefined ? normalizeGenresInput(body.genres) : existing.genres;
        const nextTmdbId =
          body.tmdb_id !== undefined
            ? typeof body.tmdb_id === 'number'
              ? body.tmdb_id
              : null
            : existing.tmdb_id;
        const nextPoster =
          body.poster_url !== undefined
            ? typeof body.poster_url === 'string'
              ? body.poster_url.trim() || null
              : null
            : existing.poster_url;
        const nextBackdrop =
          body.backdrop_url !== undefined
            ? typeof body.backdrop_url === 'string'
              ? body.backdrop_url.trim() || null
              : null
            : existing.backdrop_url;
        const nextDuration =
          body.duration_s !== undefined
            ? typeof body.duration_s === 'number'
              ? body.duration_s
              : null
            : existing.duration_s;
        const nextSeason =
          body.season !== undefined
            ? typeof body.season === 'number'
              ? body.season
              : null
            : existing.season;
        const nextEpisode =
          body.episode !== undefined
            ? typeof body.episode === 'number'
              ? body.episode
              : null
            : existing.episode;

        await env.DB.prepare(
          `UPDATE items SET
            kind = ?, title = ?, series_title = ?, year = ?, overview = ?, genres = ?,
            tmdb_id = ?, poster_url = ?, backdrop_url = ?, duration_s = ?, season = ?, episode = ?
          WHERE id = ?`,
        )
          .bind(
            nextKind,
            nextTitle,
            nextSeriesTitle,
            nextYear,
            nextOverview,
            nextGenres,
            nextTmdbId,
            nextPoster,
            nextBackdrop,
            nextDuration,
            nextSeason,
            nextEpisode,
            itemId,
          )
          .run();

        const updated = await env.DB.prepare('SELECT * FROM items WHERE id = ? LIMIT 1')
          .bind(itemId)
          .first<ItemRow>();
        return jsonResponse({ item: await serializeItem(env, updated!, playbackTtl, url.origin) });
      }

      if (method === 'DELETE') {
        const deletePromises: Promise<unknown>[] = [];
        if (existing.r2_key) {
          deletePromises.push(env.MEDIA_BUCKET.delete(existing.r2_key));
          const { results: pendingUploads } = await env.DB.prepare(
            'SELECT r2_upload_id FROM jobs WHERE item_id = ? AND r2_upload_id IS NOT NULL',
          )
            .bind(itemId)
            .all<{ r2_upload_id: string }>();
          for (const row of pendingUploads ?? []) {
            deletePromises.push(
              env.MEDIA_BUCKET.resumeMultipartUpload(
                existing.r2_key,
                row.r2_upload_id,
              )
                .abort()
                .catch(() => {}),
            );
          }
        }
        if (existing.poster_url?.startsWith(R2_URI_PREFIX)) {
          deletePromises.push(
            env.MEDIA_BUCKET.delete(existing.poster_url.slice(R2_URI_PREFIX.length)),
          );
        }
        if (existing.backdrop_url?.startsWith(R2_URI_PREFIX)) {
          deletePromises.push(
            env.MEDIA_BUCKET.delete(existing.backdrop_url.slice(R2_URI_PREFIX.length)),
          );
        }
        await Promise.all(deletePromises);
        await env.DB.prepare('DELETE FROM items WHERE id = ?').bind(itemId).run();
        return jsonResponse({ deleted: true, id: itemId });
      }
    }

    // Start link-to-R2 upload job (creates item if item_id not supplied)
    if (method === 'POST' && path === '/admin/upload') {
      const body = await parseJsonBody<Record<string, unknown>>(request);
      const sourceUrl = typeof body.source_url === 'string' ? body.source_url.trim() : '';
      if (!sourceUrl) {
        throw new HttpError(400, 'source_url is required', 'missing_source_url');
      }

      let itemId = typeof body.item_id === 'string' ? body.item_id.trim() : '';
      if (itemId) {
        const item = await env.DB.prepare('SELECT id FROM items WHERE id = ? LIMIT 1')
          .bind(itemId)
          .first<{ id: string }>();
        if (!item) {
          throw new HttpError(404, 'Target item_id not found', 'not_found');
        }
      } else {
        itemId = crypto.randomUUID();
        const kind = validateItemKind(body.kind ?? 'movie');
        const title = typeof body.title === 'string' ? body.title.trim() : '';
        if (!title) {
          throw new HttpError(400, 'title is required when item_id is omitted', 'missing_title');
        }
        const seriesTitle =
          typeof body.series_title === 'string' ? body.series_title.trim() || null : null;
        const season = typeof body.season === 'number' ? body.season : null;
        const episode = typeof body.episode === 'number' ? body.episode : null;
        const r2Key = inferR2VideoKey({
          itemId,
          kind,
          title,
          seriesTitle,
          season,
          episode,
          sourceUrl,
          contentType: null,
        });
        await env.DB.prepare(
          `INSERT INTO items (
            id, kind, title, series_title, year, overview, genres, tmdb_id,
            poster_url, backdrop_url, r2_key, duration_s, season, episode, status
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'processing')`,
        )
          .bind(
            itemId,
            kind,
            title,
            seriesTitle,
            typeof body.year === 'number' ? body.year : null,
            typeof body.overview === 'string' ? body.overview.trim() || null : null,
            normalizeGenresInput(body.genres),
            typeof body.tmdb_id === 'number' ? body.tmdb_id : null,
            typeof body.poster_url === 'string' ? body.poster_url.trim() || null : null,
            typeof body.backdrop_url === 'string' ? body.backdrop_url.trim() || null : null,
            r2Key,
            typeof body.duration_s === 'number' ? body.duration_s : null,
            season,
            episode,
          )
          .run();
      }

      const jobId = crypto.randomUUID();
      await env.DB.prepare(
        "INSERT INTO jobs (id, source_url, item_id, bytes_done, status) VALUES (?, ?, ?, 0, 'pending')",
      )
        .bind(jobId, sourceUrl, itemId)
        .run();

      ctx.waitUntil(stepUploadJob(env, jobId));

      const job = await getJobWithTitle(env.DB, jobId);
      return jsonResponse({ job, item_id: itemId }, 202);
    }

    // List upload jobs
    if (method === 'GET' && path === '/admin/jobs') {
      const { results } = await env.DB.prepare(
        `SELECT j.*, i.title AS item_title
         FROM jobs j
         LEFT JOIN items i ON i.id = j.item_id
         ORDER BY j.created_at DESC
         LIMIT 50`,
      ).all<JobRow & { item_title: string | null }>();
      return jsonResponse({ jobs: results ?? [] });
    }

    // Poll job status
    const jobMatch = /^\/admin\/jobs\/([^/]+)$/.exec(path);
    if (jobMatch && method === 'GET') {
      const jobId = decodeURIComponent(jobMatch[1]);
      const job = await env.DB.prepare(
        `SELECT j.*, i.title AS item_title
         FROM jobs j
         LEFT JOIN items i ON i.id = j.item_id
         WHERE j.id = ? LIMIT 1`,
      )
        .bind(jobId)
        .first<JobRow & { item_title: string | null }>();
      if (!job) {
        throw new HttpError(404, 'Job not found', 'not_found');
      }
      return jsonResponse({ job });
    }

    // Step an active/pending upload job forward by a bounded batch of parts
    const jobStepMatch = /^\/admin\/jobs\/([^/]+)\/step$/.exec(path);
    if (jobStepMatch && method === 'POST') {
      const jobId = decodeURIComponent(jobStepMatch[1]);
      const existingJob = await getJobWithTitle(env.DB, jobId);
      if (!existingJob) {
        throw new HttpError(404, 'Job not found', 'not_found');
      }
      if (existingJob.status === 'completed' || existingJob.status === 'failed') {
        return jsonResponse({ job: existingJob });
      }
      const updatedJob = await stepUploadJob(env, jobId, {
        maxParts: 3,
        maxDurationMs: 15_000,
      });
      return jsonResponse({ job: updatedJob });
    }

    // Cancel an active/stalled upload job and abort any pending multipart upload
    const jobCancelMatch = /^\/admin\/jobs\/([^/]+)\/cancel$/.exec(path);
    if (jobCancelMatch && method === 'POST') {
      const jobId = decodeURIComponent(jobCancelMatch[1]);
      const cancelledJob = await cancelUploadJob(env, jobId);
      if (!cancelledJob) {
        throw new HttpError(404, 'Job not found', 'not_found');
      }
      return jsonResponse({ job: cancelledJob });
    }

    // Retry failed/interrupted job
    const jobRetryMatch = /^\/admin\/jobs\/([^/]+)\/retry$/.exec(path);
    if (jobRetryMatch && method === 'POST') {
      const jobId = decodeURIComponent(jobRetryMatch[1]);
      const body = await parseJsonBody<{ source_url?: string }>(request).catch(
        () => ({} as { source_url?: string }),
      );
      const job = await env.DB.prepare('SELECT * FROM jobs WHERE id = ? LIMIT 1')
        .bind(jobId)
        .first<JobRow>();
      if (!job) {
        throw new HttpError(404, 'Job not found', 'not_found');
      }

      await prepareJobRetry(env, jobId, body.source_url);
      ctx.waitUntil(stepUploadJob(env, jobId));
      return jsonResponse({ job_id: jobId, status: 'pending' }, 202);
    }

    // Approve a TV's 6-digit pairing code
    if (method === 'POST' && path === '/admin/pair/claim') {
      const body = await parseJsonBody<{ code?: string; name?: string }>(request);
      const code = body.code?.trim() ?? '';
      const deviceName = body.name?.trim() || 'Living Room TV';
      if (!/^\d{6}$/.test(code)) {
        throw new HttpError(400, 'code must be a 6-digit string', 'invalid_code');
      }

      const raw = await env.PAIR_KV.get(`pair:code:${code}`);
      if (!raw) {
        throw new HttpError(404, 'Pairing code expired or invalid', 'code_not_found');
      }
      const record = JSON.parse(raw) as PairingKvRecord;

      const deviceId = crypto.randomUUID();
      const rawToken = generateRandomToken(32);
      const tokenHash = await sha256Hex(rawToken);

      await env.DB.prepare(
        'INSERT INTO devices (id, name, token_hash, revoked) VALUES (?, ?, ?, 0)',
      )
        .bind(deviceId, deviceName, tokenHash)
        .run();

      const approvedRecord: PairingKvRecord = {
        ...record,
        status: 'approved',
        deviceId,
        deviceToken: rawToken,
      };

      await Promise.all([
        env.PAIR_KV.delete(`pair:code:${code}`),
        env.PAIR_KV.put(
          `pair:poll:${record.pollId}`,
          JSON.stringify(approvedRecord),
          { expirationTtl: pairTtl },
        ),
      ]);

      return jsonResponse({
        approved: true,
        device: { id: deviceId, name: deviceName },
      });
    }

    // Register the admin's own phone as a watch-enabled device without QR scanning
    if (method === 'POST' && path === '/admin/devices/self') {
      const body = await parseJsonBody<{ name?: string }>(request).catch(
        () => ({} as { name?: string }),
      );
      const deviceName = body.name?.trim() || 'Admin Phone';
      const deviceId = crypto.randomUUID();
      const rawToken = generateRandomToken(32);
      const tokenHash = await sha256Hex(rawToken);

      await env.DB.prepare(
        'INSERT INTO devices (id, name, token_hash, revoked) VALUES (?, ?, ?, 0)',
      )
        .bind(deviceId, deviceName, tokenHash)
        .run();

      return jsonResponse({
        device_id: deviceId,
        device_token: rawToken,
        name: deviceName,
      }, 201);
    }

    // List paired devices
    if (method === 'GET' && path === '/admin/devices') {
      const { results } = await env.DB.prepare(
        'SELECT id, name, created_at, revoked FROM devices ORDER BY created_at DESC',
      ).all<Omit<DeviceRow, 'token_hash'>>();
      return jsonResponse({ devices: results ?? [] });
    }

    // Revoke a device
    const revokeMatch = /^\/admin\/devices\/([^/]+)\/revoke$/.exec(path);
    if (revokeMatch && method === 'POST') {
      const deviceId = decodeURIComponent(revokeMatch[1]);
      const result = await env.DB.prepare('UPDATE devices SET revoked = 1 WHERE id = ?')
        .bind(deviceId)
        .run();
      if ((result.meta?.changes ?? 0) === 0) {
        throw new HttpError(404, 'Device not found', 'not_found');
      }
      return jsonResponse({ revoked: true, id: deviceId });
    }

    // Delete a revoked device
    const deviceDeleteMatch = /^\/admin\/devices\/([^/]+)$/.exec(path);
    if (deviceDeleteMatch && method === 'DELETE') {
      const deviceId = decodeURIComponent(deviceDeleteMatch[1]);
      const existing = await env.DB.prepare(
        'SELECT id, revoked FROM devices WHERE id = ? LIMIT 1',
      )
        .bind(deviceId)
        .first<{ id: string; revoked: number }>();
      if (!existing) {
        throw new HttpError(404, 'Device not found', 'not_found');
      }
      if (!existing.revoked) {
        throw new HttpError(
          409,
          'Revoke this device before deleting it',
          'device_active',
        );
      }
      await env.DB.prepare('DELETE FROM progress WHERE device_id = ?')
        .bind(deviceId)
        .run();
      await env.DB.prepare('DELETE FROM devices WHERE id = ?')
        .bind(deviceId)
        .run();
      return jsonResponse({ deleted: true, id: deviceId });
    }

    throw new HttpError(404, 'Admin route not found', 'not_found');
  }

  // ---------------------------------------------------------------------------
  // TV Routes (Require paired device token)
  // ---------------------------------------------------------------------------
  const device = await requireDevice(request, env);

  if (method === 'GET' && path === '/items') {
    const kindFilter = url.searchParams.get('kind');
    const queryFilter = url.searchParams.get('q')?.trim().toLowerCase();

    let sql = "SELECT * FROM items WHERE status = 'ready'";
    const bindings: unknown[] = [];
    if (kindFilter === 'movie' || kindFilter === 'episode') {
      sql += ' AND kind = ?';
      bindings.push(kindFilter);
    }
    sql += ' ORDER BY created_at DESC';

    const stmt = env.DB.prepare(sql);
    const { results } = await (bindings.length > 0 ? stmt.bind(...bindings) : stmt).all<ItemRow>();

    let rows = results ?? [];
    if (queryFilter) {
      rows = rows.filter(
        (r) =>
          r.title.toLowerCase().includes(queryFilter) ||
          (r.series_title?.toLowerCase().includes(queryFilter) ?? false) ||
          (r.overview?.toLowerCase().includes(queryFilter) ?? false),
      );
    }

    const items = await Promise.all(
      rows.map((row) => serializeItem(env, row, playbackTtl, url.origin)),
    );
    return jsonResponse({ items });
  }

  if (method === 'GET' && path === '/continue') {
    const { results } = await env.DB.prepare(
      `SELECT i.*, p.position_s, p.updated_at AS progress_updated_at
       FROM progress p
       JOIN items i ON i.id = p.item_id
       WHERE p.device_id = ? AND p.position_s > 0 AND i.status = 'ready'
       ORDER BY p.updated_at DESC
       LIMIT 20`,
    )
      .bind(device.id)
      .all<ItemRow & { position_s: number; progress_updated_at: string }>();

    const items = await Promise.all(
      (results ?? []).map(async (row) => ({
        ...(await serializeItem(env, row, playbackTtl, url.origin)),
        position_s: row.position_s,
        progress_updated_at: row.progress_updated_at,
      })),
    );
    return jsonResponse({ items });
  }

  const playMatch = /^\/items\/([^/]+)\/play$/.exec(path);
  if (playMatch && method === 'GET') {
    const itemId = decodeURIComponent(playMatch[1]);
    const item = await env.DB.prepare(
      "SELECT * FROM items WHERE id = ? AND status = 'ready' LIMIT 1",
    )
      .bind(itemId)
      .first<ItemRow>();
    if (!item || !item.r2_key) {
      throw new HttpError(404, 'Playable item not found', 'not_found');
    }

    const preferWorkerStream = url.searchParams.get('mode') === 'stream';
    const [{ url: signedUrl, expiresAt }, progressRow] = await Promise.all([
      preferWorkerStream
        ? createSignedWorkerStreamUrl(env, item.r2_key, playbackTtl, url.origin)
        : createPresignedR2GetUrl(env, item.r2_key, playbackTtl, url.origin),
      env.DB.prepare(
        'SELECT position_s FROM progress WHERE device_id = ? AND item_id = ? LIMIT 1',
      )
        .bind(device.id, itemId)
        .first<{ position_s: number }>(),
    ]);

    return jsonResponse({
      item_id: item.id,
      url: signedUrl,
      expires_at: expiresAt,
      ttl_s: playbackTtl,
      position_s: progressRow?.position_s ?? 0,
    });
  }

  const progressMatch = /^\/items\/([^/]+)\/progress$/.exec(path);
  if (progressMatch && method === 'PUT') {
    const itemId = decodeURIComponent(progressMatch[1]);
    const body = await parseJsonBody<{ position_s?: number }>(request);
    const positionS = Math.max(0, Math.floor(Number(body.position_s ?? 0)));

    await env.DB.prepare(
      `INSERT INTO progress (device_id, item_id, position_s, updated_at)
       VALUES (?, ?, ?, datetime('now'))
       ON CONFLICT(device_id, item_id)
       DO UPDATE SET position_s = excluded.position_s, updated_at = datetime('now')`,
    )
      .bind(device.id, itemId, positionS)
      .run();

    return jsonResponse({ saved: true, item_id: itemId, position_s: positionS });
  }

  const itemDetailMatch = /^\/items\/([^/]+)$/.exec(path);
  if (itemDetailMatch && method === 'GET') {
    const itemId = decodeURIComponent(itemDetailMatch[1]);
    const item = await env.DB.prepare(
      "SELECT * FROM items WHERE id = ? AND status = 'ready' LIMIT 1",
    )
      .bind(itemId)
      .first<ItemRow>();
    if (!item) {
      throw new HttpError(404, 'Item not found', 'not_found');
    }

    const progressRow = await env.DB.prepare(
      'SELECT position_s FROM progress WHERE device_id = ? AND item_id = ? LIMIT 1',
    )
      .bind(device.id, itemId)
      .first<{ position_s: number }>();

    let episodes: Record<string, unknown>[] = [];
    if (item.kind === 'episode') {
      const seriesKey = item.tmdb_id ?? item.series_title ?? item.title;
      const episodeQuery =
        item.tmdb_id !== null
          ? env.DB.prepare(
              "SELECT * FROM items WHERE kind = 'episode' AND status = 'ready' AND tmdb_id = ? ORDER BY season ASC, episode ASC, created_at ASC",
            ).bind(item.tmdb_id)
          : env.DB.prepare(
              "SELECT * FROM items WHERE kind = 'episode' AND status = 'ready' AND COALESCE(series_title, title) = ? ORDER BY season ASC, episode ASC, created_at ASC",
            ).bind(seriesKey);
      const { results } = await episodeQuery.all<ItemRow>();
      episodes = await Promise.all(
        (results ?? []).map((ep) => serializeItem(env, ep, playbackTtl, url.origin)),
      );
    }

    return jsonResponse({
      item: {
        ...(await serializeItem(env, item, playbackTtl, url.origin)),
        position_s: progressRow?.position_s ?? 0,
      },
      episodes,
    });
  }

  throw new HttpError(404, 'Route not found', 'not_found');
}

export default {
  async fetch(
    request: Request,
    env: Env,
    ctx: ExecutionContext,
  ): Promise<Response> {
    try {
      const path = new URL(request.url).pathname.replace(/\/+$/, '') || '/';
      if (path !== '/health' && path !== '/stream') {
        await ensureSchema(env.DB);
      }
      return await handleRoute(request, env, ctx);
    } catch (err) {
      return errorResponse(err);
    }
  },
  async scheduled(
    _controller: ScheduledController,
    env: Env,
    ctx: ExecutionContext,
  ): Promise<void> {
    ctx.waitUntil(
      ensureSchema(env.DB).then(() => runScheduledUploadMaintenance(env)),
    );
  },
};
