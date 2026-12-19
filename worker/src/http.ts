export class HttpError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, message: string, code = 'error') {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function jsonResponse(
  data: unknown,
  status = 200,
  extraHeaders?: HeadersInit,
): Response {
  const headers = new Headers(extraHeaders);
  headers.set('Content-Type', 'application/json; charset=utf-8');
  headers.set('Cache-Control', 'no-store');
  return new Response(JSON.stringify(data), { status, headers });
}

export function errorResponse(err: unknown): Response {
  if (err instanceof HttpError) {
    return jsonResponse(
      { error: err.message, code: err.code },
      err.status,
    );
  }
  const detail = err instanceof Error ? `${err.name}: ${err.message}` : String(err);
  console.error('[homeflix-worker] unhandled error:', detail);
  return jsonResponse({ error: 'Internal server error', code: 'internal_error' }, 500);
}

export async function parseJsonBody<T>(request: Request): Promise<T> {
  try {
    return (await request.json()) as T;
  } catch {
    throw new HttpError(400, 'Invalid JSON request body', 'invalid_json');
  }
}

export function parseGenres(raw: string | null | undefined): string[] {
  if (!raw) return [];
  try {
    const parsed: unknown = JSON.parse(raw);
    if (Array.isArray(parsed)) {
      return parsed.filter((v): v is string => typeof v === 'string' && v.trim().length > 0);
    }
  } catch {
    // Fallback for legacy comma-separated genres
  }
  return raw
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
}
