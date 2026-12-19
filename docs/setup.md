# Homeflix Setup Guide (Cloudflare + Environment + App Build)

Everything you need to create the Cloudflare free-tier backend, collect every key/URL, configure [lib/env.dart](../lib/env.dart), and install the unified `com.harish.homeflix` APK on your phone and Android TV.

---

## Quick Links (Bookmarks)

| Service / Page | Direct URL | What you get there |
| --- | --- | --- |
| Cloudflare Dashboard | https://dash.cloudflare.com/ | Account login & Account ID |
| R2 Object Storage | https://dash.cloudflare.com/?to=/:account/r2/overview | Create private bucket `homeflix-media` |
| R2 API Tokens | https://dash.cloudflare.com/?to=/:account/r2/api-tokens | `R2_ACCESS_KEY_ID` & `R2_SECRET_ACCESS_KEY` |
| D1 SQL Databases | https://dash.cloudflare.com/?to=/:account/workers/d1 | View `homeflix-db` tables & rows |
| Workers KV | https://dash.cloudflare.com/?to=/:account/workers/kv/namespaces | View `PAIR_KV` pairing entries |
| Workers & Pages | https://dash.cloudflare.com/?to=/:account/workers-and-pages | Deployed Worker URL & logs |
| TMDB Sign Up | https://www.themoviedb.org/signup | Free TMDB account |
| TMDB API Settings | https://www.themoviedb.org/settings/api | `TMDB_API_KEY` (v3 auth) |
| Flutter SDK | https://docs.flutter.dev/get-started/install | `flutter` & Android toolchain |
| FFmpeg Downloads | https://ffmpeg.org/download.html | Optional `+faststart` MP4 remuxing |

---

## 1. Prerequisites

- Free **Cloudflare** account (R2 requires adding a payment method on Cloudflare while staying inside the free tier: 10 GB storage/month, 1M Class A ops, 10M Class B range-read ops, zero egress fees).
- Free **TMDB** account (movie/series search, posters, backdrops).
- Local tools:
  - **Node.js 20+** and **npm** (`cd worker && npm install`)
  - **Flutter SDK** (`flutter pub get`)
  - **ADB / Android SDK** (to install APKs on phone and TV)
  - **Optional `ffmpeg`** (only if you need to move the MP4 `moov` atom to the front for instant seeking)

---

## 2. Log In to Cloudflare Wrangler & Get Account ID

```bash
cd worker
npm install
npx wrangler login
npx wrangler whoami
```

Copy your **Account ID** from `wrangler whoami` (or from the URL in https://dash.cloudflare.com/ — it is the 32-character hex ID right after `dash.cloudflare.com/`). Save this as `R2_ACCOUNT_ID`.

---

## 3. Create the Private R2 Bucket & S3 API Keys

Videos and custom posters are stored cleanly under `movies/`, `series/`, and `posters/` in one private bucket.

### 3.1 Create the bucket

```bash
npx wrangler r2 bucket create homeflix-media
```

Or in the dashboard: open https://dash.cloudflare.com/?to=/:account/r2/overview → **Create bucket** → name it `homeflix-media` → leave **Public access disabled**.

### 3.2 Create R2 S3 API credentials (`aws4fetch` presigned URLs)

1. Open https://dash.cloudflare.com/?to=/:account/r2/api-tokens.
2. Click **Create API Token**.
3. Set:
   - **Token name**: `homeflix-signer`
   - **Permissions**: **Object Read & Write** (or **Object Read only**)
   - **Specify bucket(s)**: `homeflix-media`
4. Click **Create API Token** and copy:
   - **Access Key ID** → `R2_ACCESS_KEY_ID`
   - **Secret Access Key** → `R2_SECRET_ACCESS_KEY`

> Note: Native `libmpv` streaming on Android TV and Android phones does not use browser CORS, so no R2 CORS rules are needed.

---

## 4. Create the D1 Database & Apply Schema

```bash
npx wrangler d1 create homeflix-db
```

1. Copy the printed `database_id` into [worker/wrangler.jsonc](../worker/wrangler.jsonc) under `d1_databases[0].database_id`.
2. Run the schema migration ([worker/schema.sql](../worker/schema.sql)) on remote and local D1:

   ```bash
   npm run db:migrate:remote
   npm run db:migrate:local
   ```

You can inspect rows anytime at https://dash.cloudflare.com/?to=/:account/workers/d1.

---

## 5. Create the KV Namespace (6-Digit Pairing Codes)

```bash
npx wrangler kv namespace create PAIR_KV
```

Copy the printed `id` into [worker/wrangler.jsonc](../worker/wrangler.jsonc) under `kv_namespaces[0].id`, and set `R2_ACCOUNT_ID` under `"vars"`:

```jsonc
{
  "vars": {
    "R2_BUCKET_NAME": "homeflix-media",
    "R2_ACCOUNT_ID": "PASTE_YOUR_32_CHAR_CLOUDFLARE_ACCOUNT_ID",
    "PLAYBACK_URL_TTL_SECONDS": "21600",
    "PAIR_CODE_TTL_SECONDS": "600",
    "UPLOAD_PART_SIZE_BYTES": "52428800"
  },
  "r2_buckets": [
    { "binding": "MEDIA_BUCKET", "bucket_name": "homeflix-media" }
  ],
  "d1_databases": [
    {
      "binding": "DB",
      "database_name": "homeflix-db",
      "database_id": "PASTE_YOUR_D1_DATABASE_ID"
    }
  ],
  "kv_namespaces": [
    { "binding": "PAIR_KV", "id": "PASTE_YOUR_KV_NAMESPACE_ID" }
  ]
}
```

---

## 6. Get a Free TMDB API Key

1. Sign up or log in at https://www.themoviedb.org/signup.
2. Open https://www.themoviedb.org/settings/api → click **Create** → choose **Developer** (free non-commercial personal use).
3. Copy **API Key (v3 auth)** → `TMDB_API_KEY`.

---

## 7. Generate `ADMIN_TOKEN`, Set Secrets & Deploy Worker

Generate a random 64-character admin token:

```bash
openssl rand -hex 32
```

### 7.1 Local development (`worker/.dev.vars`)

```bash
cp worker/.dev.vars.example worker/.dev.vars
```

Fill in `worker/.dev.vars` (gitignored):

```dotenv
ADMIN_TOKEN=your-64-char-hex-admin-token
TMDB_API_KEY=your-tmdb-v3-api-key
R2_ACCESS_KEY_ID=your-r2-access-key-id
R2_SECRET_ACCESS_KEY=your-r2-secret-access-key
R2_ACCOUNT_ID=your-32-char-cloudflare-account-id
```

### 7.2 Production secrets & deploy

```bash
cd worker
npx wrangler secret put ADMIN_TOKEN
npx wrangler secret put TMDB_API_KEY
npx wrangler secret put R2_ACCESS_KEY_ID
npx wrangler secret put R2_SECRET_ACCESS_KEY
npx wrangler secret put R2_ACCOUNT_ID

npm run deploy
```

Wrangler prints your live Worker URL, e.g.:
`https://homeflix-worker.your-subdomain.workers.dev`

Verify it responds:

```bash
curl https://homeflix-worker.your-subdomain.workers.dev/health
# {"ok":true,"service":"homeflix-worker"}
```

---

## 8. Environment File Reference (`lib/env.dart` & Optional `envied`)

| Variable | Source | Worker Secret | Flutter `lib/env.dart` |
| --- | --- | --- | --- |
| `workerBaseUrl` | `wrangler deploy` output / https://dash.cloudflare.com/?to=/:account/workers-and-pages | — | Yes (TV & Mobile) |
| `ADMIN_TOKEN` / `adminToken` | `openssl rand -hex 32` | Yes | Mobile Admin (or entered in **Setup**) |
| `TMDB_API_KEY` | https://www.themoviedb.org/settings/api | Yes | Worker only |
| `R2_ACCOUNT_ID` | `npx wrangler whoami` | Yes (`vars` + Secret) | Worker only |
| `R2_BUCKET_NAME` | `homeflix-media` | Yes (`vars`) | Worker only |
| `R2_ACCESS_KEY_ID` | https://dash.cloudflare.com/?to=/:account/r2/api-tokens | Yes | Worker only |
| `R2_SECRET_ACCESS_KEY` | https://dash.cloudflare.com/?to=/:account/r2/api-tokens | Yes | Worker only |

Update `workerBaseUrl` and `adminToken` in [lib/env.dart](../lib/env.dart) before building release APKs.

### Optional: Obfuscate `lib/env.dart` with `envied`

```bash
flutter pub add envied
flutter pub add --dev envied_generator build_runner
```

Create a root `.env` (gitignored) with only client-side keys:

```dotenv
WORKER_BASE_URL=https://homeflix-worker.your-subdomain.workers.dev
ADMIN_TOKEN=your-64-char-hex-admin-token
```

Then annotate `Env` with `@Envied(path: '.env', obfuscate: true)` and run:

```bash
dart run build_runner build --delete-conflicting-outputs
```

---

## 9. Build & Install the Unified APK (`com.harish.homeflix`)

One APK automatically renders the **Netflix-style TV UI** on Android TV (`android.software.leanback`) and **Watch + Admin** on Android phones:

```bash
flutter build apk --release --split-per-abi
```

Generated APKs:
- `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (phones & 64-bit TVs)
- `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk` (older 32-bit TV sticks)
- `build/app/outputs/flutter-apk/app-x86_64-release.apk` (x86_64 TV emulators)

Install with ADB:

```bash
# Phone
adb -s <PHONE_SERIAL> install build/app/outputs/flutter-apk/app-arm64-v8a-release.apk

# Android TV (Developer Options -> ADB debugging)
adb connect <TV_IP>:5555
adb -s <TV_IP>:5555 install build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

---

## 10. Quick Test Video & First-Time Smoke Flow

1. **Phone Setup**: Open **Homeflix** → **Setup** → confirm Worker URL & `ADMIN_TOKEN` → **Save & Test Connection** → **Watch** → **Activate Watch**.
2. **Pair TV**: Open **Homeflix** on TV → Phone **TVs** tab → **Scan QR** or enter 6-digit code → **Approve TV**.
3. **Test Streaming Upload** (public Cloudflare-served MP4 supporting HTTP 206 ranges):
   - Paste `https://media.w3.org/2010/05/sintel/trailer.mp4` into **Add** → **Check link** → **Start Upload**.
   - Once **Uploads** hits `COMPLETED`, play it on TV and seek forward/back with the D-pad (`Left` / `Right` / `OK` / `Back`).
4. **Preparing your own MP4 files** for instant seeking:
   ```bash
   ffmpeg -i input.mp4 -c copy -movflags +faststart output.mp4
   ```
