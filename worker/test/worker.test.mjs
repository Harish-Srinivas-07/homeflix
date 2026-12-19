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

    // Second poll must fail since KV entry is consumed
    const secondPoll = await worker.fetch(
      new Request(`https://worker.test/pair/poll?poll_id=${pollId}`),
      env,
      ctx,
    );
    assert.equal(secondPoll.status, 404);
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
