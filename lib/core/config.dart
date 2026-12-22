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
  /// Forward read-ahead cache in bytes (64 MB = ~2-3 min of 3-4 Mbps video,
  /// ~60-90 s of 6-8 Mbps video). When disk cache is active on TV, `mpv` applies
  /// this cap to in-memory packet metadata while raw packets live on disk.
  static const int playerBufferSizeBytes = 64 * 1024 * 1024;

  /// Backward demuxer cache cap (8 MB) for smooth `-10s` skips without doubling
  /// RAM usage on low-memory TVs.
  static const int playerBackBufferSizeBytes = 8 * 1024 * 1024;

  /// Max read-ahead window in seconds in RAM mode (3 minutes).
  static const int playerReadaheadSeconds = 180;

  /// Max read-ahead window in seconds when TV disk cache is active (10 minutes).
  static const int playerDiskReadaheadSeconds = 600;

  /// Seconds of buffered media to accumulate after a stall before resuming.
  static const int playerCachePauseWaitSeconds = 5;

  /// Hysteresis window in seconds so the demuxer does not wake/sleep constantly.
  static const int playerDemuxerHysteresisSeconds = 10;

  /// Network read timeout in seconds before triggering reconnect.
  static const int playerNetworkTimeoutSeconds = 20;

  /// Minimum free app-cache storage required before enabling `mpv`'s
  /// append-only `cache-on-disk=yes` mode on TV (4 GB).
  static const int playerMinFreeDiskCacheBytes = 4 * 1024 * 1024 * 1024;

  /// Local parallel-range loopback proxy for Worker `/stream`.
  /// Enabled by default for both Phone and TV (overridable via
  /// `--dart-define=USE_PARALLEL_PROXY=false`).
  static const bool useParallelProxy = bool.fromEnvironment(
    'USE_PARALLEL_PROXY',
    defaultValue: true,
  );

  /// Concurrent 4 MiB Range chunks kept in flight by [R2ParallelProxy]
  /// (clamped to `<= 16` chunks and `<= 64 MiB`).
  static const int proxyParallel = int.fromEnvironment(
    'PROXY_PARALLEL',
    defaultValue: 8,
  );

  /// How often the TV player saves resume progress while playing.
  static const Duration progressSaveInterval = Duration(seconds: 15);

  /// How often the TV pairing screen polls `GET /pair/poll`.
  static const Duration pairingPollInterval = Duration(seconds: 2);

  /// Polling for one code slows down after [pairingFastPolls] tries, and codes
  /// stop renewing themselves after [pairingAutoRenewals], so a TV left on the
  /// pairing screen does not use up Cloudflare's free daily KV quota.
  static const Duration pairingSlowPollInterval = Duration(seconds: 5);
  static const int pairingFastPolls = 60;
  static const int pairingAutoRenewals = 2;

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
