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
  10765: 'Sci-Fi & Fantasy',
  10768: 'War & Politics',
  10770: 'TV Movie',
};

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

function parseYear(dateStr?: string): number | null {
  if (!dateStr || dateStr.length < 4) return null;
  const parsed = Number.parseInt(dateStr.slice(0, 4), 10);
  return Number.isFinite(parsed) ? parsed : null;
}

export async function searchTmdb(
  env: Env,
  query: string,
): Promise<NormalizedTmdbResult[]> {
  const trimmed = query.trim();
  if (!trimmed) {
    throw new HttpError(400, 'Missing query parameter q', 'missing_query');
  }
  if (!env.TMDB_API_KEY) {
    throw new HttpError(500, 'TMDB_API_KEY is not configured on Worker', 'misconfigured');
  }

  const url = new URL(`${TMDB_API_BASE}/search/multi`);
  url.searchParams.set('api_key', env.TMDB_API_KEY);
  url.searchParams.set('query', trimmed);
  url.searchParams.set('include_adult', 'false');
  url.searchParams.set('language', 'en-US');
  url.searchParams.set('page', '1');

  const response = await fetch(url.toString(), {
    headers: { Accept: 'application/json' },
  });

  if (!response.ok) {
    throw new HttpError(
      502,
      `TMDB search failed with status ${response.status}`,
      'tmdb_error',
    );
  }

  const payload = (await response.json()) as { results?: TmdbSearchResultRaw[] };
  const results = Array.isArray(payload.results) ? payload.results : [];

  return results
    .filter((item) => item.media_type === 'movie' || item.media_type === 'tv')
    .slice(0, 15)
    .map((item) => {
      const kind: ItemKind = item.media_type === 'tv' ? 'episode' : 'movie';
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
    });
}
