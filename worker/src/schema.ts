const SCHEMA_STATEMENTS: readonly string[] = [
  `CREATE TABLE IF NOT EXISTS items (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL CHECK (kind IN ('movie', 'episode')),
    title TEXT NOT NULL,
    series_title TEXT,
    year INTEGER,
    overview TEXT,
    genres TEXT NOT NULL DEFAULT '[]',
    tmdb_id INTEGER,
    poster_url TEXT,
    backdrop_url TEXT,
    r2_key TEXT,
    size_bytes INTEGER,
    duration_s INTEGER,
    season INTEGER,
    episode INTEGER,
    status TEXT NOT NULL DEFAULT 'processing' CHECK (status IN ('processing', 'ready', 'failed')),
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  )`,
  `CREATE INDEX IF NOT EXISTS idx_items_status_created
    ON items (status, created_at DESC)`,
  `CREATE INDEX IF NOT EXISTS idx_items_tmdb_kind
    ON items (tmdb_id, kind, season, episode)`,
  `CREATE TABLE IF NOT EXISTS jobs (
    id TEXT PRIMARY KEY,
    source_url TEXT NOT NULL,
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    bytes_done INTEGER NOT NULL DEFAULT 0,
    bytes_total INTEGER,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'running', 'completed', 'failed')),
    error TEXT,
    r2_upload_id TEXT,
    parts_json TEXT NOT NULL DEFAULT '[]',
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
  )`,
  `CREATE INDEX IF NOT EXISTS idx_jobs_item_id
    ON jobs (item_id)`,
  `CREATE TABLE IF NOT EXISTS job_leases (
    job_id TEXT PRIMARY KEY REFERENCES jobs(id) ON DELETE CASCADE,
    owner TEXT NOT NULL,
    expires_at TEXT NOT NULL
  )`,
  `CREATE TABLE IF NOT EXISTS devices (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    token_hash TEXT NOT NULL UNIQUE,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    revoked INTEGER NOT NULL DEFAULT 0
  )`,
  `CREATE INDEX IF NOT EXISTS idx_devices_token_hash
    ON devices (token_hash)`,
  `CREATE TABLE IF NOT EXISTS progress (
    device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    position_s INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL DEFAULT (datetime('now')),
    PRIMARY KEY (device_id, item_id)
  )`,
  `CREATE INDEX IF NOT EXISTS idx_progress_device_updated
    ON progress (device_id, updated_at DESC)`,
  `CREATE TABLE IF NOT EXISTS subtitles (
    id TEXT PRIMARY KEY,
    item_id TEXT NOT NULL REFERENCES items(id) ON DELETE CASCADE,
    label TEXT NOT NULL,
    language TEXT,
    r2_key TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
  )`,
  `CREATE INDEX IF NOT EXISTS idx_subtitles_item_id
    ON subtitles (item_id)`,
  `CREATE TABLE IF NOT EXISTS intros (
    show_key TEXT NOT NULL,
    season INTEGER NOT NULL,
    start_s INTEGER NOT NULL,
    end_s INTEGER NOT NULL,
    PRIMARY KEY (show_key, season)
  )`,
  `CREATE TABLE IF NOT EXISTS torrents (
    hash TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    magnet TEXT NOT NULL,
    size_bytes INTEGER,
    file_index INTEGER,
    file_name TEXT,
    position_s INTEGER NOT NULL DEFAULT 0,
    duration_s INTEGER,
    added_at TEXT NOT NULL DEFAULT (datetime('now')),
    watched_at TEXT
  )`,
];

const schemaReady = new WeakMap<D1Database, Promise<void>>();

/**
 * Ensures the D1 schema exists on first use (so 1-click "Deploy to Cloudflare"
 * works immediately without manually running `schema.sql`).
 * Runs at most once per Worker isolate per D1 binding.
 */
export function ensureSchema(db: D1Database): Promise<void> {
  const existing = schemaReady.get(db);
  if (existing) return existing;

  const task = (async () => {
    for (const sql of SCHEMA_STATEMENTS) {
      await db.prepare(sql).run();
    }
  })().catch((err) => {
    schemaReady.delete(db);
    throw err;
  });

  schemaReady.set(db, task);
  return task;
}
