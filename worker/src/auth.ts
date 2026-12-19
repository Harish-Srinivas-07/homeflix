import { HttpError } from './http';
import type { DeviceRow, Env } from './types';

function extractBearerToken(request: Request): string {
  const header = request.headers.get('Authorization') ?? '';
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  if (!match || !match[1]) {
    throw new HttpError(401, 'Missing Bearer authorization token', 'unauthorized');
  }
  return match[1].trim();
}

function timingSafeEqualString(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const aBytes = encoder.encode(a);
  const bBytes = encoder.encode(b);
  const len = Math.max(aBytes.length, bBytes.length);
  let diff = aBytes.length ^ bBytes.length;
  for (let i = 0; i < len; i++) {
    const av = i < aBytes.length ? aBytes[i] : 0;
    const bv = i < bBytes.length ? bBytes[i] : 0;
    diff |= av ^ bv;
  }
  return diff === 0;
}

export async function sha256Hex(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export function generateRandomToken(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export function requireAdmin(request: Request, env: Env): void {
  if (!env.ADMIN_TOKEN) {
    throw new HttpError(500, 'ADMIN_TOKEN is not configured on Worker', 'misconfigured');
  }
  const token = extractBearerToken(request);
  if (!timingSafeEqualString(token, env.ADMIN_TOKEN)) {
    throw new HttpError(403, 'Invalid admin token', 'forbidden');
  }
}

export async function requireDevice(request: Request, env: Env): Promise<DeviceRow> {
  const token = extractBearerToken(request);
  const tokenHash = await sha256Hex(token);
  const device = await env.DB.prepare(
    'SELECT id, name, token_hash, created_at, revoked FROM devices WHERE token_hash = ? LIMIT 1',
  )
    .bind(tokenHash)
    .first<DeviceRow>();

  if (!device || device.revoked !== 0) {
    throw new HttpError(401, 'Invalid or revoked device token', 'device_unauthorized');
  }
  return device;
}
