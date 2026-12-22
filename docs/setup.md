# Manual Setup Guide

Everything below is automated by `node scripts/setup.mjs` (preview with `--dry-run`). Use this guide when provisioning manually or inspecting what the script does.

## 1. Prerequisites

| Tool | Version | Purpose |
| --- | --- | --- |
| Node.js | 20+ | Worker tooling & `scripts/setup.mjs` |
| Flutter SDK | 3.50+ (Dart 3.13+) | Building Android APKs locally |
| JDK | 21 | AGP 9.3 builds & `keytool` |
| Android SDK | API 36 / build-tools | APK compilation & `apksigner` |
| `gh` CLI | Latest | Optional: setting GitHub Actions secrets |
| Cloudflare account | Free tier | Workers, R2, D1, KV |

## 2. Cloudflare Resources

```bash
cd worker
npm ci
npx wrangler login
npx wrangler whoami

npx wrangler r2 bucket create homeflix-media
npx wrangler d1 create homeflix-db
npx wrangler kv namespace create PAIR_KV
```

Copy `worker/wrangler.jsonc` to gitignored `worker/wrangler.local.jsonc` and fill in your `database_id`, `PAIR_KV` `id`, and optional `R2_ACCOUNT_ID`. Keep `UPLOAD_PARALLEL: "3"`. Never commit `worker/wrangler.local.jsonc` or edit `worker/wrangler.jsonc` with real IDs.

Apply D1 schema (also auto-created on first non-`/health` request via `ensureSchema`):

```bash
npx wrangler d1 execute homeflix-db --remote -c wrangler.local.jsonc --file=./schema.sql
```

## 3. Secrets & Deploy

Generate a strong `ADMIN_TOKEN` and upload via stdin (never commit or pass secrets on the command line):

```bash
# macOS / Linux / Git Bash
openssl rand -hex 32
```

```bash
npx wrangler secret put ADMIN_TOKEN -c wrangler.local.jsonc
# Optional separate HMAC key for /stream URLs (defaults to ADMIN_TOKEN):
npx wrangler secret put STREAM_SIGNING_SECRET -c wrangler.local.jsonc
# Optional TMDB v3 metadata search:
npx wrangler secret put TMDB_API_KEY -c wrangler.local.jsonc
# Optional direct R2 presigned URLs (Dashboard -> R2 -> Manage API tokens):
npx wrangler secret put R2_ACCOUNT_ID -c wrangler.local.jsonc
npx wrangler secret put R2_ACCESS_KEY_ID -c wrangler.local.jsonc
npx wrangler secret put R2_SECRET_ACCESS_KEY -c wrangler.local.jsonc

npm run deploy:local
```

Verify your Worker:

```bash
curl https://<worker-name>.<your-subdomain>.workers.dev/health
```

## 4. Pairing Rate Limiting

`POST /pair/start` enforces a built-in KV cap of **5 codes/min per IP** (or uses the native free-plan `PAIR_RATE_LIMITER` binding when configured). For defense in depth on a custom domain, add **1 free Cloudflare WAF Rate Limiting rule**:

- **Match:** `URI Path equals /pair/start` and `Method equals POST`
- **Threshold:** `5 requests per 10 seconds` per IP
- **Action:** `Block` for `60 seconds`

## 5. Android Release Signing

```bash
keytool -genkey -v -keystore android/homeflix.jks -keyalg RSA -keysize 2048 -validity 10000 -alias homeflix
```

Create gitignored `android/key.properties`:

```properties
storePassword=<STORE_PASSWORD>
keyPassword=<KEY_PASSWORD>
keyAlias=homeflix
storeFile=../homeflix.jks
```

> **Back up `android/homeflix.jks` and both passwords safely.** Losing them means installed apps cannot update in place.

## 6. GitHub Actions CI/CD

Set these repository secrets (and optional variable `WORKER_BASE_URL`):

- `ANDROID_KEYSTORE_BASE64` — base64-encoded `android/homeflix.jks`
- `ANDROID_STORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`
- `WORKER_BASE_URL` (repository **variable** or secret — optional; leave unset for unconfigured APKs)

Never put `ADMIN_TOKEN` in GitHub secrets. CI automatically injects `--dart-define=UPDATE_REPO=${{ github.repository }}` so forks update from their own releases.

Without signing secrets, forks still build debug-signed APKs and upload them as workflow artifacts.

## 7. Costs (Cloudflare Free Tier)

- **R2 egress:** Free ($0).
- **R2 storage:** 10 GB/month free, then standard per-GB billing ($0.015/GB-month, $0.0185 from March 15, 2027).
- **R2 operations:** 1M Class A / 10M Class B free per month (`/stream` uses 2 Class B ops per range request).
- **Workers Free plan:** 100,000 requests/day, 10 ms CPU/request, 128 MB isolate RAM, 50 subrequests/invocation.

## 8. Connect Apps

1. **Phone:** Install the ARM64 (or ARM32) APK from Releases → **Setup** → enter Worker URL + `ADMIN_TOKEN` → **Save & Test Connection**.
2. **TV:** Install the `tv-arm64-v8a` (or `tv-armeabi-v7a`) APK → scan the Reverse QR on your phone → approve the 6-digit pairing code in **Admin → TVs**.
3. **Note for emulators:** Only ARM64/ARM32 split APKs are built; x86 emulators refuse them unless using an ARM image.
