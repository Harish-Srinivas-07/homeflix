/// Compile-time and runtime defaults for Homeflix.
///
/// Fresh clones compile and pass tests with zero manual config files.
/// Pass optional overrides with `--dart-define` or `--dart-define-from-file`:
///
/// ```bash
/// flutter build apk --release \
///   --dart-define=WORKER_BASE_URL=https://homeflix-worker.example.workers.dev \
///   --dart-define=UPDATE_REPO=owner/homeflix
/// ```
///
/// Security note:
/// - Never embed `ADMIN_TOKEN`, `TMDB_API_KEY`, or R2 credentials in client
///   builds. Enter `ADMIN_TOKEN` once on the phone app's Setup tab (stored in
///   `flutter_secure_storage`).
abstract final class AppConfig {
  // ---------------------------------------------------------------------------
  // App Identity
  // ---------------------------------------------------------------------------
  static const String appName = String.fromEnvironment(
    'APP_NAME',
    defaultValue: 'HomeFlix',
  );
  static const String applicationId = 'com.harish.homeflix';

  // ---------------------------------------------------------------------------
  // Client API & Updater Config
  // ---------------------------------------------------------------------------
  /// Optional default Cloudflare Worker URL (no trailing slash).
  /// Leave empty for universal release builds so users supply their own URL via
  /// the phone Setup screen or TV Reverse QR setup.
  static const String workerBaseUrl = String.fromEnvironment(
    'WORKER_BASE_URL',
    defaultValue: '',
  );

  /// Optional GitHub `owner/repo` slug for the in-app OTA updater.
  /// Leave empty to disable startup update checks on local builds/forks.
  static const String updateRepo = String.fromEnvironment(
    'UPDATE_REPO',
    defaultValue: '',
  );

  /// Git branch hosting `CHANGELOG.md` for release notes in the updater dialog.
  static const String updateBranch = String.fromEnvironment(
    'UPDATE_BRANCH',
    defaultValue: 'master',
  );

  /// Optional admin token override for local development only (never use in CI).
  static const String adminToken = String.fromEnvironment(
    'ADMIN_TOKEN',
    defaultValue: '',
  );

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
  // URL Helpers
  // ---------------------------------------------------------------------------
  /// Normalizes a Worker URL by trimming whitespace and trailing slashes.
  static String normalizeWorkerUrl(String raw) =>
      raw.trim().replaceAll(RegExp(r'/+$'), '');

  /// Returns true when [raw] is a valid, non-placeholder Worker base URL.
  static bool isConfiguredWorkerUrl(String raw) {
    final trimmed = normalizeWorkerUrl(raw);
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('your-subdomain') ||
        trimmed.startsWith('REPLACE_WITH')) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Returns true when [ip] is a private RFC1918 LAN IPv4 address or loopback.
  static bool isPrivateLanHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost' || lower == '127.0.0.1') return true;
    final parts = lower.split('.');
    if (parts.length != 4) return false;
    final octets = parts.map(int.tryParse).toList();
    if (octets.any((o) => o == null || o < 0 || o > 255)) return false;
    final a = octets[0]!;
    final b = octets[1]!;
    return a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }
}
