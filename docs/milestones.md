# Private TV Streaming App: Phases & Milestones

Derived from [master-plan.md](./master-plan.md). Phases are ordered to retire the riskiest technical unknowns first (Worker-to-R2 multi-GB copy and zero-storage HTTP range playback on real Android TV hardware) before building out the full UI.

---

## Phase 0 — Setup & Technical Spikes

**Goal:** Prove the two core streaming constraints end-to-end before writing app features.

### Milestones

- **M0.1 — Repository & Tooling Bootstrap**
  - Initialize Flutter project (`lib/core`, `lib/admin`, `lib/tv`, `lib/main_admin.dart`, `lib/main_tv.dart`) and `worker/` TypeScript Wrangler project (`wrangler.jsonc`, `schema.sql`).
  - Configure Cloudflare account bindings: private R2 bucket, D1 database, KV namespace, and R2 S3 API credentials (`R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_ACCOUNT_ID`) for `aws4fetch` URL signing.
  - Set up Android product flavors (`admin` and `tv`) with distinct `applicationId` values so both apps install side-by-side.
- **M0.2 — Spike: 2 GB Source-to-R2 Copy**
  - Prototype Worker multipart upload (~50 MB ranged parts via `Range` header) plus streamed `PUT` fallback when the source server lacks range support.
  - Validate Cloudflare Free Tier constraints (subrequest limit, memory/stream buffering, `waitUntil` wall-clock behavior, retry/resume of individual failed parts) using a real ~2 GB MP4 (`+faststart`, H.264 + AAC).
- **M0.3 — Spike: TV Range Playback & Seek (`media_kit`)**
  - Build a minimal release APK (`--flavor tv --release --split-per-abi`) using `media_kit` with `PlayerConfiguration(bufferSize: 64 * 1024 * 1024)` pointing at a 6-hour presigned R2 URL.
  - Verify HTTP `206 Partial Content` range requests, fast initial start, direct seeking to 90% without downloading intermediate bytes, buffer/buffering streams, and near-zero local disk usage on real Android TV / Google TV hardware.

**Phase 0 Exit Criteria:** A 2 GB video is copied into the private R2 bucket through the Worker, and a real TV plays it and seeks smoothly across the file using only range requests.

---

## Phase 1 — Backend API & Data Layer (Cloudflare Worker)

**Goal:** Implement the complete API surface, persistence, security model, and job state machine.

### Milestones

- **M1.1 — D1 Schema & Auth Middleware**
  - Create D1 tables (`items`, `jobs`, `progress`, `devices`) in `worker/schema.sql` (including any series/episode grouping fields needed for `Details`).
  - Implement Admin bearer-token verification against Worker secret (`ADMIN_TOKEN`).
  - Implement TV device-token verification by hashing the incoming token and checking `devices.token_hash` where `revoked = 0`.
- **M1.2 — Pairing Endpoints (KV + D1)**
  - `POST /pair/start`: generate 6-digit code + `poll_id`, store in KV with 10-minute TTL.
  - `POST /admin/pair/claim`: admin-authenticated endpoint that validates/deletes KV code, creates `devices` row with hashed random token, and exposes the raw token once to the poll entry.
  - `GET /pair/poll`: returns pending status or one-time device token, then cleans up KV.
  - Admin device listing & revocation endpoints (to support the Admin `TVs` screen).
- **M1.3 — Upload Jobs, Link Check & TMDB Proxy**
  - Link inspection (`HEAD` / small initial range check for content-length, content-type, range support, and optional `moov` atom check).
  - `POST /admin/upload` and `GET /admin/jobs/:id`: multipart upload orchestration, per-part retry, progress tracking (`bytes_done`, `bytes_total`, `status`, `error`), and automatic transition of `items.status` from `processing` to `ready` (or `failed`).
  - `GET /admin/tmdb/search?q=`: proxy TMDB search using server-side `TMDB_API_KEY` secret.
- **M1.4 — Library, Playback Signing & Progress Endpoints**
  - `POST /admin/items`, `PATCH /admin/items/:id`, `DELETE /admin/items/:id` (deleting the R2 video/poster objects alongside D1 rows), plus manual poster upload handling to R2.
  - `GET /items`, `GET /items/:id`: return library rows/details (signing any custom R2 poster keys if needed).
  - `GET /items/:id/play`: verify device token and return short JSON with 6-hour `aws4fetch` presigned R2 URL.
  - `PUT /items/:id/progress` and `GET /continue`: upsert and list per-device resume positions.

**Phase 1 Exit Criteria:** Every route in the API specification passes automated or scripted HTTP client tests (admin auth, device auth, upload job lifecycle, TMDB search, pairing, playback signing, and progress).

---

## Phase 2 — Shared Core, TV App UI & Custom Player

**Goal:** Build the shared Flutter foundation and the full Netflix-style Android TV interface and player.

### Milestones

- **M2.1 — Flutter Core Layer (`lib/core/`)**
  - `dio` API client with auth interceptors (Admin token vs. TV device token), typed models (`Item`, `Job`, `Device`, `Progress`, `PlaybackSession`), `flutter_secure_storage` wrappers, `flutter_riverpod` providers, and shared dark theme tokens (`#141414` background, `#1F1F1F` surface, `#E11D2E` accent, `#FFFFFF` / `#B3B3B3` text, bundled `Inter` font).
- **M2.2 — Android TV Manifest & D-Pad Navigation**
  - Configure TV `AndroidManifest.xml`: `LEANBACK_LAUNCHER`, `leanback` and `touchscreen` `required="false"`, 320x180 banner image, `configChanges="keyboard|keyboardHidden|navigation"`, and root Back-to-home behavior.
  - Wire `dpad` focus regions with focus memory, scroll-into-view, and focus styling (`scale: 1.08`, 3 px white border, soft glow, 150 ms ease-out), plus ~5% overscan safe-area padding.
- **M2.3 — TV Screens (`Home`, `Details`, `Search`)**
  - `Home`: top nav (`Home`, `Movies`, `Series`, `Search`), hero billboard (backdrop `w780`/`original`, gradient fade, title, 2-line overview, `Play` & `More Info`), and horizontal rows (`Continue Watching`, `Recently Added`, per-genre rows) using `cached_network_image` (`w342` posters).
  - `Details`: backdrop, metadata, `Play` / `Resume` / `Start over`, and season/episode list for series.
  - `Search`: system on-screen keyboard + live poster results grid.
- **M2.4 — Full-Screen Player & D-Pad Overlay**
  - Remote key bindings: `OK/Enter` (play/pause + show overlay), `Left/Right` tap (±10 s), `Left/Right` hold (accelerating scrub, seek on release), `Up/Down` (peek overlay without pausing), media keys (`Play/Pause`, `Rewind`, `Fast-forward`), `Back` (hide overlay, then exit & save position), 5-second auto-hide timer.
  - Overlay UI: top title/episode label; bottom 3-layer track (red played, light-grey buffered driven by buffer stream, dark empty) with elapsed/remaining timestamps; action buttons (play/pause, -10s, +10s, audio/subtitle track picker, next episode); center buffering spinner.

**Phase 2 Exit Criteria:** `Home`, `Details`, `Search`, and `Player` (with D-pad navigation, focus memory, 3-layer progress/buffer bar, and track selection) work cleanly with fixture/mock or seeded data.

---

## Phase 3 — End-to-End TV Playback Integration

**Goal:** Connect the TV app to the live Worker and R2 bucket for real-world streaming.

### Milestones

- **M3.1 — Live Library & Playback Wiring**
  - Connect `Home`, `Details`, `Search`, and `Player` to `GET /items`, `GET /items/:id`, and `GET /items/:id/play`.
  - Implement automatic 403/expiry recovery: if R2 returns `403` mid-playback (after 6-hour URL expiry), re-fetch `GET /items/:id/play` and resume seamlessly at the last playback position.
- **M3.2 — Release Build Streaming Verification**
  - Deploy release APK to the physical Android TV / Google TV.
  - Verify a video added via the API streams and seeks smoothly with zero full-file download.

**Phase 3 Exit Criteria:** A video ingested into R2 via the Worker plays end-to-end on the real TV in release mode with range-only transfers and 403-refresh handling.

---

## Phase 4 — Admin App (Phone)

**Goal:** Build the 5-screen phone app to manage the library, ingest links, monitor uploads, and edit metadata.

### Milestones

- **M4.1 — Setup & Library Screens**
  - `Setup`: enter and persist Worker URL and Admin secret token in `flutter_secure_storage` (with connection test).
  - `Library`: list all items with status chips (`processing`, `ready`, `failed`), edit metadata, and delete items (confirming R2 object + D1 row removal).
- **M4.2 — Add Video & TMDB / Poster Flow**
  - `Add video`: paste link (plus optional Android share-intent receiver), tap `Check link` (size, content-type, range support), search TMDB via Worker, select match to auto-fill editable fields (`title`, `year`, `overview`, `genres`, `poster`, `backdrop`), or fill manually and pick a custom poster via `image_picker` (uploaded to R2).
  - `Start upload` creates the item in `processing` and hands off to Cloudflare so the upload continues even if the phone locks or closes.
- **M4.3 — Uploads Monitor & Retry**
  - `Uploads`: poll `GET /admin/jobs/:id` for live progress bars, error states, and retry actions for failed jobs.

**Phase 4 Exit Criteria:** From the phone Admin app, an admin can check a link, auto-fill or manually set metadata/poster, start an upload, watch live progress until `ready`, edit details, and delete an item (cleaning up R2).

---

## Phase 5 — TV Pairing, Continue Watching & Full TV QA

**Goal:** Complete login-less pairing, cross-session resume, and pass the full hardware QA checklist.

### Milestones

- **M5.1 — Pairing Flow (`TV` + `Admin TVs` Screen)**
  - TV `Pairing` screen: calls `POST /pair/start`, displays large 6-digit code + QR (`qr_flutter` containing code + Worker URL), polls `GET /pair/poll` every 2 s, saves device token in secure storage, and routes to `Home`.
  - Admin `TVs` screen: scans QR (`mobile_scanner`) or enters 6-digit code to call `POST /admin/pair/claim` with a device name; lists paired devices with `Revoke` action.
- **M5.2 — Continue Watching & Position Persistence**
  - Save playback position via `PUT /items/:id/progress` every 15 s and on pause/exit.
  - Populate the `Continue Watching` row on TV `Home` from `GET /continue`, supporting `Resume` and `Start over` on `Details`.
- **M5.3 — Physical TV QA Pass**
  - Execute every item from the master plan test list on the real TV (release build):
    1. Open a 2 GB file and seek to 90%: starts within seconds, network logs show only HTTP range requests.
    2. Turn Wi-Fi off for 10 s mid-play: buffering spinner shows and playback recovers.
    3. Play for 3 hours continuously: memory remains flat.
    4. Navigate every screen using only D-pad arrows + OK; Back always exits to TV home screen cleanly.
    5. Pair a TV, revoke it from Admin (confirm TV is blocked), and re-pair.
    6. Interrupt an upload halfway and retry: job resumes or restarts cleanly.

**Phase 5 Exit Criteria:** Pairing, revocation, Continue Watching, and all 6 hardware QA scenarios pass on the target Android TV / Google TV.

---

## Phase 6 — Magnet & Torrent Links via Seedr (Later / Optional)

**Goal:** Feed magnet/torrent sources into the existing Worker upload pipeline without changing the TV or core R2 streaming architecture.

### Milestones

- **M6.1 — Seedr Integration**
  - Integrate unofficial Seedr API (`seedrcc` or Worker-side adapter) to accept magnet/torrent links, wait for completion in Seedr, and pass the resulting direct download URL into the existing `POST /admin/upload` pipeline.
- **M6.2 — Admin UI Addition**
  - Allow pasting magnet links in the Admin `Add video` screen with status feedback while Seedr fetches before R2 copy begins.

**Phase 6 Exit Criteria:** A magnet link added in the Admin app resolves through Seedr and completes the standard Worker-to-R2 ingestion into a playable TV item.
