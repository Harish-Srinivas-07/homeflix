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

async function computeStreamSignature(
  adminToken: string,
  key: string,
  expUnixS: number,
): Promise<string> {
  const encoder = new TextEncoder();
  const keyData = encoder.encode(`homeflix-stream-v1:${adminToken}`);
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
  if (!isConfiguredValue(env.ADMIN_TOKEN)) return false;
  if (!key || !expRaw || !sig) return false;
  const expUnixS = Number.parseInt(expRaw, 10);
  if (!Number.isFinite(expUnixS) || String(expUnixS) !== expRaw) return false;
  const nowUnixS = Math.floor(Date.now() / 1000);
  if (expUnixS < nowUnixS) return false;
  const expected = await computeStreamSignature(env.ADMIN_TOKEN, key, expUnixS);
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
  if (!isConfiguredValue(env.ADMIN_TOKEN) || !workerOrigin) {
    throw new HttpError(
      500,
      'Configure ADMIN_TOKEN (for Worker streaming)',
      'misconfigured',
    );
  }
  const expiresAt = new Date(Date.now() + expiresSeconds * 1000).toISOString();
  const normalizedKey = key.replace(/^\/+/, '');
  const expUnixS = Math.floor(Date.now() / 1000) + expiresSeconds;
  const sig = await computeStreamSignature(
    env.ADMIN_TOKEN,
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

  if (isConfiguredValue(env.ADMIN_TOKEN) && workerOrigin) {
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
