import { AwsClient } from 'aws4fetch';
import { HttpError } from './http';
import type { Env } from './types';

export const R2_URI_PREFIX = 'r2://';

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

export async function createPresignedR2GetUrl(
  env: Env,
  key: string,
  expiresSeconds = 21600,
): Promise<{ url: string; expiresAt: string }> {
  if (!env.R2_ACCESS_KEY_ID || !env.R2_SECRET_ACCESS_KEY) {
    throw new HttpError(500, 'R2 S3 signing keys are not configured', 'misconfigured');
  }

  const aws = new AwsClient({
    accessKeyId: env.R2_ACCESS_KEY_ID,
    secretAccessKey: env.R2_SECRET_ACCESS_KEY,
    service: 's3',
    region: 'auto',
  });

  const target = buildR2ObjectEndpoint(env, key);
  target.searchParams.set('X-Amz-Expires', String(expiresSeconds));

  const signedRequest = await aws.sign(
    new Request(target.toString(), { method: 'GET' }),
    { aws: { signQuery: true } },
  );

  const expiresAt = new Date(Date.now() + expiresSeconds * 1000).toISOString();
  return { url: signedRequest.url, expiresAt };
}

export async function resolvePosterOrBackdropUrl(
  env: Env,
  value: string | null,
  ttlSeconds = 21600,
): Promise<string | null> {
  if (!value) return null;
  if (!value.startsWith(R2_URI_PREFIX)) return value;
  const key = value.slice(R2_URI_PREFIX.length);
  const { url } = await createPresignedR2GetUrl(env, key, ttlSeconds);
  return url;
}
