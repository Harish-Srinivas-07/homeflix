# Changelog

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
