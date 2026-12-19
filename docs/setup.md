# Homeflix Setup Guide

You only need **your own free Cloudflare backend**. Once deployed, download the Phone & TV APKs from GitHub Releases and connect them straight from your phone — no PC, CLI, or Flutter SDK required.

---

## Option 1 — 1-Click Deploy to Cloudflare (Recommended)

1. Generate your own strong **`ADMIN_TOKEN`** (never use a shared default token) and save it somewhere safe:
   ```bash
   # macOS / Linux / Git Bash
   openssl rand -hex 32
   ```
   ```powershell
   # Windows PowerShell
   -join ((1..32) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })
   ```
2. *(Optional)* Get a free **`TMDB_API_KEY`** (v3) from https://www.themoviedb.org/settings/api — or leave it blank and enter titles/posters manually.
3. Click the **Deploy to Cloudflare** button in [`README.md`](../README.md) (or open `https://deploy.workers.cloudflare.com/?url=https://github.com/Harish-Srinivas-07/homeflix/tree/master/worker`).
4. Log in to Cloudflare — it clones the `worker/` template and auto-creates your private **R2 bucket**, **D1 database**, and **KV namespace**.
5. Paste your **`ADMIN_TOKEN`** (and optional **`TMDB_API_KEY`**) → click **Deploy** and copy your live `https://...workers.dev` Worker URL.
   - No R2 API keys or Account ID required — playback automatically uses a signed Worker `/stream` HTTP Range route backed by your private R2 bucket.
   - D1 tables are automatically created on the first request — no manual migration needed.

> **Optional direct R2 presigned URLs:** If you prefer direct `r2.cloudflarestorage.com` URLs instead of streaming through the Worker, add `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, and `R2_SECRET_ACCESS_KEY` as Worker secrets. Homeflix switches automatically when all three are present.

---

## Connect the Prebuilt Apps (No Coding Needed)

1. Download the Phone APK (`Homeflix_<version>_arm64-v8a.apk`) and TV APK (`Homeflix_<version>_tv-arm64-v8a.apk` or `tv-armeabi-v7a`) from **GitHub Releases**.
2. **Phone (Watch + Admin):**
   - Open **Homeflix** → **Setup** tab.
   - Paste your **Worker URL** and **ADMIN_TOKEN** → tap **Save & Test Connection**.
   - Go to **Watch** → **Activate Watch**.
3. **Android TV (Reverse QR Setup):**
   - Open **Homeflix** on TV (on the same Wi-Fi as your phone).
   - Because no Worker URL is set yet, the TV displays a **Connect your server** QR code pointing to a one-time local setup link (`http://<tv-ip>:<port>/?t=<token>`).
   - Scan it with **your phone camera** (opens a tiny page served directly by the TV) — or scan it with **Homeflix Admin → TVs → Scan QR** to send your Worker URL automatically.
   - Your `ADMIN_TOKEN` is **never** sent to the TV. Once verified via `/health`, the TV closes the temp link and switches straight to the 6-digit pairing QR screen.
4. **Pair TV:** In **Homeflix Admin → TVs**, scan the TV's 6-digit pairing QR (or enter the code) → **Approve TV**.

> **Router AP isolation note:** If your Wi-Fi blocks phone-to-TV connections (e.g., guest Wi-Fi), connect both to the main home network — or build a TV APK with `--dart-define=WORKER_BASE_URL=<your-url>`.

---

## Option 2 — Manual Cloudflare Setup

### Quick Links

| Service / Page | Direct URL | What you get |
| --- | --- | --- |
| Cloudflare Dashboard | https://dash.cloudflare.com/ | Account ID |
| R2 Object Storage | https://dash.cloudflare.com/?to=/:account/r2/overview | Create private bucket `homeflix-media` |
| R2 API Tokens | https://dash.cloudflare.com/?to=/:account/r2/api-tokens | `R2_ACCESS_KEY_ID` & `R2_SECRET_ACCESS_KEY` |
| D1 SQL Databases | https://dash.cloudflare.com/?to=/:account/workers/d1 | View `homeflix-db` tables |
| Workers KV | https://dash.cloudflare.com/?to=/:account/workers/kv/namespaces | View `PAIR_KV` pairing codes |
| Workers & Pages | https://dash.cloudflare.com/?to=/:account/workers-and-pages | Deployed Worker URL & logs |
| TMDB API Settings | https://www.themoviedb.org/settings/api | `TMDB_API_KEY` (v3 auth) |

### Steps

```bash
cd worker
npm install
npx wrangler login
npx wrangler whoami   # Copy your 32-char Account ID

npx wrangler r2 bucket create homeflix-media
npx wrangler d1 create homeflix-db
npx wrangler kv namespace create PAIR_KV
```

Copy the placeholder config to `wrangler.local.jsonc` (gitignored) and fill in your `R2_ACCOUNT_ID`, D1 `database_id`, and KV `id`:

```bash
cp wrangler.jsonc wrangler.local.jsonc
```

Generate a random `ADMIN_TOKEN` (`openssl rand -hex 32`), copy `.dev.vars.example` to `.dev.vars` for local dev, then upload production secrets and deploy:

```bash
npx wrangler secret put ADMIN_TOKEN -c wrangler.local.jsonc
npx wrangler secret put TMDB_API_KEY -c wrangler.local.jsonc
npx wrangler secret put R2_ACCESS_KEY_ID -c wrangler.local.jsonc
npx wrangler secret put R2_SECRET_ACCESS_KEY -c wrangler.local.jsonc
npx wrangler secret put R2_ACCOUNT_ID -c wrangler.local.jsonc

npm run deploy:local
```

> D1 tables are auto-created on the first non-`/health` request.

Verify your Worker is live:

```bash
curl https://homeflix-worker.<your-subdomain>.workers.dev/health
# {"ok":true,"service":"homeflix-worker"}
```

---

## Option 3 — Build APKs Locally or in a Fork

Fresh clones compile and pass tests with **zero config files** (`lib/core/config.dart` uses `--dart-define` with safe defaults).

```bash
# Universal Phone + Admin APKs (enter Worker URL in Setup tab)
flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64

# Universal TV-only APKs (connect via Reverse QR)
flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64 \
  -t lib/main_tv.dart \
  --obfuscate --split-debug-info=build/symbols
```

> Without `android/key.properties`, Gradle falls back cleanly to debug signing so fresh clones build immediately. To publish signed OTA-updatable releases from a fork, add `ANDROID_KEYSTORE_BASE64`, `ANDROID_STORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` (and optionally `WORKER_BASE_URL`) as GitHub Actions secrets. Never add `ADMIN_TOKEN` to CI.

### Available `dart-define` Keys

| Key | Default | Purpose |
| --- | --- | --- |
| `WORKER_BASE_URL` | `""` | Optional pre-baked Worker URL. Leave empty for universal APKs (Phone Setup + TV Reverse QR). |
| `UPDATE_REPO` | `""` | Optional GitHub `owner/repo` slug for OTA updates. Empty disables startup checks; CI sets this to `${{ github.repository }}`. |
| `UPDATE_BRANCH` | `master` | Branch hosting `CHANGELOG.md` for update notes. |
| `APP_NAME` | `Homeflix` | Display title inside Flutter `MaterialApp`. |

---

## Quick Smoke Test Video

1. Paste `https://media.w3.org/2010/05/sintel/trailer.mp4` into **Admin → Add**.
2. Tap **Check link** → **Start Upload**.
3. Once **Uploads** shows `COMPLETED`, play it on TV and test D-pad seeking.
4. For your own MP4s, ensure fast seeking with:
   ```bash
   ffmpeg -i input.mp4 -c copy -movflags +faststart output.mp4
   ```
