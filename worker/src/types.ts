export type ItemKind = 'movie' | 'episode';
export type ItemStatus = 'processing' | 'ready' | 'failed';
export type JobStatus = 'pending' | 'running' | 'completed' | 'failed';

export interface Env {
  MEDIA_BUCKET: R2Bucket;
  DB: D1Database;
  PAIR_KV: KVNamespace;

  ADMIN_TOKEN: string;
  STREAM_SIGNING_SECRET?: string;
  TMDB_API_KEY?: string;
  R2_ACCESS_KEY_ID?: string;
  R2_SECRET_ACCESS_KEY?: string;
  R2_ACCOUNT_ID?: string;
  R2_BUCKET_NAME?: string;

  PAIR_RATE_LIMITER?: {
    limit(options: { key: string }): Promise<{ success: boolean }>;
  };

  PLAYBACK_URL_TTL_SECONDS?: string;
  PAIR_CODE_TTL_SECONDS?: string;
  UPLOAD_PART_SIZE_BYTES?: string;
  UPLOAD_PARALLEL?: string;
}

export interface ItemRow {
  id: string;
  kind: ItemKind;
  title: string;
  series_title: string | null;
  year: number | null;
  overview: string | null;
  genres: string;
  tmdb_id: number | null;
  poster_url: string | null;
  backdrop_url: string | null;
  r2_key: string | null;
  size_bytes: number | null;
  duration_s: number | null;
  season: number | null;
  episode: number | null;
  status: ItemStatus;
  created_at: string;
}

export interface JobRow {
  id: string;
  source_url: string;
  item_id: string;
  bytes_done: number;
  bytes_total: number | null;
  status: JobStatus;
  error: string | null;
  r2_upload_id: string | null;
  parts_json: string;
  created_at: string;
  updated_at: string;
}

export interface DeviceRow {
  id: string;
  name: string;
  token_hash: string;
  created_at: string;
  revoked: number;
}

export interface ProgressRow {
  device_id: string;
  item_id: string;
  position_s: number;
  updated_at: string;
}

export interface SubtitleRow {
  id: string;
  item_id: string;
  label: string;
  language: string | null;
  r2_key: string;
  created_at: string;
}

export interface TorrentRow {
  hash: string;
  name: string;
  magnet: string;
  size_bytes: number | null;
  file_index: number | null;
  file_name: string | null;
  position_s: number;
  duration_s: number | null;
  added_at: string;
  watched_at: string | null;
}

export interface CompletedPartRecord {
  partNumber: number;
  etag: string;
  bytes: number;
}

export interface LinkInspectionResult {
  url: string;
  reachable: boolean;
  status: number;
  size_bytes: number | null;
  content_type: string | null;
  accept_ranges: boolean;
  faststart_hint: 'ok' | 'moov_after_mdat' | 'unknown';
}
