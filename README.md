<div align="center">
  <img src="docs/homeflix.png" alt="Homeflix Logo" width="110" />
  <h1>Homeflix</h1>
  <p><strong>Self-hosted personal streaming for Android TV &amp; Android phones</strong><br />Powered by Flutter, <code>libmpv</code> (<code>media_kit</code>), and Cloudflare Workers (R2 · D1 · KV).</p>
  <p>
    <a href="https://github.com/Harish-Srinivas-07/homeflix/releases/latest"><img alt="Latest Release" src="https://img.shields.io/github/v/release/Harish-Srinivas-07/homeflix?color=E50914&style=flat-square" /></a>
    <img alt="Flutter" src="https://img.shields.io/badge/Flutter-3.50-02569B?style=flat-square&logo=flutter&logoColor=white" />
    <img alt="Cloudflare Workers" src="https://img.shields.io/badge/Cloudflare-Workers%20%2B%20R2-F38020?style=flat-square&logo=cloudflare&logoColor=white" />
    <img alt="Platform" src="https://img.shields.io/badge/Platform-Android%20%26%20Android%20TV-3DDC84?style=flat-square&logo=android&logoColor=white" />
    <a href="LICENSE"><img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-blue?style=flat-square" /></a>
  </p>
  <p>
    <a href="https://deploy.workers.cloudflare.com/?url=https://github.com/Harish-Srinivas-07/homeflix/tree/master/worker"><img src="https://deploy.workers.cloudflare.com/button" alt="Deploy to Cloudflare" /></a>
  </p>
</div>

---

## Features

- **1-Click Self-Hosted Setup** — Deploy your own free Cloudflare Worker in one click (**Deploy to Cloudflare** button, auto-creates D1 tables on first request). Connect your Phone via **Setup** and your TV via **Reverse QR** — zero laptop, CLI, or hardcoded URLs required.
- **Dedicated TV-Only &amp; Phone APKs** — Separate lean TV build (`lib/main_tv.dart`, zero Admin/share code) alongside the full Phone Watch + Admin APK (`lib/main.dart`).
- **Unified Netflix-Style Player** — Built on `media_kit` (`libmpv`) with centered transport controls, smooth duration-aware D-pad hold-to-scrub with live peek-seek bubble &amp; offset badge (TV), tap/double-tap gestures &amp; drag seek bar (phone), large drop-shadowed subtitles (no black box), and a TV-remote-friendly slide-over **Audio &amp; Subtitles** side panel.
- **Direct Streaming &amp; Resume Sync** — Plays directly from a **private Cloudflare R2 bucket** via presigned HTTP Range URLs, auto-refreshes expired `403` URLs mid-stream, and syncs resume progress across TV and phone.
- **Mobile Admin Suite** — Add videos by direct link or browser Share Intent, track parallel multipart uploads, search **TMDB / IMDb** to fetch or edit metadata &amp; upload custom posters, approve TV pairing codes via QR/PIN, and revoke or long-press delete revoked devices.
- **Built-in OTA Updater** — Checks GitHub Releases, auto-picks the exact TV/phone ABI APK, renders formatted `CHANGELOG.md` notes, streams with a real `%` / `MB` progress bar + `Cancel`, verifies SHA-256 natively, and launches the Android installer.

---

## Downloads (`v1.0.6`)

Grab the latest release from [**GitHub Releases**](https://github.com/Harish-Srinivas-07/homeflix/releases/latest):

| Device | Asset | Size | Entrypoint |
| --- | --- | ---: | --- |
| **Android TV (64-bit)** | `Homeflix_1.0.6_tv-arm64-v8a.apk` | 17.91 MiB | `lib/main_tv.dart` |
| **Android TV (32-bit)** | `Homeflix_1.0.6_tv-armeabi-v7a.apk` | 16.95 MiB | `lib/main_tv.dart` |
| **Phone (64-bit)** | `Homeflix_1.0.6_arm64-v8a.apk` | 18.65 MiB | `lib/main.dart` |
| **Phone (32-bit)** | `Homeflix_1.0.6_armeabi-v7a.apk` | 17.78 MiB | `lib/main.dart` |

> Both APKs share the same application ID (`com.harish.homeflix`) and release signing key. The in-app updater automatically picks `tv-<abi>` on TV builds and never installs a TV APK on a phone.

---

## Screenshots

### Android TV (`1280×720`)

| TV Server Setup (Reverse QR) | TV Pairing (QR + PIN) |
| :---: | :---: |
| ![TV Server Setup](docs/screenshots/tv_apk_0_server_setup.png) | ![TV Pairing](docs/screenshots/tv_apk_1_pairing.png) |

| TV Home | TV Details |
| :---: | :---: |
| ![TV Home](docs/screenshots/tv_apk_2_home.png) | ![TV Details](docs/screenshots/tv_apk_3_details.png) |

| TV Player (Netflix-style Subtitles) | TV Player (Peek-Seek Scrubbing) |
| :---: | :---: |
| ![TV Player Normal](docs/screenshots/player_1_normal_tv.png) | ![TV Player Peek-Seek](docs/screenshots/player_peek_seek_tv.png) |

| TV Player (Episode Buffering) | TV Audio Side Panel |
| :---: | :---: |
| ![TV Player Buffering](docs/screenshots/player_2_buffer_tv.png) | ![TV Audio Panel](docs/screenshots/player_3_audio_tv.png) |

| TV Subtitles Side Panel | TV Quit Confirmation |
| :---: | :---: |
| ![TV Subtitles Panel](docs/screenshots/player_4_subtitle_tv.png) | ![TV Quit Dialog](docs/screenshots/tv_apk_4_quit_dialog.png) |

### Mobile Player (`844×390` landscape)

| Phone Player | Phone Audio &amp; Subtitles Panel |
| :---: | :---: |
| ![Phone Player](docs/screenshots/player_5_normal_phone.png) | ![Phone Track Panel](docs/screenshots/player_6_panel_phone.png) |

### Mobile Admin (`390×844`)

| Worker Setup | Edit Metadata (TMDB / IMDb Search) | Paired Devices (Revoke &amp; Delete) |
| :---: | :---: | :---: |
| <img src="docs/screenshots/admin_setup_phone.png" width="240" alt="Admin Worker Setup" /> | <img src="docs/screenshots/admin_7_edit_metadata.png" width="240" alt="Admin Edit Metadata" /> | <img src="docs/screenshots/admin_8_tvs_revoked.png" width="240" alt="Admin Paired Devices" /> |

---

## Architecture

```mermaid
flowchart LR
  TV["Android TV App\n(lib/main_tv.dart)"] -->|Device token| W["Cloudflare Worker\n(homeflix-worker)"]
  Mobile["Android Phone App\nWatch + Admin (lib/main.dart)"] -->|Admin / Device token| W
  W --> D1[("D1 SQL\n(homeflix-db)")]
  W --> KV[("KV\n(PAIR_KV)")]
  W --> TMDB["TMDB API v3"]
  W -->|Presigned Range URL| R2[("Private R2 Bucket\n(homeflix-media)")]
  TV -.->|Direct libmpv stream| R2
  Mobile -.->|Direct libmpv stream| R2
```

---

## Setup &amp; Scripts Reference

For the full walkthrough (1-click deploy, manual steps, and fork/CI guide), see [**docs/setup.md**](docs/setup.md).

### Quick Start (1-Click Cloudflare Deploy + Prebuilt APKs)

**Before clicking Deploy:**
1. Generate your own strong **`ADMIN_TOKEN`** (never use a shared/public default — anyone who knows it controls your library) and save it somewhere safe:
   ```bash
   # macOS / Linux / Git Bash
   openssl rand -hex 32
   ```
   ```powershell
   # Windows PowerShell
   -join ((1..32) | ForEach-Object { '{0:x2}' -f (Get-Random -Maximum 256) })
   ```
2. *(Optional)* Get a free **`TMDB_API_KEY`** from [themoviedb.org/settings/api](https://www.themoviedb.org/settings/api) for auto-search &amp; posters — **or leave it blank** and enter titles/posters manually.

**Then deploy (no R2 API keys, no Account ID, no laptop/CLI needed):**
1. Click [**Deploy to Cloudflare**](https://deploy.workers.cloudflare.com/?url=https://github.com/Harish-Srinivas-07/homeflix/tree/master/worker) at the top of this page, log in, and let Cloudflare auto-create your R2 bucket, D1 database, and KV namespace.
2. Paste your **`ADMIN_TOKEN`** (and optional **`TMDB_API_KEY`**) → click **Deploy**. *(D1 tables are auto-created on first request, and playback streams through a signed `/stream` HTTP Range route automatically — no R2 S3 keys required.)*
3. Download the Phone &amp; TV APKs from [**GitHub Releases**](https://github.com/Harish-Srinivas-07/homeflix/releases/latest).
4. On your **Phone**, open **Setup** → paste your **Worker URL** and **`ADMIN_TOKEN`** → **Save &amp; Test Connection**.
5. On your **TV**, scan the **Connect your server** Reverse QR with your phone camera (or **Homeflix Admin → TVs → Scan QR**) to send your Worker URL, then approve the 6-digit pairing code.

> **Power users:** Want direct `r2.cloudflarestorage.com` presigned URLs instead of Worker streaming? Optionally add `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, and `R2_SECRET_ACCESS_KEY` as Worker secrets — Homeflix auto-detects and switches to direct presigned URLs.
>
> Prefer manual CLI setup? See [docs/setup.md](docs/setup.md#option-2--manual-cloudflare-setup) — copy `worker/wrangler.jsonc` to gitignored `worker/wrangler.local.jsonc`.

### 1. Prerequisites

- **Cloudflare account** (free tier: R2, D1, KV, Workers)
- **TMDB v3 API key** (free developer account)
- **Node.js 20+** and **npm**
- **Flutter SDK 3.50+** (Dart 3.13+) and Android SDK (JDK 21 recommended for AGP 9.3)
- **ADB** for sideloading APKs (optional `ffmpeg` for MP4 `+faststart` remuxing)

### 2. Cloudflare Worker Backend (`worker/`)

```bash
cd worker
npm install
npx wrangler login
npx wrangler whoami   # Note your Account ID
```

Provision resources (once):

```bash
npx wrangler r2 bucket create homeflix-media
npx wrangler d1 create homeflix-db
npx wrangler kv namespace create PAIR_KV
```

Copy [`worker/wrangler.jsonc`](worker/wrangler.jsonc) to `worker/wrangler.local.jsonc` (gitignored) and fill in `database_id`, `kv_namespaces[0].id`, and `R2_ACCOUNT_ID`, then configure local dev vars and production secrets:

```bash
cp .dev.vars.example .dev.vars   # Fill in local secrets (gitignored)

npx wrangler secret put ADMIN_TOKEN
npx wrangler secret put TMDB_API_KEY
npx wrangler secret put R2_ACCESS_KEY_ID
npx wrangler secret put R2_SECRET_ACCESS_KEY
npx wrangler secret put R2_ACCOUNT_ID
```

Apply database migrations and deploy:

```bash
npm run db:migrate:remote
npm run typecheck
npm test
npm run deploy
```

Verify the deployed Worker:

```bash
curl https://homeflix-worker.<your-subdomain>.workers.dev/health
# {"ok":true,"service":"homeflix-worker"}
```

#### `worker/package.json` Scripts

| Script | Command | Purpose |
| --- | --- | --- |
| `npm run dev` | `wrangler dev` | Local Worker dev server (uses `worker/.dev.vars`) |
| `npm run deploy` | `wrangler deploy` | Deploy Worker to Cloudflare |
| `npm run typecheck` | `tsc --noEmit` | TypeScript type checking |
| `npm run db:migrate:local` | `wrangler d1 execute homeflix-db --local --file=./schema.sql` | Apply schema to local D1 |
| `npm run db:migrate:remote` | `wrangler d1 execute homeflix-db --remote --file=./schema.sql` | Apply schema to production D1 |
| `npm test` | `npm run build:test && node --test test/*.test.mjs` | Bundle &amp; run Worker unit tests |

### 3. Flutter App Configuration

Fresh clones compile and pass tests with **zero config files** — universal APKs take the Worker URL at runtime via the Phone **Setup** tab and TV **Reverse QR**.

To optionally bake a default Worker URL or OTA update repo into a local build, pass `--dart-define`:

```bash
flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64 \
  --dart-define=WORKER_BASE_URL=https://homeflix-worker.<your-subdomain>.workers.dev
```

Leave `ADMIN_TOKEN` out of client builds — enter it inside the phone app's **Setup** tab (stored securely in `flutter_secure_storage`).

```bash
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
```

### 4. Android Release Signing (One-Time)

Create a fixed keystore so future OTA updates keep the same signature:

```bash
keytool -genkey -v -keystore android/homeflix.jks -keyalg RSA -keysize 2048 -validity 10000 -alias homeflix
```

Create `android/key.properties` (gitignored):

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=homeflix
storeFile=../homeflix.jks
```

> Back up `android/homeflix.jks` and passwords safely. Both `*.jks` and `android/key.properties` are gitignored.

### 5. Local Build &amp; ADB Install

Both `isMinifyEnabled = true`, `isShrinkResources = true`, and `useLegacyPackaging = true` are enabled in [`android/app/build.gradle.kts`](android/app/build.gradle.kts) with keep rules in [`android/app/proguard-rules.pro`](android/app/proguard-rules.pro).

**Phone + Admin split APKs (`arm64-v8a` + `armeabi-v7a`):**

```bash
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64
```

**TV-only split APKs (obfuscated, no Admin/share code):**

```bash
flutter build apk --release --split-per-abi \
  --target-platform android-arm,android-arm64 \
  -t lib/main_tv.dart \
  --obfuscate --split-debug-info=build/symbols
```

> **Windows PowerShell tip:** If Kotlin incremental cache throws a `cacheable` error, set `$env:GRADLE_OPTS = "-Dorg.gradle.project.kotlin.incremental=false"` and use JDK 21 (`$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"`).

**Install via ADB:**

```bash
# Phone
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk

# Android TV (Developer Options -> ADB debugging)
adb connect <TV_IP>:5555
adb -s <TV_IP>:5555 install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

### 6. Automated GitHub Actions Releases

Pushing to `master` (or `main`) runs [`.github/workflows/android-build.yml`](.github/workflows/android-build.yml), which builds all 4 APKs (2 phone + 2 TV-only), verifies every APK's SHA-256 signature against `homeflix.jks`, extracts release notes from [`CHANGELOG.md`](CHANGELOG.md), and publishes a GitHub Release tagged `v<version>`.

Required **GitHub Actions secrets**:

| Secret | Required | Value |
| --- | --- | --- |
| `WORKER_BASE_URL` | Optional | Bake a default Worker URL into APKs. Leave unset for universal APKs (Phone Setup + TV Reverse QR). |
| `ANDROID_KEYSTORE_BASE64` | For Releases | Base64-encoded `android/homeflix.jks` |
| `ANDROID_STORE_PASSWORD` | For Releases | Keystore password |
| `ANDROID_KEY_ALIAS` | For Releases | Key alias (e.g. `homeflix`) |
| `ANDROID_KEY_PASSWORD` | For Releases | Key password |

> **Note:** On forks without signing secrets, the workflow still builds APKs and uploads them as workflow artifacts instead of failing.
>
> **Security:** Do **not** store `ADMIN_TOKEN` as a CI build secret — the workflow deliberately omits it so release APKs never embed admin credentials.

To ship a new release:
1. Bump `version:` in [`pubspec.yaml`](pubspec.yaml) (e.g. `1.0.6+7` → `1.0.7+8`).
2. Add a matching `## 1.0.7` section at the top of [`CHANGELOG.md`](CHANGELOG.md).
3. Commit and push to `master`.

---

## Project Structure

```text
homeflix/
├── lib/
│   ├── main.dart            # Unified entrypoint (leanback check -> TV or Mobile)
│   ├── main_tv.dart         # TV-only entrypoint (no admin/mobile/share_intent)
│   ├── core/                # AppConfig, API client, models, storage, player, theme, updater
│   ├── player/              # Shared PlayerController, PlayerScreen, TrackSidePanel
│   ├── tv/                  # TV shell, Reverse QR setup server, pairing, home, details, search
│   ├── mobile/              # Mobile shell, watch home, details, search
│   └── admin/               # Add video, library & metadata editor, uploads, TVs, setup
├── worker/
│   ├── src/                 # Cloudflare Worker (routes, auth, R2 presign, TMDB, upload)
│   ├── schema.sql           # D1 SQLite schema
│   ├── wrangler.jsonc       # Placeholder bindings (for Deploy to Cloudflare button)
│   └── test/                # Node test suite
├── android/app/
│   ├── build.gradle.kts     # Release signing (debug fallback), R8, jniLibs compression
│   ├── proguard-rules.pro   # R8 keep rules
│   └── src/main/kotlin/.../MainActivity.kt  # Share intent + native updater installer
├── .github/workflows/android-build.yml      # Release build, signing check & publish
├── LICENSE                  # GNU GPL v3.0
├── docs/                    # Setup guide, master plan, milestones & screenshots
├── CHANGELOG.md             # Release notes fetched directly by the in-app updater
└── test/                    # Flutter unit, widget, player & TV E2E tests
```

---

## Security Notes

- Keep `worker/wrangler.local.jsonc`, `worker/.dev.vars`, `android/key.properties`, and `android/*.jks` out of Git (all are gitignored).
- Videos live in a **private** R2 bucket; playback uses short-lived presigned URLs issued only to paired devices or authenticated admins.
- `ADMIN_TOKEN` is stored exclusively on the Cloudflare Worker and entered by the owner on the phone's **Setup** screen (`flutter_secure_storage`).

---

## Docs

- [**docs/setup.md**](docs/setup.md) — Step-by-step Cloudflare, R2, D1, KV &amp; TMDB setup
- [**docs/master-plan.md**](docs/master-plan.md) — Architecture &amp; design plan
- [**docs/milestones.md**](docs/milestones.md) — Build milestones
- [**CHANGELOG.md**](CHANGELOG.md) — Version history &amp; release notes

---

## License

Licensed under the [**GNU General Public License v3.0**](LICENSE).
