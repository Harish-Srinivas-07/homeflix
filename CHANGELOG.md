# Changelog

## 1.0.14
- **Torrent Window Fix:** Avoid freeing pieces another open HTTP connection is still reading, bounded so a stale reader cannot keep the whole file pinned on disk.
- **Hole-Punch Hardening:** Added explicit `<linux/falloc.h>` include and bounds checks in `holepunch.c`.
- **Player Disk Cache:** Restore mpv disk-cache settings if the same player instance switches back from a local torrent stream to a regular video, and align the local torrent URL check with the proxy check.

## 1.0.13
- **Torrents use far less space:** Only about 400 MB around where you are watching is kept on the device, instead of the whole video (falling back to the whole file if the disk cannot free watched parts), and nothing is uploaded to others. Going far back downloads that part again.
- **Torrent Space & Cleanup:** Space checks now use the window size instead of the full file size, the player's disk cache is turned off for local torrent streams to avoid a second copy on disk, and leftover torrent files are cleared on startup.
- **Build:** Building the app now compiles a small native C library (`holepunch`, 16 KB page-aligned for Android 15), which needs the Android NDK and CMake 3.22.1.

## 1.0.12
- **Torrents:** New Torrents screen on Phone and TV. Paste a magnet link, open a `.torrent` file, or share one to the app; on TV, scan the QR code with your phone to send one and it starts playing. Watched torrents and your place in them are saved through your Worker, so the same list shows on TV and Phone. Videos stream while they download and the data is deleted when you leave.
- **Next Episode & Skip Intro:** The next episode starts by itself, with a countdown you can cancel. **Skip intro** shows for videos with intro chapters, or for a whole season after you mark the intro once in Playback settings.
- **Playback Settings:** Speed from 0.5x to 2x, subtitle size, and subtitle timing.
- **Seek Previews:** Small pictures of the video while seeking.
- **Voice Search:** On devices with a speech service.
- **Picture-in-Picture:** On phones, leave the app and keep watching.
- **New Look:** Netflix-style Home and Details on Phone and TV, an A-Z on-screen keyboard for TV search, and a switch at the top of the player between direct R2 and `8 x Workers` streaming.
- **Subtitles:** Add `.srt` files to your videos.
- **Updater Fix:** On TV, an update now installs after you allow installs, instead of downloading again every time.
- **Pairing Fixes:** Safer TV activation: a token is only removed from the Worker after the TV has stored it.
- **Worker:** Redeploy your Worker for shared torrents and marked intros. New tables are created automatically.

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
