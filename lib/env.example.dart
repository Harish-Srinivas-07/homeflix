/// Copy this file to `lib/env.dart` and fill in your values.
/// Do NOT commit `lib/env.dart` with real secrets.
///
/// Security note:
/// - Only `workerBaseUrl` (both apps) and `adminToken` (Admin app only, or
///   entered on the Setup screen and saved to `flutter_secure_storage`) are
///   used by the Flutter apps.
/// - Server-only secrets (`tmdbApiKey`, `r2AccessKeyId`, `r2SecretAccessKey`,
///   `r2AccountId`) belong exclusively in Cloudflare Worker secrets
///   (`worker/.dev.vars` locally / `wrangler secret put` in production) and
///   must never be shipped inside release APKs.
abstract final class Env {
  // ---------------------------------------------------------------------------
  // App Identity
  // ---------------------------------------------------------------------------
  static const String appName = 'Homeflix';
  static const String applicationId = 'com.harish.homeflix';

  // ---------------------------------------------------------------------------
  // Client API & Auth Config (Flutter Apps -> Cloudflare Worker)
  // ---------------------------------------------------------------------------
  /// Base URL of the deployed Cloudflare Worker (no trailing slash).
  static const String workerBaseUrl = 'https://homeflix-worker.your-subdomain.workers.dev';

  /// Default Admin secret token used to prefill/configure the Admin phone app.
  /// Must match the `ADMIN_TOKEN` secret configured on the Cloudflare Worker.
  static const String adminToken = 'replace-with-strong-random-admin-secret';

  // ---------------------------------------------------------------------------
  // TMDB Image CDN (Public image host; API key stays on the Worker)
  // ---------------------------------------------------------------------------
  static const String tmdbImageBaseUrl = 'https://image.tmdb.org/t/p';
  static const String tmdbPosterSize = 'w342';
  static const String tmdbBackdropSize = 'w780';
  static const String tmdbHeroBackdropSize = 'original';

  // ---------------------------------------------------------------------------
  // Player & Streaming Defaults (Low-RAM TV streaming, HTTP Range only)
  // ---------------------------------------------------------------------------
  /// Forward read-ahead cache in bytes (24 MB = ~24-30 s of 8 Mbps video).
  /// Kept compact alongside a 4 MB back-buffer to keep total TV RAM low.
  static const int playerBufferSizeBytes = 24 * 1024 * 1024;

  /// Backward demuxer cache cap (4 MB) so `libmpv` does not double RAM usage.
  static const int playerBackBufferSizeBytes = 4 * 1024 * 1024;

  /// Max read-ahead window in seconds.
  static const int playerReadaheadSeconds = 25;

  /// How often the TV player saves resume progress while playing.
  static const Duration progressSaveInterval = Duration(seconds: 15);

  /// How often the TV pairing screen polls `GET /pair/poll`.
  static const Duration pairingPollInterval = Duration(seconds: 2);

  // ---------------------------------------------------------------------------
  // Worker-Only Secrets Reference (keep empty in client builds)
  // ---------------------------------------------------------------------------
  static const String tmdbApiKey = '';
  static const String r2AccountId = '';
  static const String r2BucketName = 'homeflix-media';
  static const String r2AccessKeyId = '';
  static const String r2SecretAccessKey = '';
}
