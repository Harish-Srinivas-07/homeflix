# Changelog

## 1.0.11
- **Mobile:** Enabled the `8 x 4 MiB` parallel Worker `/stream` proxy by default for Phone builds as well as TV (overridable via `--dart-define=USE_PARALLEL_PROXY=false`).
- **CI:** Added `paths-ignore` for worker/docs/README, concurrency group, 45-minute timeout, `env: DEFINES` hardening, and `vars.WORKER_BASE_URL` support.

## 1.0.10
- **TV:** parallel range streaming via Worker `/stream` (`8 x 4 MiB` chunks) fixes buffering on slow single-connection routes.

## 1.0.7
- **1-Click Self-Hosted Setup:** Added Deploy to Cloudflare support with auto-initialized D1 schema, optional `TMDB_API_KEY`, and signed Worker `/stream` HTTP Range fallback (no R2 S3 API keys required).
- **Reverse QR TV Setup:** Unconfigured TV builds serve a one-time token-protected LAN setup page so phones can send the Cloudflare Worker URL via camera or the Admin QR scanner.
- **TV Remote & Focus Fixes:** Fixed `TvExitGuard` Quit/Cancel instant-dismiss race on Android TV Back, added TV-friendly dialog buttons for the updater, made the `Audio & Subtitles` side panel fully D-pad navigable, and fixed `TvSearchScreen` keyboard focus.
- **Player Peek-Seek Polish:** Enlarged the scrub thumb & floating timestamp bubble, added a smooth duration-aware hold-to-scrub ramp with offset badge, accumulated rapid `±10s` taps, and prevented position rubber-banding.
- **Branding & About:** Updated UI branding to `HomeFlix` across app screens, added an About screen on Phone and TV with manual **Check for updates**, repository details, and developer links.
- **Docs & Public Repo:** Added GNU GPL v3.0 `LICENSE`, removed hardcoded Cloudflare IDs and legacy env templates, updated `README.md` / `docs/setup.md`, and refreshed screenshots.

## 1.0.6
- **TV-Only APK:** Added dedicated lean TV build (`lib/main_tv.dart`) with ABI-aware updater asset selection.

## 1.0.5
- **Updater Progress Bar:** Replaced `ota_update` downloader with streamed HTTP download using GitHub asset size as fallback so the progress bar shows real `%` and `MB` downloaded with a `Cancel` button.
- **Native Installer:** Added native SHA-256 verification and Android installer launch via `com.harish.homeflix/updater` in `MainActivity.kt`.

## 1.0.4
- **Edit Metadata:** Upgraded library Edit to a bottom sheet with TMDB title & IMDb ID search, poster upload, and Kind/Season/Episode editing.
- **Revoked Devices:** Long-press any revoked device in Paired Devices to delete it permanently.
- **Player Subtitles:** Removed the black background box and enlarged subtitles with crisp Netflix-style drop shadows.
- **Movie Title Fix:** Removed blank second-line spacing under movie titles in the player header.
- **Updater Changelog:** Added formatted Markdown rendering and direct `CHANGELOG.md` notes in the update dialog.

## 1.0.3
- **Unified Player:** Merged mobile and TV players into one Netflix-style `PlayerScreen` with centered controls and shared `PlayerController`.
- **Audio & Subtitles Panel:** Replaced dialogs/sheets with a slide-over right-hand panel featuring Audio and Subtitles tabs.
- **TV Polish:** Always-visible `Audio & Subtitles` pill, larger TV timestamps and episode text, smart buffer badge, and `40px` panel vertical padding.

## 1.0.2
- **Security:** Removed `ADMIN_TOKEN` from CI release APKs; admin token is now stored only via Setup in `flutter_secure_storage`.
- **Android Build:** Switched CI runner to JDK 21 to fix AGP 9.3 lint crash.

## 1.0.1
- **OTA Updater:** Added in-app GitHub Releases updater with ABI selection and SHA-256 verification.
- **Release Signing:** Configured fixed keystore release signing and GitHub Actions APK release workflow.
- **Worker:** Added parallel multipart upload batching (`seedr.cc` capped at 2) and IMDb/TMDB search improvements.

## 1.0.0
- Initial release of Homeflix Flutter app (Android TV + Mobile) and Cloudflare Worker backend.
