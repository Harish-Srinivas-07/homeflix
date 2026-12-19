import { HttpError } from './http';
import type { Env, ItemKind } from './types';

const TMDB_API_BASE = 'https://api.themoviedb.org/3';
const TMDB_IMAGE_BASE = 'https://image.tmdb.org/t/p';

const TMDB_GENRE_NAMES: Record<number, string> = {
  12: 'Adventure',
  14: 'Fantasy',
  16: 'Animation',
  18: 'Drama',
  27: 'Horror',
  28: 'Action',
  35: 'Comedy',
  36: 'History',
  37: 'Western',
  53: 'Thriller',
  80: 'Crime',
  99: 'Documentary',
  878: 'Sci-Fi',
  9648: 'Mystery',
  10402: 'Music',
  10749: 'Romance',
  10751: 'Family',
  10752: 'War',
  10759: 'Action & Adventure',
  10762: 'Kids',
  10763: 'News',
  10764: 'Reality',
  10765: 'Sci-Fi & Fantasy',
  10766: 'Soap',
  10767: 'Talk',
  10768: 'War & Politics',
  10770: 'TV Movie',
};

const VIDEO_EXT_RE = /\.(mp4|mkv|avi|mov|webm|m4v|ts|wmv)$/i;
const RELEASE_TAG_RE =
  /\b(2160p|1080p|720p|480p|4k|uhd|hdr10\+?|hdr|dv|dovi|web[-.\s]?dl|webrip|bluray|blu[-.\s]?ray|brrip|bdrip|hdtv|hdrip|remux|x264|x265|h\.?264|h\.?265|hevc|av1|aac|ac3|eac3|dts|ddp?\d\.?\d|atmos|10bit|proper|repack|extended|unrated|directors\.?cut|imax|dual[-.\s]?audio|multi|sub|esub)\b/gi;
const YEAR_RE = /(?:^|[\s.(\[_-])((?:19|20)\d{2})(?=$|[\s.)\]_-])/;
const IMDB_ID_RE = /\b(tt\d{6,10})\b/i;

export function extractImdbId(rawQuery: string): string | null {
  const match = IMDB_ID_RE.exec(rawQuery.trim());
  return match ? match[1].toLowerCase() : null;
}

interface TmdbSearchResultRaw {
  id: number;
  media_type?: string;
  title?: string;
  name?: string;
  release_date?: string;
  first_air_date?: string;
  overview?: string;
  genre_ids?: number[];
  poster_path?: string | null;
  backdrop_path?: string | null;
}

export interface NormalizedTmdbResult {
  tmdb_id: number;
  kind: ItemKind;
  title: string;
  year: number | null;
  overview: string;
  genres: string[];
  poster_url: string | null;
  backdrop_url: string | null;
}

export interface ParsedTmdbQuery {
  raw: string;
  cleaned: string;
  year: number | null;
}

function parseYear(dateStr?: string): number | null {
  if (!dateStr || dateStr.length < 4) return null;
  const parsed = Number.parseInt(dateStr.slice(0, 4), 10);
  return Number.isFinite(parsed) ? parsed : null;
}

function normalizeTitleForCompare(title: string): string {
  return title
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
}

/**
 * Extract an optional release year and cleaned title from messy queries such as
 * "Interstellar 2014", "Inception (2010)", or "Dune.Part.Two.2024.1080p.WEB-DL.mp4".
 */
export function parseSearchQuery(rawQuery: string): ParsedTmdbQuery {
  const raw = rawQuery.trim();
  let working = raw.replace(VIDEO_EXT_RE, '');

  // Strip common bracketed metadata/release noise while keeping a year if present.
  let year: number | null = null;
  const yearMatches = [...working.matchAll(new RegExp(YEAR_RE.source, 'g'))];
  if (yearMatches.length > 0) {
    const candidate = Number.parseInt(yearMatches[yearMatches.length - 1][1], 10);
    // Avoid treating a sole numeric title like "2012" or "1917" as a year filter.
    const withoutYear = working
      .replace(new RegExp(`(?:^|[\\s.(\\[_-])${candidate}(?=$|[\\s.)\\]_-])`), ' ')
      .replace(/[()[\]{}._-]+/g, ' ')
      .trim();
    if (withoutYear.length > 0) {
      year = candidate;
      const idx = working.lastIndexOf(String(candidate));
      if (idx > 0) {
        working = working.slice(0, idx);
      }
    }
  }

  working = working
    .replace(RELEASE_TAG_RE, ' ')
    .replace(/[()[\]{}]+/g, ' ')
    .replace(/[._]+/g, ' ')
    .replace(/\s*[-:]\s*$/g, '')
    .replace(/\s+/g, ' ')
    .trim();

  return {
    raw,
    cleaned: working || raw,
    year,
  };
}

function mapRawItem(
  item: TmdbSearchResultRaw,
  forcedKind?: ItemKind,
): NormalizedTmdbResult | null {
  let kind: ItemKind | null = forcedKind ?? null;
  if (!kind) {
    if (item.media_type === 'movie') kind = 'movie';
    else if (item.media_type === 'tv') kind = 'episode';
  }
  if (!kind || typeof item.id !== 'number') return null;

  const title = (item.title ?? item.name ?? 'Untitled').trim();
  const dateStr = item.release_date ?? item.first_air_date;
  const genres = (item.genre_ids ?? [])
    .map((id) => TMDB_GENRE_NAMES[id])
    .filter((name): name is string => Boolean(name));

  return {
    tmdb_id: item.id,
    kind,
    title,
    year: parseYear(dateStr),
    overview: (item.overview ?? '').trim(),
    genres,
    poster_url: item.poster_path
      ? `${TMDB_IMAGE_BASE}/w342${item.poster_path}`
      : null,
    backdrop_url: item.backdrop_path
      ? `${TMDB_IMAGE_BASE}/w780${item.backdrop_path}`
      : null,
  };
}

async function fetchTmdbSearch(
  apiKey: string,
  endpoint: '/search/multi' | '/search/movie' | '/search/tv',
  params: Record<string, string>,
): Promise<TmdbSearchResultRaw[]> {
  const url = new URL(`${TMDB_API_BASE}${endpoint}`);
  url.searchParams.set('api_key', apiKey);
  url.searchParams.set('include_adult', 'false');
  url.searchParams.set('language', 'en-US');
  url.searchParams.set('page', '1');
  for (const [k, v] of Object.entries(params)) {
    url.searchParams.set(k, v);
  }

  let lastError: unknown;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const response = await fetch(url.toString(), {
        headers: { Accept: 'application/json' },
        signal: AbortSignal.timeout(10_000),
      });

      if (!response.ok) {
        if ((response.status === 429 || response.status >= 500) && attempt === 0) {
          continue;
        }
        let detail = '';
        try {
          const errJson = (await response.json()) as { status_message?: string };
          if (typeof errJson.status_message === 'string' && errJson.status_message.trim()) {
            detail = `: ${errJson.status_message.trim()}`;
          }
        } catch {
          // Ignore non-JSON error body.
        }
        throw new HttpError(
          502,
          `TMDB search failed with status ${response.status}${detail}`,
          'tmdb_error',
        );
      }

      const payload = (await response.json()) as { results?: TmdbSearchResultRaw[] };
      return Array.isArray(payload.results) ? payload.results : [];
    } catch (err) {
      if (err instanceof HttpError) throw err;
      lastError = err;
    }
  }

  const msg = lastError instanceof Error ? lastError.message : 'network error';
  throw new HttpError(502, `TMDB search failed (${msg})`, 'tmdb_error');
}

function dedupeAndRank(
  items: NormalizedTmdbResult[],
  parsed: ParsedTmdbQuery,
): NormalizedTmdbResult[] {
  const seen = new Set<string>();
  const unique: Array<{ item: NormalizedTmdbResult; index: number }> = [];
  for (const item of items) {
    const key = `${item.kind}:${item.tmdb_id}`;
    if (seen.has(key)) continue;
    seen.add(key);
    unique.push({ item, index: unique.length });
  }

  const targetTitle = normalizeTitleForCompare(parsed.cleaned);
  const rawTitle = normalizeTitleForCompare(parsed.raw);

  unique.sort((a, b) => {
    const score = (entry: NormalizedTmdbResult): number => {
      let s = 0;
      const candidateTitle = normalizeTitleForCompare(entry.title);
      if (parsed.year !== null && entry.year === parsed.year) s += 4;
      if (candidateTitle === targetTitle || candidateTitle === rawTitle) s += 2;
      else if (targetTitle.length > 0 && candidateTitle.startsWith(targetTitle)) s += 1;
      return s;
    };

    const diff = score(b.item) - score(a.item);
    return diff !== 0 ? diff : a.index - b.index;
  });

  return unique.slice(0, 15).map((entry) => entry.item);
}

async function fetchTmdbByImdbId(
  apiKey: string,
  imdbId: string,
): Promise<NormalizedTmdbResult[]> {
  const url = new URL(`${TMDB_API_BASE}/find/${encodeURIComponent(imdbId)}`);
  url.searchParams.set('api_key', apiKey);
  url.searchParams.set('external_source', 'imdb_id');
  url.searchParams.set('language', 'en-US');

  let lastError: unknown;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const response = await fetch(url.toString(), {
        headers: { Accept: 'application/json' },
        signal: AbortSignal.timeout(10_000),
      });

      if (!response.ok) {
        if ((response.status === 429 || response.status >= 500) && attempt === 0) {
          continue;
        }
        let detail = '';
        try {
          const errJson = (await response.json()) as { status_message?: string };
          if (typeof errJson.status_message === 'string' && errJson.status_message.trim()) {
            detail = `: ${errJson.status_message.trim()}`;
          }
        } catch {
          // Ignore non-JSON error body.
        }
        throw new HttpError(
          502,
          `TMDB IMDb lookup failed with status ${response.status}${detail}`,
          'tmdb_error',
        );
      }

      const payload = (await response.json()) as {
        movie_results?: TmdbSearchResultRaw[];
        tv_results?: TmdbSearchResultRaw[];
        tv_episode_results?: TmdbSearchResultRaw[];
      };

      const out: NormalizedTmdbResult[] = [];
      for (const item of payload.movie_results ?? []) {
        const mapped = mapRawItem(item, 'movie');
        if (mapped) out.push(mapped);
      }
      for (const item of payload.tv_results ?? []) {
        const mapped = mapRawItem(item, 'episode');
        if (mapped) out.push(mapped);
      }
      for (const item of payload.tv_episode_results ?? []) {
        const mapped = mapRawItem(item, 'episode');
        if (mapped) out.push(mapped);
      }
      return out.slice(0, 15);
    } catch (err) {
      if (err instanceof HttpError) throw err;
      lastError = err;
    }
  }

  const msg = lastError instanceof Error ? lastError.message : 'network error';
  throw new HttpError(502, `TMDB IMDb lookup failed (${msg})`, 'tmdb_error');
}

export async function searchTmdb(
  env: Env,
  query: string,
): Promise<NormalizedTmdbResult[]> {
  const parsed = parseSearchQuery(query);
  if (!parsed.raw) {
    throw new HttpError(400, 'Missing query parameter q', 'missing_query');
  }
  if (!env.TMDB_API_KEY) {
    throw new HttpError(500, 'TMDB_API_KEY is not configured on Worker', 'misconfigured');
  }

  // 0) Direct IMDb ID or IMDb URL lookup (e.g. tt31390406 or https://imdb.com/title/tt31390406/).
  const imdbId = extractImdbId(parsed.raw);
  if (imdbId) {
    return fetchTmdbByImdbId(env.TMDB_API_KEY, imdbId);
  }

  // 1) Try exact trimmed query first.
  const primaryRaw = await fetchTmdbSearch(env.TMDB_API_KEY, '/search/multi', {
    query: parsed.raw,
  });
  const collected: NormalizedTmdbResult[] = primaryRaw
    .map((item) => mapRawItem(item))
    .filter((item): item is NormalizedTmdbResult => item !== null);

  // 2) Fallback when TMDB returns nothing for queries with years or release tags.
  if (collected.length === 0 && parsed.cleaned.toLowerCase() !== parsed.raw.toLowerCase()) {
    const calls: Promise<NormalizedTmdbResult[]>[] = [
      fetchTmdbSearch(env.TMDB_API_KEY, '/search/multi', {
        query: parsed.cleaned,
      }).then((rows) =>
        rows
          .map((item) => mapRawItem(item))
          .filter((item): item is NormalizedTmdbResult => item !== null),
      ),
    ];

    if (parsed.year !== null) {
      calls.push(
        fetchTmdbSearch(env.TMDB_API_KEY, '/search/movie', {
          query: parsed.cleaned,
          year: String(parsed.year),
        }).then((rows) =>
          rows
            .map((item) => mapRawItem(item, 'movie'))
            .filter((item): item is NormalizedTmdbResult => item !== null),
        ),
        fetchTmdbSearch(env.TMDB_API_KEY, '/search/tv', {
          query: parsed.cleaned,
          first_air_date_year: String(parsed.year),
        }).then((rows) =>
          rows
            .map((item) => mapRawItem(item, 'episode'))
            .filter((item): item is NormalizedTmdbResult => item !== null),
        ),
      );
    }

    const settled = await Promise.allSettled(calls);
    for (const outcome of settled) {
      if (outcome.status === 'fulfilled') {
        collected.push(...outcome.value);
      }
    }
    if (collected.length === 0) {
      const rejected = settled.find((o) => o.status === 'rejected');
      if (rejected && rejected.status === 'rejected') {
        throw rejected.reason;
      }
    }
  }

  return dedupeAndRank(collected, parsed);
}
