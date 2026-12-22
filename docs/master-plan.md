# Private TV streaming app: master plan

18 Dec 2026 · @Someone

## Goal and decisions

A phone admin app adds videos by direct link; an Android TV app streams them from Cloudflare R2 in small byte ranges and never downloads the whole file. Both apps come from one Flutter codebase.

| Topic | Decision |
| --- | --- |
| Users | You and your TV family only |
| Platforms | Android TV and Google TV (TV app); Android phone (admin app) |
| Adding content | Direct download link now; magnet/torrent through Seedr later |
| Metadata | TMDB auto-fill (title, poster, backdrop, overview); manual edit and poster upload as fallback; no IMDb scraping |
| Login | None. TV pairs with a 6-digit code or QR scanned from the admin app |
| Backend | Cloudflare free tier only: Worker, R2, D1, KV. No VPS |
| Streaming | HTTP range requests plus a rolling player buffer. No full-file download on the TV |
| Look and feel | Netflix-style dark UI and player controls, with its own name and logo |

Use only videos you have the rights to.

## Architecture

Two Flutter apps talk to one Cloudflare Worker; the video itself travels from R2 to the TV.

[widget]

The admin app sends links and approvals to the Worker, which copies the file into R2 and records it in D1. The TV asks the Worker for the library and a short-lived playback URL, then reads the video from R2 directly in ranges.

## Streaming and buffering (core requirement)

The TV opens one HTTPS URL and the player asks R2 only for the byte ranges it needs. Nothing is saved on the TV.

1. The player sends a Range request and R2 answers with partial content (HTTP 206).
2. The player keeps a rolling cache ahead of the playhead and reports how much is cached (buffer stream) and whether it is waiting (buffering stream).
3. On a seek, the player drops the cache and requests bytes at the new position, so a jump never downloads what lies in between.
4. Closing the video frees the cache. Disk use on the TV stays near zero.

### Buffer settings (starting values, tune on the real TV)

| Setting | Start value | Reason |
| --- | --- | --- |
| Read-ahead cache | 64 MB via `PlayerConfiguration(bufferSize: …)`; package default is 32 MB | About 60 s of an 8 Mbps video |
| Spinner | Show while buffering is true | Honest feedback on slow Wi-Fi |
| Playback URL life | 6 hours; on a 403, fetch a new URL and resume at the same position | Long movies never break mid-play |
| Resume point | Save every 15 s and on pause or exit | Powers Continue Watching |

### Playback URL options

| Option | Pros | Cons | Decision |
| --- | --- | --- | --- |
| Presigned R2 URL issued by the Worker | No domain needed; bytes flow straight from R2; expires | No Cloudflare edge cache | Start here |
| Custom domain on the bucket | Cloudflare cache, WAF and access rules | Needs a domain; the bucket becomes public, so add access rules | Optional upgrade |
| Stream every range through the Worker | Token check on each request | Each range counts against the Worker’s free request cap | Avoid |
| r2.dev URL | Zero setup | Rate-limited, no cache; Cloudflare marks it development-only | Testing only |

Range reads are Class B operations. The free tier covers 10 million per month and egress is free, so personal use costs nothing here.

### File rules for smooth seeking

- MP4 needs the index at the front: `ffmpeg -i in.mp4 -c copy -movflags +faststart out.mp4`. Without it the player first reads the end of the file, so the start is slow.
- H.264 video with AAC audio plays on every TV with hardware decoding. HEVC works on most newer TVs. AC3 and DTS audio falls back to software decoding.
- MKV also supports range seeking.

## Backend on Cloudflare free tier

One Worker exposes the API. R2 holds the video files in a private bucket, D1 holds the library, and KV holds short-lived pairing codes.

| Part | Holds |
| --- | --- |
| Worker | API, upload jobs, TMDB proxy, playback URL signing |
| R2 bucket (private) | Video files, uploaded posters |
| D1 (SQL) | `items`, `jobs`, `progress`, `devices`, `subtitles`, `intros`, `torrents` |
| KV | Pairing codes, 10-minute expiry |

### Upload from link

1. Admin app sends the link to `POST /admin/upload`.
2. Worker sends a `HEAD` request to the source to read size, type and range support.
3. Worker copies the file into R2 as a multipart upload. Each part (about 50 MB) is fetched from the source with a `Range` header, so every Worker call stays short and a failed part can be retried.
4. Worker updates the job row (bytes copied, status). The admin app polls the job for a progress bar.
5. When the last part lands, the item becomes ready.

If the source does not support ranges, the fallback is one streamed put with a known content length. Phase 0 tests both paths with a 2 GB file before anything else is built.

### API

| Method and path | Caller | Purpose |
| --- | --- | --- |
| `POST /admin/upload` | Admin | Start a link-to-R2 job |
| `GET /admin/jobs/:id` | Admin | Progress and status |
| `GET /admin/tmdb/search?q=` | Admin | Search titles on TMDB |
| `POST /admin/items`, `PATCH /admin/items/:id`, `DELETE /admin/items/:id` | Admin | Create, edit, delete (delete also removes the R2 object) |
| `POST /admin/pair/claim` | Admin | Approve a TV’s code |
| `POST /pair/start`, `GET /pair/poll`, `POST /pair/ack` | TV | Get a code, wait for approval, then confirm the token is stored |
| `GET /items`, `GET /items/:id` | TV | Library rows and detail |
| `GET /items/:id/play` | TV | Short JSON with the presigned R2 URL |
| `PUT /items/:id/progress`, `GET /continue` | TV | Save and list resume points |
| `GET /torrents`, `PUT /torrents/:hash`, `DELETE /torrents/:hash` | TV, Phone | Saved torrents and the place in each, shared by all paired devices |
| `PUT /admin/items/:id/intro` | Admin | Mark or clear the intro for a season |

### Data

| Table | Fields |
| --- | --- |
| `items` | `id`, `kind` (`movie` or `episode`), `title`, `year`, `overview`, `genres`, `tmdb_id`, `poster_url`, `backdrop_url`, `r2_key`, `size_bytes`, `duration_s`, `season`, `episode`, `status`, `created_at` |
| `jobs` | `id`, `source_url`, `item_id`, `bytes_done`, `bytes_total`, `status`, `error` |
| `progress` | `device_id`, `item_id`, `position_s`, `updated_at` |
| `devices` | `id`, `name`, `token_hash`, `created_at`, `revoked` |
| `intros` | `show_key`, `season`, `start_s`, `end_s` |
| `torrents` | `hash`, `name`, `magnet`, `size_bytes`, `file_index`, `file_name`, `position_s`, `duration_s`, `added_at`, `watched_at` |

### Security

- Admin calls need a secret token stored as a Worker secret and in the admin app’s secure storage.
- TV calls need the device token issued at pairing. Revoking a device row blocks that TV.
- The R2 bucket stays private; only presigned URLs reach the files.
- TMDB poster images load from TMDB’s image host, so only the title text is stored in D1.

## Admin app (phone)

Five screens, one purpose: turn a link into a library entry with a poster, then approve TVs.

| Screen | What it does |
| --- | --- |
| Setup | Enter the Worker URL and admin token once; saved in secure storage |
| Library | List of items with a status chip (`processing`, `ready`, `failed`); edit, delete |
| Add video | Paste link, tap Check link (size, type, range support), search TMDB by title, pick a result or fill fields by hand, choose a poster from the gallery if needed, Start upload |
| Uploads | Live progress bars from the job endpoint, retry on failure |
| TVs | Scan the TV’s QR or type its 6-digit code to approve; list of paired devices with Revoke |

### Add-video flow

1. Paste the link (or share it into the app from a browser, as an optional extra).
2. App calls Check link; the Worker returns file size, content type and whether ranges work.
3. App searches TMDB through the Worker. The TMDB key stays on the server, never in the app.
4. Admin picks the match; title, year, overview, genres, poster and backdrop fill in. Every field stays editable.
5. Start upload; the item appears in Library as `processing` and flips to `ready` when the job finishes.

The upload keeps running on Cloudflare after the phone locks or the app closes.

## TV app: Netflix-style UI and player

Dark, poster-led screens that work with only a remote: arrows, OK, Back, Play/Pause.

### Theme

| Token | Value |
| --- | --- |
| Background | `#141414` |
| Card surface | `#1F1F1F` |
| Accent | Red `#E11D2E` for the logo, progress bar, Play button |
| Text | `#FFFFFF` primary, `#B3B3B3` secondary |
| Font | Inter, bundled in the app so it works offline |
| Images | Posters 2:3 (TMDB `w342`), backdrops 16:9 (`w780`; `original` only for the hero) |
| Focus effect | Scale `1.08`, 3 px white border, soft glow, 150 ms ease-out |
| Safe area | About 5% padding on every edge to survive TV overscan |

Name, logo and wordmark are your own; copy the layout and feel, not Netflix’s brand assets.

### Screens

| Screen | Content |
| --- | --- |
| Pairing | Big 6-digit code and QR; waits for approval, then goes to Home |
| Home | Top nav (Home, Movies, Series, Search); hero billboard with backdrop, gradient fade, title, two-line overview, Play and More Info; rows for Continue Watching, Recently Added, and one per genre |
| Details | Backdrop, title, year, runtime, genres, overview; Play or Resume, Start over; episode list for series |
| Search | System on-screen keyboard, live results grid |
| Player | Full-screen video with the overlay below |

Each row is one focus region that remembers the last focused poster; the focused poster scrolls into view. The `dpad` package supplies regions, focus memory and a focus-debug overlay.

### Player controls

Follows Android TV’s playback guideline: OK pauses, left and right skip, up and down peek.

| Remote key | Action |
| --- | --- |
| OK / Enter | Play or pause; overlay appears |
| Right / Left (tap) | Skip +10 s / back 10 s |
| Right / Left (hold) | Scrub with growing speed; release to seek |
| Up / Down | Peek the overlay without pausing |
| Play/Pause, Rewind, Fast-forward keys | Same as above |
| Back | Hide overlay; press again to leave and save the position |

The overlay hides itself 5 seconds after the last key press.

Overlay layout:

- Top: title and episode label.
- Bottom bar: three layers on one track, played (red), buffered (light grey, driven by the buffer stream) and empty (dark). Elapsed time on the left, remaining time on the right.
- Button row: play/pause, back 10, forward 10, audio and subtitles (from the player’s track list), next episode for series.
- Centre spinner whenever buffering is true.

### Android TV manifest checklist

- Launcher entry with the `LEANBACK_LAUNCHER` category.
- `leanback` and `touchscreen` features marked not required, so the APK installs on TVs.
- Banner image, 320 x 180 px.
- `configChanges` for `keyboard|keyboardHidden|navigation`, so a remote that sleeps and reconnects does not restart the app.
- Back always leads out of the app to the TV home screen.

## TV pairing without login

Only the admin can approve a TV, so nobody types a password on the remote.

1. TV calls `POST /pair/start`. Worker stores a random 6-digit code in KV for 10 minutes and returns it with a poll id.
2. TV shows the code in large type plus a QR that contains the code and the Worker URL.
3. Admin app scans the QR (or the admin types the code) and calls `POST /admin/pair/claim` with the admin token and a device name.
4. Worker creates a `devices` row and a random device token, and stores only its hash.
5. TV, polling `GET /pair/poll` every 2 seconds, receives the token, saves it in secure storage, confirms with `POST /pair/ack` (which deletes it from KV) and opens Home.
6. Every later TV request carries that token. Admin can revoke it from the TVs screen.

A code that expires or is used is deleted from KV. Since only the admin token can claim a code, guessing codes on the TV side gets nobody in.

## Project structure, packages, builds

One Flutter project with two entry points and two Android flavors, plus the Worker in the same repo.

```text
repo/
  lib/
    main_admin.dart      admin entry
    main_tv.dart         TV entry
    core/                api client, models, secure storage, theme tokens
    admin/               setup, library, add video, uploads, TVs
    tv/                  pairing, home, details, search, player
  android/               flavors: admin (phone), tv (Android TV)
  worker/
    src/index.ts         routes, upload jobs, TMDB proxy, URL signing
    schema.sql           D1 tables
    wrangler.jsonc       R2, D1, KV bindings
```

```bash
flutter run -t lib/main_admin.dart --flavor admin
flutter run -t lib/main_tv.dart --flavor tv
flutter build apk --release --split-per-abi -t lib/main_tv.dart --flavor tv
```

Each flavor gets its own application id, so the admin and TV apps install side by side. Release builds are needed to judge playback speed; `media_kit` is much slower in debug mode.

| Package | Used for | App |
| --- | --- | --- |
| `media_kit`, `media_kit_video`, `media_kit_libs_video` | Network playback, buffer and track streams | TV |
| `dpad` | TV focus regions and focus memory | TV |
| `qr_flutter` | Pairing QR | TV |
| `mobile_scanner` | Scan the pairing QR | Admin |
| `image_picker` | Manual poster | Admin |
| `dio` | API calls, progress | Both |
| `flutter_riverpod` | State management | Both |
| `cached_network_image` | Poster caching | Both |
| `flutter_secure_storage` | Admin token, device token | Both |
| `wrangler`, `aws4fetch` (Worker) | Deploy, sign R2 URLs | Backend |

Check current versions on pub.dev and npm when the project is created.

## Phases and timeline

Build the risky part first: copying a large file into R2 and playing it with seeks.

[chart]

Phase exits:

1. Setup and spikes: a 2 GB file is copied into R2 through the Worker, and your TV plays it and seeks inside it.
2. Backend: every route in the API table works from a test client.
3. TV app and player: Home, Details and Player show a library item with the overlay and the buffer bar.
4. First play on the TV: a video added through the API plays on the TV with no full download.
5. Admin app: add a video with TMDB details, watch upload progress, edit and delete.
6. Pairing, resume, TV QA: pairing works, Continue Watching works, and the test list passes on your own TV.
7. Magnet links (later, optional): Seedr feeds the same upload job.

## Risks, tests, later ideas, sources

### Risks

| Risk | Effect | Mitigation |
| --- | --- | --- |
| Worker copy of a multi-GB file hits free-tier limits | Upload fails | Ranged part-by-part copy; Phase 0 spike with a 2 GB file; fallback is a small VPS or Cloudflare Queues |
| Source link expires or needs a login | Job fails | Start the upload right after the link is made; retry with a new link |
| 4K HEVC or DTS audio on a weak TV | Stutter or no sound | Prefer H.264 + AAC; test on your own TV before adding content |
| MP4 index at the end of the file | Slow start, slow seeks | Remux with `+faststart`; optional check of the first bytes in Check link |
| Playback URL expires mid-movie | Playback stops | 6-hour life; refresh on 403 and resume at the same second |
| Wrong TMDB match | Wrong poster or plot | Result picker plus manual edit; show TMDB attribution (free for non-commercial use) |
| 10 GB free R2 storage fills up | Uploads blocked or billed | Roughly four 2.5 GB movies fit; paid storage is $0.015 per GB-month beyond that |
| Seedr’s unofficial API changes | Magnet feature breaks | Keep it optional and in the last phase |

### Test list

- Open a 2 GB file and seek to 90%: playback starts within a few seconds and the network log shows only range requests.
- Turn Wi-Fi off for 10 seconds mid-play: the spinner shows and playback recovers.
- Play for 3 hours: memory stays flat.
- Reach every screen with arrows and OK only; Back always ends at the TV home screen.
- Pair, revoke, pair again.
- Cut an upload halfway and retry: the job resumes or restarts cleanly.

### Later ideas

- Magnet and torrent links through Seedr (unofficial API) feeding the same upload job.
- Thumbnail previews while scrubbing.
- Subtitle files (`.srt`, `.vtt`) stored in R2 next to the video.
- Server-side remux to faststart MP4 if a small VPS is added.
- Per-person profiles and watch lists.

### Sources

Checked through search excerpts on 2026-12-18; confirm details when building.

- R2 pricing
- R2 public buckets and custom domains
- R2 multipart upload from Workers
- Cloudflare on range requests for video
- Android TV playback controls
- Android TV remote and D-pad rules
- media_kit
- dpad package
- TMDB image basics
- URL-to-R2 streaming Worker example
- seedrcc (unofficial Seedr client)
