import assert from 'node:assert/strict';
import test from 'node:test';
import { DatabaseSync } from 'node:sqlite';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import worker from '../dist/index.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const SCHEMA_SQL = fs.readFileSync(path.join(__dirname, '..', 'schema.sql'), 'utf8');

function createMockD1() {
  const sqlite = new DatabaseSync(':memory:');
  sqlite.exec(SCHEMA_SQL);

  function makePrepared(sql) {
    const stmt = sqlite.prepare(sql);
    let params = [];
    const api = {
      bind(...args) {
        params = args;
        return api;
      },
      async first() {
        const row = stmt.get(...params);
        return row ?? null;
      },
      async all() {
        const results = stmt.all(...params);
        return { results };
      },
      async run() {
        const info = stmt.run(...params);
        return { meta: { changes: Number(info.changes) } };
      },
    };
    return api;
  }

  return {
    prepare(sql) {
      return makePrepared(sql);
    },
  };
}

function createMockKv() {
  const store = new Map();
  return {
    async get(key) {
      return store.get(key) ?? null;
    },
    async put(key, value) {
      store.set(key, String(value));
    },
    async delete(key) {
      store.delete(key);
    },
  };
}

function createMockR2() {
  const objects = new Map();
  const uploads = new Map();

  return {
    objects,
    async put(key, value) {
      let bytes;
      if (value instanceof ReadableStream) {
        const chunks = [];
        const reader = value.getReader();
        while (true) {
          const { done, value: chunk } = await reader.read();
          if (done) break;
          chunks.push(chunk);
        }
        const total = chunks.reduce((s, c) => s + c.byteLength, 0);
        bytes = new Uint8Array(total);
        let offset = 0;
        for (const c of chunks) {
          bytes.set(c, offset);
          offset += c.byteLength;
        }
      } else {
        bytes = new Uint8Array(value);
      }
      objects.set(key, bytes);
      return { key, size: bytes.byteLength };
    },
    async delete(key) {
      objects.delete(key);
    },
    async head(key) {
      const bytes = objects.get(key);
      if (!bytes) return null;
      return { size: bytes.byteLength, httpEtag: '"mock"', httpMetadata: {} };
    },
    async get(key, opts) {
      const bytes = objects.get(key);
      if (!bytes) return null;
      if (opts?.range) {
        const slice = bytes.slice(
          opts.range.offset,
          opts.range.offset + opts.range.length,
        );
        return { body: slice, size: bytes.byteLength, httpMetadata: {} };
      }
      return { body: bytes, size: bytes.byteLength, httpMetadata: {} };
    },
    async createMultipartUpload(key) {
      const uploadId = `up-${Math.random().toString(36).slice(2)}`;
      const parts = new Map();
      uploads.set(uploadId, { key, parts });
      return makeMultipartHandle(key, uploadId, parts, objects, uploads);
    },
    resumeMultipartUpload(key, uploadId) {
      const existing = uploads.get(uploadId);
      if (!existing) throw new Error('Upload not found');
      return makeMultipartHandle(key, uploadId, existing.parts, objects, uploads);
    },
  };
}

function makeMultipartHandle(key, uploadId, parts, objects, uploads) {
  return {
    uploadId,
    async abort() {
      parts.clear();
      uploads.delete(uploadId);
    },
    async uploadPart(partNumber, value) {
      const bytes = new Uint8Array(value);
      const etag = `etag-${partNumber}-${bytes.byteLength}`;
      parts.set(partNumber, bytes);
      return { partNumber, etag };
    },
    async complete(uploadedParts) {
      const ordered = [...uploadedParts]
        .sort((a, b) => a.partNumber - b.partNumber)
        .map((p) => parts.get(p.partNumber));
      const total = ordered.reduce((s, b) => s + b.byteLength, 0);
      const combined = new Uint8Array(total);
      let offset = 0;
      for (const chunk of ordered) {
        combined.set(chunk, offset);
        offset += chunk.byteLength;
      }
      objects.set(key, combined);
      return { key, size: total };
    },
  };
}

function createTestEnv() {
  return {
    MEDIA_BUCKET: createMockR2(),
    DB: createMockD1(),
    PAIR_KV: createMockKv(),
    ADMIN_TOKEN: 'super-secret-admin-token',
    TMDB_API_KEY: 'tmdb-test-key',
    R2_ACCESS_KEY_ID: 'AKIAEXAMPLE123456',
    R2_SECRET_ACCESS_KEY: 'secretExampleKey1234567890',
    R2_ACCOUNT_ID: 'acc1234567890',
    R2_BUCKET_NAME: 'homeflix-media',
    PLAYBACK_URL_TTL_SECONDS: '21600',
    PAIR_CODE_TTL_SECONDS: '600',
    UPLOAD_PART_SIZE_BYTES: String(5 * 1024 * 1024),
  };
}

function createCtx() {
  const pending = [];
  return {
    waitUntil(promise) {
      pending.push(Promise.resolve(promise));
    },
    async flush() {
      await Promise.all(pending.splice(0, pending.length));
    },
  };
}

function buildFakeMp4({ moovBeforeMdat, totalSize }) {
  const buf = new Uint8Array(totalSize);
  const view = new DataView(buf.buffer);
  const writeBox = (offset, size, type) => {
    view.setUint32(offset, size, false);
    for (let i = 0; i < 4; i++) {
      buf[offset + 4 + i] = type.charCodeAt(i);
    }
  };
  writeBox(0, 16, 'ftyp');
  if (moovBeforeMdat) {
    writeBox(16, 16, 'moov');
    writeBox(32, totalSize - 32, 'mdat');
  } else {
    writeBox(16, totalSize - 32, 'mdat');
    writeBox(totalSize - 16, 16, 'moov');
  }
  return buf;
}

test('Worker Phase 1 API end-to-end flow', async () => {
  const env = createTestEnv();
  const ctx = createCtx();

  // 1. Health check
  {
    const res = await worker.fetch(new Request('https://worker.test/health'), env, ctx);
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.ok, true);
  }

  // 2. Admin auth rejection
  {
    const res = await worker.fetch(new Request('https://worker.test/admin/items'), env, ctx);
    assert.equal(res.status, 401);

    const bad = await worker.fetch(
      new Request('https://worker.test/admin/items', {
        headers: { Authorization: 'Bearer wrong' },
      }),
      env,
      ctx,
    );
    assert.equal(bad.status, 403);
  }

  // 3. Pairing flow: TV starts -> Admin claims -> TV polls once
  let deviceToken;
  let deviceId;
  {
    const startRes = await worker.fetch(
      new Request('https://worker.test/pair/start', { method: 'POST' }),
      env,
      ctx,
    );
    assert.equal(startRes.status, 200);
    const { code, poll_id: pollId } = await startRes.json();
    assert.match(code, /^\d{6}$/);

    const pendingRes = await worker.fetch(
      new Request(`https://worker.test/pair/poll?poll_id=${pollId}`),
      env,
      ctx,
    );
    assert.equal((await pendingRes.json()).status, 'pending');

    const claimRes = await worker.fetch(
      new Request('https://worker.test/admin/pair/claim', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ code, name: 'Bedroom Google TV' }),
      }),
      env,
      ctx,
    );
    assert.equal(claimRes.status, 200);

    const approvedRes = await worker.fetch(
      new Request(`https://worker.test/pair/poll?poll_id=${pollId}`),
      env,
      ctx,
    );
    const approved = await approvedRes.json();
    assert.equal(approved.status, 'approved');
    assert.ok(approved.device_token);
    deviceToken = approved.device_token;
    deviceId = approved.device_id;

    const poll = () =>
      worker.fetch(
        new Request(`https://worker.test/pair/poll?poll_id=${pollId}`),
        env,
        ctx,
      );
    // The first reply may be lost, so the same token is served again...
    assert.equal((await (await poll()).json()).device_token, deviceToken);

    // ...until the TV confirms that it stored it.
    const ack = await worker.fetch(
      new Request('https://worker.test/pair/ack', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ poll_id: pollId }),
      }),
      env,
      ctx,
    );
    assert.equal(ack.status, 200);
    assert.equal((await poll()).status, 404);
  }

  // 4. Mock external fetch for check-link, multipart upload, and fallback upload
  const originalFetch = globalThis.fetch;
  const videoBytes = buildFakeMp4({
    moovBeforeMdat: true,
    totalSize: 6 * 1024 * 1024 + 123, // > 5 MiB so multipart splits into 2 parts
  });
  const nonRangeBytes = buildFakeMp4({ moovBeforeMdat: false, totalSize: 1024 });

  globalThis.fetch = async (input, init = {}) => {
    const reqUrl = typeof input === 'string' ? input : input.url;
    const method = (init.method ?? 'GET').toUpperCase();

    if (reqUrl.startsWith('https://cdn.example.com/movie.mp4')) {
      if (method === 'HEAD') {
        return new Response(null, {
          status: 200,
          headers: {
            'Content-Length': String(videoBytes.byteLength),
            'Content-Type': 'video/mp4',
            'Accept-Ranges': 'bytes',
          },
        });
      }
      const rangeHeader = init.headers?.Range ?? init.headers?.range;
      if (rangeHeader) {
        const m = /^bytes=(\d+)-(\d+)$/.exec(rangeHeader);
        const start = Number(m[1]);
        const end = Math.min(Number(m[2]), videoBytes.byteLength - 1);
        const slice = videoBytes.slice(start, end + 1);
        return new Response(slice, {
          status: 206,
          headers: {
            'Content-Type': 'video/mp4',
            'Content-Range': `bytes ${start}-${end}/${videoBytes.byteLength}`,
            'Content-Length': String(slice.byteLength),
          },
        });
      }
      return new Response(videoBytes, { status: 200 });
    }

    if (reqUrl.startsWith('https://cdn.example.com/no-range.mp4')) {
      if (method === 'HEAD') {
        return new Response(null, {
          status: 200,
          headers: {
            'Content-Length': String(nonRangeBytes.byteLength),
            'Content-Type': 'video/mp4',
          },
        });
      }
      return new Response(nonRangeBytes, {
        status: 200,
        headers: {
          'Content-Length': String(nonRangeBytes.byteLength),
          'Content-Type': 'video/mp4',
        },
      });
    }

    throw new Error(`Unexpected fetch URL in test: ${reqUrl}`);
  };

  try {
    // 4a. Check-link endpoint
    const checkRes = await worker.fetch(
      new Request('https://worker.test/admin/check-link', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ source_url: 'https://cdn.example.com/movie.mp4' }),
      }),
      env,
      ctx,
    );
    assert.equal(checkRes.status, 200);
    const checkBody = await checkRes.json();
    assert.equal(checkBody.accept_ranges, true);
    assert.equal(checkBody.size_bytes, videoBytes.byteLength);
    assert.equal(checkBody.faststart_hint, 'ok');

    // 4b. Upload via ranged multipart copy
    const uploadRes = await worker.fetch(
      new Request('https://worker.test/admin/upload', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          source_url: 'https://cdn.example.com/movie.mp4',
          kind: 'movie',
          title: 'Big Buck Bunny',
          year: 2008,
          genres: ['Animation', 'Comedy'],
        }),
      }),
      env,
      ctx,
    );
    assert.equal(uploadRes.status, 202);
    const { job, item_id: itemId } = await uploadRes.json();

    await ctx.flush();

    const jobPollRes = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${job.id}`, {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    const jobPollBody = await jobPollRes.json();
    assert.equal(jobPollBody.job.status, 'completed');
    assert.equal(jobPollBody.job.bytes_done, videoBytes.byteLength);

    const movieKey = `movies/big-buck-bunny-${itemId}.mp4`;
    const storedR2 = env.MEDIA_BUCKET.objects.get(movieKey);
    assert.ok(storedR2);
    assert.equal(storedR2.byteLength, videoBytes.byteLength);

    // 4c. Upload fallback without range support (episode -> series/ folder)
    const fallbackUploadRes = await worker.fetch(
      new Request('https://worker.test/admin/upload', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          source_url: 'https://cdn.example.com/no-range.mp4',
          kind: 'episode',
          title: 'Pilot',
          series_title: 'Cosmos',
          season: 1,
          episode: 2,
        }),
      }),
      env,
      ctx,
    );
    assert.equal(fallbackUploadRes.status, 202);
    const { job: fbJob, item_id: fbItemId } = await fallbackUploadRes.json();
    await ctx.flush();
    const seriesKey = `series/cosmos/s01e02-${fbItemId}.mp4`;
    assert.equal(
      env.MEDIA_BUCKET.objects.get(seriesKey)?.byteLength,
      nonRangeBytes.byteLength,
    );
    const fbPoll = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${fbJob.id}`, {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal((await fbPoll.json()).job.status, 'completed');

    // 5. TV library, presigned playback URL, progress & continue watching
    const itemsRes = await worker.fetch(
      new Request('https://worker.test/items', {
        headers: { Authorization: `Bearer ${deviceToken}` },
      }),
      env,
      ctx,
    );
    assert.equal(itemsRes.status, 200);
    const itemsBody = await itemsRes.json();
    assert.equal(itemsBody.items.length, 2);

    const playRes = await worker.fetch(
      new Request(`https://worker.test/items/${itemId}/play`, {
        headers: { Authorization: `Bearer ${deviceToken}` },
      }),
      env,
      ctx,
    );
    assert.equal(playRes.status, 200);
    const playBody = await playRes.json();
    assert.match(playBody.url, /r2\.cloudflarestorage\.com/);
    assert.match(playBody.url, /X-Amz-Signature=/);
    assert.equal(playBody.ttl_s, 21600);

    const progRes = await worker.fetch(
      new Request(`https://worker.test/items/${itemId}/progress`, {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${deviceToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ position_s: 425 }),
      }),
      env,
      ctx,
    );
    assert.equal(progRes.status, 200);

    const contRes = await worker.fetch(
      new Request('https://worker.test/continue', {
        headers: { Authorization: `Bearer ${deviceToken}` },
      }),
      env,
      ctx,
    );
    assert.equal(contRes.status, 200);
    const contBody = await contRes.json();
    assert.equal(contBody.items.length, 1);
    assert.equal(contBody.items[0].position_s, 425);

    // 6. Revoke device blocks subsequent TV requests
    const revokeRes = await worker.fetch(
      new Request(`https://worker.test/admin/devices/${deviceId}/revoke`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(revokeRes.status, 200);

    const blockedRes = await worker.fetch(
      new Request('https://worker.test/items', {
        headers: { Authorization: `Bearer ${deviceToken}` },
      }),
      env,
      ctx,
    );
    assert.equal(blockedRes.status, 401);

    // 6b. Admin phone self-registers for mobile Watch tab
    const selfRegRes = await worker.fetch(
      new Request('https://worker.test/admin/devices/self', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ name: 'Pixel Phone' }),
      }),
      env,
      ctx,
    );
    assert.equal(selfRegRes.status, 201);
    const selfRegBody = await selfRegRes.json();
    assert.ok(selfRegBody.device_token);
    const mobileItemsRes = await worker.fetch(
      new Request('https://worker.test/items', {
        headers: { Authorization: `Bearer ${selfRegBody.device_token}` },
      }),
      env,
      ctx,
    );
    assert.equal(mobileItemsRes.status, 200);

    // 7. Delete item removes R2 object as well
    const delRes = await worker.fetch(
      new Request(`https://worker.test/admin/items/${itemId}`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(delRes.status, 200);
    assert.equal(env.MEDIA_BUCKET.objects.has(movieKey), false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('Chunked multi-step upload, duplicate Accept-Ranges, cron recovery, and cancel', async () => {
  const env = createTestEnv();
  const ctx = createCtx();
  const originalFetch = globalThis.fetch;

  // 21 MiB + 77 bytes -> 5 parts at 5 MiB each (exceeds 3 parts per step)
  const bigBytes = buildFakeMp4({
    moovBeforeMdat: true,
    totalSize: 21 * 1024 * 1024 + 77,
  });

  globalThis.fetch = async (input, init = {}) => {
    const reqUrl = typeof input === 'string' ? input : input.url;
    const method = (init.method ?? 'GET').toUpperCase();
    if (reqUrl.startsWith('https://seedr.example.com/big.mkv')) {
      if (method === 'HEAD') {
        return new Response(null, {
          status: 200,
          headers: [
            ['Content-Length', String(bigBytes.byteLength)],
            ['Content-Type', 'application/octet-stream'],
            ['Accept-Ranges', 'bytes'],
            ['Accept-Ranges', 'bytes'],
          ],
        });
      }
      const rangeHeader = init.headers?.Range ?? init.headers?.range;
      if (rangeHeader) {
        const m = /^bytes=(\d+)-(\d+)$/.exec(rangeHeader);
        const start = Number(m[1]);
        const end = Math.min(Number(m[2]), bigBytes.byteLength - 1);
        const slice = bigBytes.slice(start, end + 1);
        return new Response(slice, {
          status: 206,
          headers: {
            'Content-Type': 'application/octet-stream',
            'Content-Range': `bytes ${start}-${end}/${bigBytes.byteLength}`,
            'Content-Length': String(slice.byteLength),
          },
        });
      }
    }
    throw new Error(`Unexpected fetch URL in chunked test: ${reqUrl}`);
  };

  try {
    // 1. Check link handles duplicate Accept-Ranges: bytes, bytes
    const checkRes = await worker.fetch(
      new Request('https://worker.test/admin/check-link', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ source_url: 'https://seedr.example.com/big.mkv' }),
      }),
      env,
      ctx,
    );
    assert.equal(checkRes.status, 200);
    assert.equal((await checkRes.json()).accept_ranges, true);

    // 2. Start upload: initial waitUntil uploads 3 parts (15 MiB) and pauses
    const startRes = await worker.fetch(
      new Request('https://worker.test/admin/upload', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          source_url: 'https://seedr.example.com/big.mkv',
          kind: 'movie',
          title: 'Long Movie',
        }),
      }),
      env,
      ctx,
    );
    assert.equal(startRes.status, 202);
    const { job, item_id: itemId } = await startRes.json();
    await ctx.flush();

    const midPoll = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${job.id}`, {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    const midJob = (await midPoll.json()).job;
    assert.equal(midJob.status, 'running');
    assert.equal(midJob.bytes_done, 15 * 1024 * 1024);

    // 3. Step endpoint finishes the remaining 2 parts
    const stepRes = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${job.id}/step`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(stepRes.status, 200);
    const doneJob = (await stepRes.json()).job;
    assert.equal(doneJob.status, 'completed');
    assert.equal(doneJob.bytes_done, bigBytes.byteLength);
    assert.equal(
      env.MEDIA_BUCKET.objects.get(`movies/long-movie-${itemId}.mkv`)?.byteLength,
      bigBytes.byteLength,
    );

    // 4. Cron scheduled() picks up a stale running job and finishes it
    const cronStartRes = await worker.fetch(
      new Request('https://worker.test/admin/upload', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          source_url: 'https://seedr.example.com/big.mkv',
          kind: 'movie',
          title: 'Cron Movie',
        }),
      }),
      env,
      ctx,
    );
    const { job: cronJob } = await cronStartRes.json();
    await ctx.flush();

    // Simulate job idle > 20s so scheduled() picks it up
    await env.DB.prepare(
      "UPDATE jobs SET updated_at = datetime('now', '-30 seconds') WHERE id = ?",
    )
      .bind(cronJob.id)
      .run();

    await worker.scheduled({}, env, ctx);
    await ctx.flush();

    const cronDoneRes = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${cronJob.id}`, {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal((await cronDoneRes.json()).job.status, 'completed');

    // 5. Cancel aborts an in-progress upload cleanly
    const cancelStartRes = await worker.fetch(
      new Request('https://worker.test/admin/upload', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          source_url: 'https://seedr.example.com/big.mkv',
          kind: 'movie',
          title: 'Cancel Movie',
        }),
      }),
      env,
      ctx,
    );
    const { job: cancelJob } = await cancelStartRes.json();
    await ctx.flush();

    const cancelRes = await worker.fetch(
      new Request(`https://worker.test/admin/jobs/${cancelJob.id}/cancel`, {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(cancelRes.status, 200);
    const cancelled = (await cancelRes.json()).job;
    assert.equal(cancelled.status, 'failed');
    assert.equal(cancelled.error, 'Stopped by user');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('TMDB search handles year/release-tag fallback, exact-title ranking, and error messages', async () => {
  const env = {
    MEDIA_BUCKET: createMockR2(),
    DB: createMockD1(),
    PAIR_KV: createMockKv(),
    ADMIN_TOKEN: 'test-admin-secret-token',
    TMDB_API_KEY: 'test-tmdb-key-123',
    R2_BUCKET_NAME: 'homeflix-media',
    R2_ACCOUNT_ID: '0123456789abcdef0123456789abcdef',
    R2_ACCESS_KEY_ID: 'test-access-key',
    R2_SECRET_ACCESS_KEY: 'test-secret-key',
    PLAYBACK_URL_TTL_SECONDS: '21600',
    PAIR_CODE_TTL_SECONDS: '600',
    UPLOAD_PART_SIZE_BYTES: String(4 * 1024 * 1024),
  };
  const ctx = createCtx();
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (input) => {
    const url = new URL(typeof input === 'string' ? input : input.url);
    if (url.origin !== 'https://api.themoviedb.org') {
      return new Response('Unexpected host', { status: 404 });
    }
    const q = url.searchParams.get('query');
    const year = url.searchParams.get('year');

    if (url.pathname === '/3/search/multi' && (q === 'Interstellar 2014' || q === 'Dune.Part.Two.2024.1080p.WEB-DL.mp4')) {
      return new Response(JSON.stringify({ results: [] }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (url.pathname === '/3/search/movie' && q === 'Interstellar' && year === '2014') {
      return new Response(
        JSON.stringify({
          results: [
            {
              id: 157336,
              title: 'Interstellar',
              release_date: '2014-11-05',
              overview: 'Explorers travel through a wormhole.',
              genre_ids: [12, 18, 878],
              poster_path: '/interstellar.jpg',
              backdrop_path: '/interstellar-bg.jpg',
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (url.pathname === '/3/search/multi' && q === 'Interstellar') {
      return new Response(
        JSON.stringify({
          results: [
            {
              id: 999999,
              media_type: 'movie',
              title: 'The Science of Interstellar',
              release_date: '2015-01-01',
              overview: 'Doc.',
              genre_ids: [99],
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (url.pathname === '/3/search/movie' && q === 'Dune Part Two' && year === '2024') {
      return new Response(
        JSON.stringify({
          results: [
            {
              id: 693134,
              title: 'Dune: Part Two',
              release_date: '2024-02-27',
              overview: 'Follow the mythic journey of Paul Atreides.',
              genre_ids: [878, 12],
              poster_path: '/dune2.jpg',
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (url.pathname === '/3/search/multi' && q === 'Leo') {
      return new Response(
        JSON.stringify({
          results: [
            {
              id: 5157,
              media_type: 'tv',
              name: 'Ultraman Leo',
              first_air_date: '1974-04-12',
              genre_ids: [10759],
            },
            {
              id: 1075794,
              media_type: 'movie',
              title: 'Leo',
              release_date: '2023-10-19',
              genre_ids: [28, 80],
            },
          ],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (url.pathname === '/3/find/tt31390406' && url.searchParams.get('external_source') === 'imdb_id') {
      return new Response(
        JSON.stringify({
          movie_results: [
            {
              id: 1234567,
              title: 'Ramayana',
              release_date: '2026-11-06',
              overview: 'Epic adaptation.',
              genre_ids: [12, 14],
              poster_path: '/ramayana.jpg',
            },
          ],
          tv_results: [],
          tv_episode_results: [],
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (url.pathname === '/3/search/multi' && q === 'bad-key-test') {
      return new Response(
        JSON.stringify({
          status_code: 7,
          status_message: 'Invalid API key: You must be granted a valid key.',
        }),
        { status: 401, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(JSON.stringify({ results: [] }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  };

  try {
    // 1. Year query falls back and ranks matching year first
    const r1 = await worker.fetch(
      new Request('https://worker.test/admin/tmdb/search?q=Interstellar%202014', {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(r1.status, 200);
    const d1 = await r1.json();
    assert.equal(d1.results[0].tmdb_id, 157336);
    assert.equal(d1.results[0].year, 2014);

    // 2. Messy release filename falls back and finds movie
    const r2 = await worker.fetch(
      new Request(
        'https://worker.test/admin/tmdb/search?q=Dune.Part.Two.2024.1080p.WEB-DL.mp4',
        { headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` } },
      ),
      env,
      ctx,
    );
    assert.equal(r2.status, 200);
    const d2 = await r2.json();
    assert.equal(d2.results[0].tmdb_id, 693134);

    // 3. Exact title ranks ahead of partial match
    const r3 = await worker.fetch(
      new Request('https://worker.test/admin/tmdb/search?q=Leo', {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(r3.status, 200);
    const d3 = await r3.json();
    assert.equal(d3.results[0].title, 'Leo');
    assert.equal(d3.results[0].tmdb_id, 1075794);

    // 4. TMDB error detail surfaces without leaking api_key
    const r4 = await worker.fetch(
      new Request('https://worker.test/admin/tmdb/search?q=bad-key-test', {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(r4.status, 502);
    const d4 = await r4.json();
    assert.match(d4.error, /Invalid API key/);
    assert.equal(d4.error.includes(env.TMDB_API_KEY), false);

    // 5. Bare IMDb ID and full IMDb URL use /3/find/{id}?external_source=imdb_id
    const r5 = await worker.fetch(
      new Request('https://worker.test/admin/tmdb/search?q=tt31390406', {
        headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
      }),
      env,
      ctx,
    );
    assert.equal(r5.status, 200);
    const d5 = await r5.json();
    assert.equal(d5.results[0].tmdb_id, 1234567);
    assert.equal(d5.results[0].title, 'Ramayana');

    const r6 = await worker.fetch(
      new Request(
        'https://worker.test/admin/tmdb/search?q=' +
          encodeURIComponent('https://www.imdb.com/title/tt31390406/?ref_=nv_sr_srsg_0'),
        { headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` } },
      ),
      env,
      ctx,
    );
    assert.equal(r6.status, 200);
    const d6 = await r6.json();
    assert.equal(d6.results[0].tmdb_id, 1234567);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('Parallel upload batches concurrently, caps seedr.cc at 2, and retries failed parts sequentially', async () => {
  const partSize = 5 * 1024 * 1024; // 5 MiB (minimum R2 non-final part size)
  const totalBytes = partSize * 3 + 1024; // 4 parts
  const fullData = new Uint8Array(totalBytes);
  fullData.fill(42);

  async function runScenario(sourceUrl, envParallel) {
    let inFlight = 0;
    let maxInFlight = 0;
    const partAttempts = new Map();
    const originalFetch = globalThis.fetch;

    globalThis.fetch = async (input, init) => {
      const url = typeof input === 'string' ? input : input.url;
      const method = (init?.method ?? 'GET').toUpperCase();
      const range = new Headers(init?.headers).get('Range');

      if (method === 'HEAD') {
        return new Response(null, {
          status: 200,
          headers: {
            'Content-Length': String(totalBytes),
            'Content-Type': 'video/mp4',
            'Accept-Ranges': 'bytes',
          },
        });
      }

      if (range === 'bytes=0-65535') {
        return new Response(fullData.subarray(0, 65536), {
          status: 206,
          headers: {
            'Content-Range': `bytes 0-65535/${totalBytes}`,
            'Content-Length': '65536',
          },
        });
      }

      const match = /^bytes=(\d+)-(\d+)$/.exec(range ?? '');
      if (match) {
        const start = Number(match[1]);
        const end = Number(match[2]);
        const partNum = Math.floor(start / partSize) + 1;
        const attempt = (partAttempts.get(partNum) ?? 0) + 1;
        partAttempts.set(partNum, attempt);

        inFlight++;
        maxInFlight = Math.max(maxInFlight, inFlight);
        await new Promise((r) => setTimeout(r, 20));
        try {
          // Force part 2 to fail with 429 on its first 3 attempts (initial run retries),
          // then succeed on the sequential fallback pass.
          if (sourceUrl.includes('retry.example.com') && partNum === 2 && attempt <= 3) {
            return new Response('Too Many Requests', { status: 429 });
          }
          const slice = fullData.subarray(start, end + 1);
          return new Response(slice, {
            status: 206,
            headers: {
              'Content-Range': `bytes ${start}-${end}/${totalBytes}`,
              'Content-Length': String(slice.byteLength),
            },
          });
        } finally {
          inFlight--;
        }
      }

      return new Response(`Unexpected ${method} ${url}`, { status: 404 });
    };

    try {
      const env = {
        MEDIA_BUCKET: createMockR2(),
        DB: createMockD1(),
        PAIR_KV: createMockKv(),
        ADMIN_TOKEN: 'test-admin-secret-token',
        TMDB_API_KEY: 'test-tmdb-key',
        R2_BUCKET_NAME: 'homeflix-media',
        R2_ACCOUNT_ID: '0123456789abcdef0123456789abcdef',
        R2_ACCESS_KEY_ID: 'test-access-key',
        R2_SECRET_ACCESS_KEY: 'test-secret-key',
        PLAYBACK_URL_TTL_SECONDS: '21600',
        PAIR_CODE_TTL_SECONDS: '600',
        UPLOAD_PART_SIZE_BYTES: String(partSize),
        UPLOAD_PARALLEL: envParallel,
      };
      const ctx = createCtx();

      const startRes = await worker.fetch(
        new Request('https://worker.test/admin/upload', {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${env.ADMIN_TOKEN}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            source_url: sourceUrl,
            kind: 'movie',
            title: 'Parallel Test',
          }),
        }),
        env,
        ctx,
      );
      assert.equal(startRes.status, 202);
      const { job } = await startRes.json();
      await ctx.flush();

      let current = job;
      for (let i = 0; i < 6 && current.status !== 'completed'; i++) {
        const stepRes = await worker.fetch(
          new Request(`https://worker.test/admin/jobs/${job.id}/step`, {
            method: 'POST',
            headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
          }),
          env,
          ctx,
        );
        assert.equal(stepRes.status, 200);
        current = (await stepRes.json()).job;
      }

      assert.equal(current.status, 'completed');
      assert.equal(current.bytes_done, totalBytes);
      return { maxInFlight, partAttempts };
    } finally {
      globalThis.fetch = originalFetch;
    }
  }

  // 1) Generic host uses UPLOAD_PARALLEL=3 concurrently
  const normal = await runScenario('https://cdn.example.com/movie.mp4', '3');
  assert.equal(normal.maxInFlight, 3);

  // 2) seedr.cc is capped at 2 even when UPLOAD_PARALLEL=4
  const seedr = await runScenario('https://fr1.seedr.cc/movie.mp4', '4');
  assert.equal(seedr.maxInFlight, 2);

  // 3) Failed part is retried sequentially after good parts persist
  const retry = await runScenario('https://retry.example.com/movie.mp4', '3');
  assert.equal(retry.maxInFlight, 3);
  assert.ok((retry.partAttempts.get(2) ?? 0) >= 4);
});

test('DELETE /admin/devices/:id only deletes revoked devices', async () => {
  const env = createTestEnv();
  const ctx = createCtx();

  const regRes = await worker.fetch(
    new Request('https://worker.test/admin/devices/self', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${env.ADMIN_TOKEN}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ name: 'Bedroom TV' }),
    }),
    env,
    ctx,
  );
  assert.equal(regRes.status, 201);
  const { device_id: deviceId } = await regRes.json();

  // Active device cannot be deleted
  const activeDel = await worker.fetch(
    new Request(`https://worker.test/admin/devices/${deviceId}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  assert.equal(activeDel.status, 409);

  // Revoke, then delete
  const revokeRes = await worker.fetch(
    new Request(`https://worker.test/admin/devices/${deviceId}/revoke`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  assert.equal(revokeRes.status, 200);

  const delRes = await worker.fetch(
    new Request(`https://worker.test/admin/devices/${deviceId}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  assert.equal(delRes.status, 200);

  const listRes = await worker.fetch(
    new Request('https://worker.test/admin/devices', {
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  const { devices } = await listRes.json();
  assert.equal(devices.length, 0);

  // Missing device -> 404
  const missingDel = await worker.fetch(
    new Request(`https://worker.test/admin/devices/${deviceId}`, {
      method: 'DELETE',
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  assert.equal(missingDel.status, 404);
});

test('Zero-R2-key deployments stream via signed /stream Range proxy and skip TMDB cleanly', async () => {
  const bytes = new TextEncoder().encode('0123456789abcdef');
  const objects = new Map([
    [
      'movies/demo.mp4',
      {
        size: bytes.length,
        httpEtag: '"demo-etag"',
        httpMetadata: { contentType: 'video/mp4' },
        bytes,
      },
    ],
  ]);

  const env = {
    DB: createMockD1(),
    PAIR_KV: { async get() { return null; }, async put() {}, async delete() {} },
    MEDIA_BUCKET: {
      async head(key) {
        const obj = objects.get(key);
        return obj
          ? { size: obj.size, httpEtag: obj.httpEtag, httpMetadata: obj.httpMetadata }
          : null;
      },
      async get(key, opts) {
        const obj = objects.get(key);
        if (!obj) return null;
        if (opts?.range) {
          const slice = obj.bytes.slice(
            opts.range.offset,
            opts.range.offset + opts.range.length,
          );
          return { body: slice, size: obj.size, httpMetadata: obj.httpMetadata };
        }
        return { body: obj.bytes, size: obj.size, httpMetadata: obj.httpMetadata };
      },
    },
    ADMIN_TOKEN: 'strong-admin-token-for-test',
  };
  const ctx = { waitUntil() {} };

  // 1. Missing TMDB_API_KEY returns empty results instead of 500
  const rTmdb = await worker.fetch(
    new Request('https://worker.test/admin/tmdb/search?q=Interstellar', {
      headers: { Authorization: `Bearer ${env.ADMIN_TOKEN}` },
    }),
    env,
    ctx,
  );
  assert.equal(rTmdb.status, 200);
  const tmdbBody = await rTmdb.json();
  assert.deepEqual(tmdbBody.results, []);
  assert.equal(tmdbBody.tmdb_configured, false);

  // 2. Register self device and seed a ready movie
  const rSelf = await worker.fetch(
    new Request('https://worker.test/admin/devices/self', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${env.ADMIN_TOKEN}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ name: 'Test Phone' }),
    }),
    env,
    ctx,
  );
  const { device_token: deviceToken } = await rSelf.json();
  await env.DB.prepare(
    "INSERT INTO items (id, kind, title, r2_key, status) VALUES ('demo-1', 'movie', 'Demo', 'movies/demo.mp4', 'ready')",
  ).run();

  // 3. /items/:id/play returns signed Worker /stream URL (no R2 S3 keys!)
  const rPlay = await worker.fetch(
    new Request('https://worker.test/items/demo-1/play', {
      headers: { Authorization: `Bearer ${deviceToken}` },
    }),
    env,
    ctx,
  );
  assert.equal(rPlay.status, 200);
  const playBody = await rPlay.json();
  const streamUrl = new URL(playBody.url);
  assert.equal(streamUrl.origin, 'https://worker.test');
  assert.equal(streamUrl.pathname, '/stream');
  assert.equal(streamUrl.searchParams.get('key'), 'movies/demo.mp4');

  // 4. Ranged GET returns 206 Partial Content with exact bytes
  const rRange = await worker.fetch(
    new Request(streamUrl.toString(), { headers: { Range: 'bytes=4-9' } }),
    env,
    ctx,
  );
  assert.equal(rRange.status, 206);
  assert.equal(rRange.headers.get('content-range'), 'bytes 4-9/16');
  assert.equal(rRange.headers.get('accept-ranges'), 'bytes');
  assert.equal(await rRange.text(), '456789');

  // 5. Full GET returns 200 with all bytes
  const rFull = await worker.fetch(new Request(streamUrl.toString()), env, ctx);
  assert.equal(rFull.status, 200);
  assert.equal(await rFull.text(), '0123456789abcdef');

  // 6. Tampered signature and path traversal return 403
  const badSig = new URL(streamUrl.toString());
  badSig.searchParams.set('sig', '0'.repeat(64));
  assert.equal(
    (await worker.fetch(new Request(badSig.toString()), env, ctx)).status,
    403,
  );

  const traversal = new URL(streamUrl.toString());
  traversal.searchParams.set('key', '../secret');
  assert.equal(
    (await worker.fetch(new Request(traversal.toString()), env, ctx)).status,
    403,
  );
});

test('GET /items/:id/play?mode=stream forces signed Worker /stream even when R2 keys exist', async () => {
  const env = createTestEnv();
  const ctx = createCtx();
  await env.MEDIA_BUCKET.put('movies/demo.mkv', new TextEncoder().encode('0123456789'));
  const rSelf = await worker.fetch(
    new Request('https://worker.test/admin/devices/self', {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${env.ADMIN_TOKEN}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({ name: 'TV' }),
    }),
    env,
    ctx,
  );
  const { device_token: deviceToken } = await rSelf.json();
  await env.DB.prepare(
    "INSERT INTO items (id, kind, title, r2_key, status) VALUES ('m-stream', 'movie', 'Demo', 'movies/demo.mkv', 'ready')",
  ).run();

  // Default remains presigned R2 URL.
  const rDefault = await worker.fetch(
    new Request('https://worker.test/items/m-stream/play', {
      headers: { Authorization: `Bearer ${deviceToken}` },
    }),
    env,
    ctx,
  );
  const defaultBody = await rDefault.json();
  assert.ok(new URL(defaultBody.url).hostname.endsWith('.r2.cloudflarestorage.com'));

  // ?mode=stream returns signed Worker /stream URL with 6h TTL (> 3h film).
  const rStream = await worker.fetch(
    new Request('https://worker.test/items/m-stream/play?mode=stream', {
      headers: { Authorization: `Bearer ${deviceToken}` },
    }),
    env,
    ctx,
  );
  const streamBody = await rStream.json();
  assert.equal(streamBody.ttl_s, 21600);
  const streamUrl = new URL(streamBody.url);
  assert.equal(streamUrl.origin, 'https://worker.test');
  assert.equal(streamUrl.pathname, '/stream');
  const exp = Number(streamUrl.searchParams.get('exp'));
  assert.ok(exp - Math.floor(Date.now() / 1000) >= 21500);
});

test('Worker hardening: SSRF protection, redirect re-validation, STREAM_SIGNING_SECRET, backslash key rejection, generic 500, and /pair/start rate limit', async () => {
  const env = createTestEnv();
  const ctx = createCtx();
  const origFetch = globalThis.fetch;

  const adminPost = (path, body) =>
    worker.fetch(
      new Request(`https://worker.test${path}`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.ADMIN_TOKEN}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(body),
      }),
      env,
      ctx,
    );

  // 1. SSRF URL rejections
  const blockedUrls = [
    'http://user:pass@cdn.example.com/v.mp4',
    'http://localhost/v.mp4',
    'http://mybox.local/v.mp4',
    'http://metadata.google.internal/computeMetadata/v1/',
    'http://127.0.0.1/v.mp4',
    'http://2130706433/v.mp4', // decimal 127.0.0.1
    'http://0x7f000001/v.mp4', // hex 127.0.0.1
    'http://0177.0.0.1/v.mp4', // octal 127.0.0.1
    'http://10.0.0.5/v.mp4',
    'http://172.16.0.1/v.mp4',
    'http://192.168.1.10/v.mp4',
    'http://100.64.0.1/v.mp4', // CGNAT
    'http://169.254.169.254/latest/meta-data/', // metadata
    'http://[::1]/v.mp4',
    'http://[::ffff:127.0.0.1]/v.mp4',
    'http://[::ffff:169.254.169.254]/v.mp4',
    'http://[fc00::1]/v.mp4',
    'http://[fe80::1]/v.mp4',
    'ftp://cdn.example.com/v.mp4',
  ];
  for (const bad of blockedUrls) {
    const res = await adminPost('/admin/check-link', { source_url: bad });
    assert.equal(res.status, 400, `Expected 400 for ${bad}, got ${res.status}`);
  }

  // 2. Redirect to private IP blocked; valid signed URL redirect chain succeeds
  try {
    globalThis.fetch = async (url) => {
      const u = String(url);
      if (u.startsWith('https://redir-bad.example.com/')) {
        return new Response(null, {
          status: 302,
          headers: { Location: 'http://169.254.169.254/secret' },
        });
      }
      if (u.startsWith('https://signed-start.example.com/')) {
        return new Response(null, {
          status: 302,
          headers: { Location: 'https://cdn-edge.example.com/movie.mkv?sig=abc&e=999' },
        });
      }
      if (u.startsWith('https://cdn-edge.example.com/')) {
        return new Response(new Uint8Array(16), {
          status: 206,
          headers: {
            'Content-Range': 'bytes 0-15/1024',
            'Content-Type': 'video/x-matroska',
          },
        });
      }
      throw new Error(`unexpected fetch: ${u}`);
    };

    const badRedir = await adminPost('/admin/check-link', {
      source_url: 'https://redir-bad.example.com/file.mkv',
    });
    assert.equal(badRedir.status, 400);

    const goodRedir = await adminPost('/admin/check-link', {
      source_url: 'https://signed-start.example.com/dl?token=xyz',
    });
    assert.equal(goodRedir.status, 200);
    const body = await goodRedir.json();
    assert.equal(body.reachable, true);
    assert.equal(body.accept_ranges, true);
  } finally {
    globalThis.fetch = origFetch;
  }

  // 3. STREAM_SIGNING_SECRET domain separation + backslash/control-char key rejection
  await env.MEDIA_BUCKET.put('movies/sec.mp4', new TextEncoder().encode('ok'));
  await env.DB.prepare(
    "INSERT INTO items (id, kind, title, r2_key, status) VALUES ('s1', 'movie', 'Sec', 'movies/sec.mp4', 'ready')",
  ).run();
  const rSelf = await adminPost('/admin/devices/self', { name: 'Dev' });
  const { device_token: devToken } = await rSelf.json();
  const adminSigned = await (
    await worker.fetch(
      new Request('https://worker.test/items/s1/play?mode=stream', {
        headers: { Authorization: `Bearer ${devToken}` },
      }),
      env,
      ctx,
    )
  ).json();

  const sepEnv = { ...env, STREAM_SIGNING_SECRET: 'separate-stream-secret-xyz' };
  // Token signed with ADMIN_TOKEN must fail once STREAM_SIGNING_SECRET is set.
  assert.equal(
    (await worker.fetch(new Request(adminSigned.url), sepEnv, ctx)).status,
    403,
  );
  // Fresh token signed with STREAM_SIGNING_SECRET succeeds.
  const sepSigned = await (
    await worker.fetch(
      new Request('https://worker.test/items/s1/play?mode=stream', {
        headers: { Authorization: `Bearer ${devToken}` },
      }),
      sepEnv,
      ctx,
    )
  ).json();
  assert.equal(
    (await worker.fetch(new Request(sepSigned.url), sepEnv, ctx)).status,
    200,
  );
  // Backslash and control char keys rejected.
  const bs = new URL(sepSigned.url);
  bs.searchParams.set('key', 'movies\\sec.mp4');
  assert.equal((await worker.fetch(new Request(bs.toString()), sepEnv, ctx)).status, 403);
  const ctrl = new URL(sepSigned.url);
  ctrl.searchParams.set('key', 'movies/sec\x00.mp4');
  assert.equal((await worker.fetch(new Request(ctrl.toString()), sepEnv, ctx)).status, 403);

  // 4. Generic 500 error hides internal exception details
  const brokenEnv = {
    ...env,
    DB: {
      prepare() {
        throw new Error('D1_SECRET_INTERNAL_TABLE_LEAK');
      },
    },
  };
  const errRes = await worker.fetch(
    new Request('https://worker.test/items', {
      headers: { Authorization: `Bearer ${devToken}` },
    }),
    brokenEnv,
    ctx,
  );
  assert.equal(errRes.status, 500);
  const errBody = await errRes.json();
  assert.equal(errBody.error, 'Internal server error');
  assert.ok(!JSON.stringify(errBody).includes('D1_SECRET_INTERNAL_TABLE_LEAK'));

  // 5. /pair/start rate limiting (KV fallback: max 5/min per IP)
  for (let i = 0; i < 5; i++) {
    const r = await worker.fetch(
      new Request('https://worker.test/pair/start', {
        method: 'POST',
        headers: { 'CF-Connecting-IP': '203.0.113.9' },
      }),
      env,
      ctx,
    );
    assert.equal(r.status, 200);
  }
  const limited = await worker.fetch(
    new Request('https://worker.test/pair/start', {
      method: 'POST',
      headers: { 'CF-Connecting-IP': '203.0.113.9' },
    }),
    env,
    ctx,
  );
  assert.equal(limited.status, 429);
});

test('Subtitles: upload, list, play with signed URL, reject bad files, and clean up R2', async () => {
  const deviceToken = 'sub-device-token';
  const env = {
    MEDIA_BUCKET: createMockR2(),
    DB: createMockD1(),
    PAIR_KV: createMockKv(),
    ADMIN_TOKEN: 'super-secret-admin-token',
  };
  const ctx = { waitUntil() {}, passThroughOnException() {} };
  const hash = Buffer.from(
    await crypto.subtle.digest('SHA-256', new TextEncoder().encode(deviceToken)),
  ).toString('hex');
  await env.DB.prepare("INSERT INTO devices (id, name, token_hash) VALUES ('d1', 'TV', ?)")
    .bind(hash)
    .run();
  await env.DB.prepare(
    "INSERT INTO items (id, kind, title, r2_key, status) VALUES ('m1', 'movie', 'Demo', 'movies/m1.mp4', 'ready')",
  ).run();
  await env.MEDIA_BUCKET.put('movies/m1.mp4', new TextEncoder().encode('video'));

  const call = (path, { method = 'GET', token = env.ADMIN_TOKEN, body } = {}) =>
    worker.fetch(
      new Request(`https://worker.test${path}`, {
        method,
        headers: { Authorization: `Bearer ${token}` },
        body,
      }),
      env,
      ctx,
    );
  const srt = '1\r\n00:00:01,000 --> 00:00:02,000\r\nவணக்கம்\r\n';

  // Admin only, item must exist, and content must be a subtitle.
  const upload = '/admin/items/m1/subtitles?label=Tamil&language=ta';
  assert.equal((await call(upload, { method: 'POST', token: deviceToken, body: srt })).status, 403);
  assert.equal(
    (await call('/admin/items/nope/subtitles', { method: 'POST', body: srt })).status,
    404,
  );
  assert.equal((await call(upload, { method: 'POST', body: '<html>no</html>' })).status, 400);
  assert.equal(
    (await call(upload, { method: 'POST', body: srt + 'x'.repeat(2 * 1024 * 1024) })).status,
    413,
  );
  assert.equal(env.MEDIA_BUCKET.objects.size, 1);

  const created = await call(upload, { method: 'POST', body: srt });
  assert.equal(created.status, 201);
  const { subtitle } = await created.json();
  assert.equal(subtitle.label, 'Tamil');
  assert.equal(subtitle.r2_key, undefined);
  const vtt = await call('/admin/items/m1/subtitles', {
    method: 'POST',
    body: 'WEBVTT\n\n00:01.000 --> 00:02.000\nHi',
  });
  assert.equal(vtt.status, 201);
  assert.equal((await (await call('/admin/items/m1/subtitles')).json()).subtitles.length, 2);

  // The TV gets a signed URL that returns the file unchanged.
  const play = await (await call('/items/m1/play', { token: deviceToken })).json();
  assert.equal(play.subtitles.length, 2);
  const mine = play.subtitles.find((s) => s.id === subtitle.id);
  assert.equal(mine.language, 'ta');
  const file = await worker.fetch(new Request(mine.url), env, ctx);
  assert.equal(file.status, 200);
  assert.equal(file.headers.get('content-type'), 'application/x-subrip');
  assert.equal(await file.text(), srt);

  assert.equal((await call(`/admin/subtitles/${subtitle.id}`, { method: 'DELETE' })).status, 200);
  assert.equal((await call(`/admin/subtitles/${subtitle.id}`, { method: 'DELETE' })).status, 404);
  assert.equal(env.MEDIA_BUCKET.objects.size, 2);

  // Deleting the video removes its remaining subtitle too.
  assert.equal((await call('/admin/items/m1', { method: 'DELETE' })).status, 200);
  assert.equal(env.MEDIA_BUCKET.objects.size, 0);
});

test('saved torrents are shared by devices and intros by a season', async () => {
  const env = createTestEnv();
  const ctx = createCtx();
  const token = 'device-token-for-torrents';
  const hashBytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  const tokenHash = Buffer.from(hashBytes).toString('hex');
  const call = (path, { method = 'GET', auth = token, body } = {}) =>
    worker.fetch(
      new Request(`https://worker.test${path}`, {
        method,
        headers: { Authorization: `Bearer ${auth}`, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
      }),
      env,
      ctx,
    );
  await call('/items'); // Creates the schema.
  await env.DB.prepare("INSERT INTO devices (id, name, token_hash) VALUES ('d1', 'TV', ?)")
    .bind(tokenHash)
    .run();

  const hash = 'a'.repeat(40);
  const path = `/torrents/${hash}`;
  assert.equal((await call('/torrents', { auth: 'nope' })).status, 401);
  assert.equal((await call(path, { method: 'PUT', body: { position_s: 5 } })).status, 400);
  assert.equal(
    (await call(path, { method: 'PUT', body: { name: 'x', magnet: 'http://x' } })).status,
    400,
  );
  assert.equal((await call('/torrents/zz', { method: 'PUT', body: {} })).status, 404);
  const magnet = `magnet:?xt=urn:btih:${hash}`;
  assert.equal((await call(path, { method: 'PUT', body: { name: 'Film', magnet } })).status, 200);
  await call(path, { method: 'PUT', body: { position_s: 90.7, duration_s: 600, watched: true } });
  const { torrents } = await (await call('/torrents')).json();
  assert.equal(torrents.length, 1);
  assert.equal(torrents[0].name, 'Film');
  assert.equal(torrents[0].magnet, magnet);
  assert.equal(torrents[0].position_s, 90);
  assert.ok(torrents[0].watched_at);
  // Another file whose length is unknown, and a re-added torrent.
  await call(path, { method: 'PUT', body: { duration_s: null, added_at: '2026-01-02T03:04:05.678Z' } });
  await call(path, { method: 'PUT', body: { position_s: 1 } });
  const [changed] = (await (await call('/torrents')).json()).torrents;
  assert.equal(changed.duration_s, null);
  assert.equal(changed.added_at, '2026-01-02 03:04:05');
  assert.equal((await call(path, { method: 'DELETE' })).status, 200);
  assert.equal((await (await call('/torrents')).json()).torrents.length, 0);

  for (const [id, kind, season] of [['e1', 'episode', 1], ['e2', 'episode', 1], ['e3', 'episode', 2], ['m1', 'movie', null]]) {
    await env.DB.prepare(
      "INSERT INTO items (id, kind, title, series_title, season, r2_key, status) VALUES (?, ?, 'T', 'Show', ?, ?, 'ready')",
    )
      .bind(id, kind, season, `movies/${id}.mp4`)
      .run();
  }
  const intro = (id, body, auth = env.ADMIN_TOKEN) =>
    call(`/admin/items/${id}/intro`, { method: 'PUT', auth, body });
  const played = async (id) => (await (await call(`/items/${id}/play`)).json()).intro;
  assert.equal((await intro('e1', { start_s: 10, end_s: 70 }, token)).status, 403);
  assert.equal((await intro('m1', { start_s: 10, end_s: 70 })).status, 400);
  assert.equal((await intro('e1', { start_s: 70, end_s: 10 })).status, 400);
  assert.equal((await intro('e1', { start_s: 10, end_s: 70 })).status, 200);
  assert.deepEqual(await played('e2'), { start_s: 10, end_s: 70 });
  assert.equal(await played('e3'), null);
  assert.equal((await intro('e2', { start_s: null, end_s: null })).status, 200);
  assert.equal(await played('e1'), null);
});
