import { AwsClient } from 'aws4fetch';
import { HttpError } from './http';
import type { Env } from './types';

export const R2_URI_PREFIX = 'r2://';

function isConfiguredValue(val?: string): val is string {
  if (!val) return false;
  const trimmed = val.trim();
  return (
    trimmed.length > 0 &&
    !trimmed.startsWith('REPLACE_WITH') &&
    !trimmed.startsWith('replace-with-')
  );
}

/**
 * Returns true when S3 API credentials are configured for direct presigned
 * `r2.cloudflarestorage.com` URLs. When false, playback automatically falls
 * back to HMAC-signed Worker `/stream` HTTP Range URLs backed by `MEDIA_BUCKET`.
 */
export function hasR2SigningKeys(env: Env): boolean {
  return (
    isConfiguredValue(env.R2_ACCOUNT_ID) &&
    isConfiguredValue(env.R2_BUCKET_NAME) &&
    isConfiguredValue(env.R2_ACCESS_KEY_ID) &&
    isConfiguredValue(env.R2_SECRET_ACCESS_KEY)
  );
}

function timingSafeEqualHex(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export function isSafeStreamKey(key: string): boolean {
  if (!key || key.length > 1024) return false;
  if (key.includes('..') || key.includes('\\')) return false;
  // Reject ASCII control characters (0x00-0x1F, 0x7F).
  for (let i = 0; i < key.length; i++) {
    const code = key.charCodeAt(i);
    if (code <= 0x1f || code === 0x7f) return false;
  }
  return true;
}

function getStreamSigningSecret(env: Env): { secret: string; domain: string } | null {
  if (isConfiguredValue(env.STREAM_SIGNING_SECRET)) {
    return { secret: env.STREAM_SIGNING_SECRET.trim(), domain: 'stream' };
  }
  if (isConfiguredValue(env.ADMIN_TOKEN)) {
    return { secret: env.ADMIN_TOKEN.trim(), domain: 'admin' };
  }
  return null;
}

async function computeStreamSignature(
  signingSecret: string,
  domain: string,
  key: string,
  expUnixS: number,
): Promise<string> {
  const encoder = new TextEncoder();
  const keyData = encoder.encode(`homeflix-stream-v1:${domain}:${signingSecret}`);
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    keyData,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sigBuf = await crypto.subtle.sign(
    'HMAC',
    cryptoKey,
    encoder.encode(`${expUnixS}:${key}`),
  );
  return Array.from(new Uint8Array(sigBuf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function verifyStreamSignature(
  env: Env,
  key: string,
  expRaw: string,
  sig: string,
): Promise<boolean> {
  const signing = getStreamSigningSecret(env);
  if (!signing) return false;
  if (!isSafeStreamKey(key) || !expRaw || !sig) return false;
  const expUnixS = Number.parseInt(expRaw, 10);
  if (!Number.isFinite(expUnixS) || String(expUnixS) !== expRaw) return false;
  const nowUnixS = Math.floor(Date.now() / 1000);
  if (expUnixS < nowUnixS) return false;
  const expected = await computeStreamSignature(
    signing.secret,
    signing.domain,
    key,
    expUnixS,
  );
  return timingSafeEqualHex(expected, sig.toLowerCase());
}

export function buildR2ObjectEndpoint(env: Env, key: string): URL {
  if (!env.R2_ACCOUNT_ID || !env.R2_BUCKET_NAME) {
    throw new HttpError(500, 'R2 account/bucket configuration missing', 'misconfigured');
  }
  const normalizedKey = key.replace(/^\/+/, '');
  const encodedKey = normalizedKey
    .split('/')
    .map((segment) => encodeURIComponent(segment))
    .join('/');
  return new URL(
    `https://${env.R2_ACCOUNT_ID}.r2.cloudflarestorage.com/${env.R2_BUCKET_NAME}/${encodedKey}`,
  );
}

export async function createSignedWorkerStreamUrl(
  env: Env,
  key: string,
  expiresSeconds = 21600,
  workerOrigin?: string,
): Promise<{ url: string; expiresAt: string }> {
  const signing = getStreamSigningSecret(env);
  if (!signing || !workerOrigin) {
    throw new HttpError(
      500,
      'Configure STREAM_SIGNING_SECRET or ADMIN_TOKEN (for Worker streaming)',
      'misconfigured',
    );
  }
  const normalizedKey = key.replace(/^\/+/, '');
  if (!isSafeStreamKey(normalizedKey)) {
    throw new HttpError(400, 'Invalid media object key', 'invalid_key');
  }
  const expiresAt = new Date(Date.now() + expiresSeconds * 1000).toISOString();
  const expUnixS = Math.floor(Date.now() / 1000) + expiresSeconds;
  const sig = await computeStreamSignature(
    signing.secret,
    signing.domain,
    normalizedKey,
    expUnixS,
  );
  const streamUrl = new URL('/stream', workerOrigin);
  streamUrl.searchParams.set('key', normalizedKey);
  streamUrl.searchParams.set('exp', String(expUnixS));
  streamUrl.searchParams.set('sig', sig);
  return { url: streamUrl.toString(), expiresAt };
}

export async function createPresignedR2GetUrl(
  env: Env,
  key: string,
  expiresSeconds = 21600,
  workerOrigin?: string,
): Promise<{ url: string; expiresAt: string }> {
  const expiresAt = new Date(Date.now() + expiresSeconds * 1000).toISOString();

  if (hasR2SigningKeys(env)) {
    const aws = new AwsClient({
      accessKeyId: env.R2_ACCESS_KEY_ID!,
      secretAccessKey: env.R2_SECRET_ACCESS_KEY!,
      service: 's3',
      region: 'auto',
    });

    const target = buildR2ObjectEndpoint(env, key);
    target.searchParams.set('X-Amz-Expires', String(expiresSeconds));

    const signedRequest = await aws.sign(
      new Request(target.toString(), { method: 'GET' }),
      { aws: { signQuery: true } },
    );

    return { url: signedRequest.url, expiresAt };
  }

  if (getStreamSigningSecret(env) && workerOrigin) {
    return createSignedWorkerStreamUrl(env, key, expiresSeconds, workerOrigin);
  }

  throw new HttpError(
    500,
    'Configure ADMIN_TOKEN (for Worker streaming) or R2 S3 signing keys',
    'misconfigured',
  );
}

export async function resolvePosterOrBackdropUrl(
  env: Env,
  value: string | null,
  ttlSeconds = 21600,
  workerOrigin?: string,
): Promise<string | null> {
  if (!value) return null;
  if (!value.startsWith(R2_URI_PREFIX)) return value;
  const key = value.slice(R2_URI_PREFIX.length);
  const { url } = await createPresignedR2GetUrl(
    env,
    key,
    ttlSeconds,
    workerOrigin,
  );
  return url;
}
