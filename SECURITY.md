# Security Policy

## Reporting a Vulnerability

Please report security issues privately using **GitHub Private Vulnerability Reporting** (Security tab → **Report a vulnerability**). Do not open public issues for secrets leaks, auth bypasses, or SSRF findings.

## Threat Model

- **`ADMIN_TOKEN` = full control:** Anyone with `ADMIN_TOKEN` can manage your library, upload from URLs, approve/revoke TVs, and (unless `STREAM_SIGNING_SECRET` is set) sign `/stream` URLs. Generate a random 32-byte hex token and store it only on the Worker and in your phone's `flutter_secure_storage`. Never embed it in CI builds or client APKs.
- **`STREAM_SIGNING_SECRET` (optional):** Set a separate random secret on the Worker to isolate `/stream` link signing from `ADMIN_TOKEN`.
- **Private R2 bucket:** Media objects stay private. Playback uses time-limited signed URLs (default `21600s` = 6 hours) issued only to authenticated, non-revoked paired devices (`SHA-256` hashed tokens stored in D1).
- **SSRF protection:** Admin upload/inspect URLs block credentials, `localhost`, `*.local`, `*.internal`, loopback, private, link-local/metadata, CGNAT, and IPv4-mapped IPv6 addresses, including decimal/hex/octal encodings, and re-validate every redirect hop (max 5).
- **TV pairing:** 6-digit codes expire in `600s`, are single-use on poll, require admin approval, and `/pair/start` is rate-limited (`5 req/min/IP` via KV fallback or native `PAIR_RATE_LIMITER` binding).
- **Local loopback proxy:** Binds only to `127.0.0.1`, port `0`, uses random per-session path tokens (`404` on unknown token), allowlists only `*.r2.cloudflarestorage.com` and the configured Worker `/stream` path, and always verifies TLS certificates.
- **No secret logging:** Signed URLs, query strings, and tokens must never be printed in Worker logs, app logs, or `setup.log`.
