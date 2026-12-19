import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/config.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/storage.dart';
import '../core/theme.dart';
import 'tv_setup_server.dart';
import 'tv_widgets.dart';

class TvPairingScreen extends ConsumerStatefulWidget {
  const TvPairingScreen({super.key});

  @override
  ConsumerState<TvPairingScreen> createState() => _TvPairingScreenState();
}

class _TvPairingScreenState extends ConsumerState<TvPairingScreen> {
  PairingStartResponse? _session;
  TvSetupServer? _setupServer;
  bool _needsServerSetup = false;
  String? _error;
  bool _loading = true;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _initFlow();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    unawaited(_setupServer?.stop() ?? Future.value());
    super.dispose();
  }

  Future<void> _initFlow() async {
    TvCredentials? creds;
    try {
      creds = ref.read(tvCredentialsProvider).value ??
          await ref.read(tvCredentialsProvider.future);
    } catch (_) {
      creds = null;
    }
    if (!mounted) return;
    final hasClient = ref.read(tvApiClientProvider) != null;
    if ((creds != null && creds.hasWorkerUrl) || hasClient) {
      await _startPairing();
    } else {
      await _startServerSetup();
    }
  }

  Future<void> _startServerSetup() async {
    _pollTimer?.cancel();
    await _setupServer?.stop();
    _setupServer = null;
    if (!mounted) return;
    setState(() {
      _needsServerSetup = true;
      _loading = true;
      _error = null;
      _session = null;
    });

    try {
      final server = await TvSetupServer.start(
        onConfigured: (workerUrl) {
          unawaited(_onWorkerConfigured(workerUrl));
        },
      );
      if (!mounted) {
        await server.stop();
        return;
      }
      setState(() {
        _setupServer = server;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not start TV setup server: $e';
      });
    }
  }

  Future<void> _onWorkerConfigured(String workerUrl) async {
    await ref.read(tvCredentialsProvider.notifier).setWorkerUrl(workerUrl);
    if (!mounted) return;
    await _startPairing();
  }

  Future<void> _startPairing() async {
    _pollTimer?.cancel();
    await _setupServer?.stop();
    _setupServer = null;
    if (!mounted) return;
    setState(() {
      _needsServerSetup = false;
      _loading = true;
      _error = null;
      _session = null;
    });

    final client = ref.read(tvApiClientProvider);
    if (client == null) {
      await _startServerSetup();
      return;
    }

    try {
      final session = await client.startPairing();
      if (!mounted) return;
      setState(() {
        _session = session;
        _loading = false;
      });
      _pollTimer = Timer.periodic(
        AppConfig.pairingPollInterval,
        (_) => _pollStatus(),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not start pairing: $e';
      });
    }
  }

  Future<void> _pollStatus() async {
    final session = _session;
    final client = ref.read(tvApiClientProvider);
    final creds = ref.read(tvCredentialsProvider).value;
    if (session == null || client == null || creds == null) return;

    try {
      final poll = await client.pollPairing(session.pollId);
      if (!mounted) return;
      if (poll.isApproved) {
        _pollTimer?.cancel();
        await ref.read(tvCredentialsProvider.notifier).setPaired(
              workerUrl: creds.workerUrl,
              deviceToken: poll.deviceToken!,
              deviceId: poll.deviceId,
            );
      }
    } catch (e) {
      if (!mounted) return;
      if (e.toString().contains('pair_expired') || e.toString().contains('404')) {
        _pollTimer?.cancel();
        _startPairing();
      }
    }
  }

  String _formattedCode(String code) {
    if (code.length != 6) return code;
    return '${code.substring(0, 3)} ${code.substring(3)}';
  }

  @override
  Widget build(BuildContext context) {
    final creds = ref.watch(tvCredentialsProvider).value;
    final workerUrl = creds?.workerUrl ?? AppConfig.workerBaseUrl;
    final setupUrl = _setupServer?.setupUrl;

    return TvExitGuard(
      child: Scaffold(
        body: TvSafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const HomeflixWordmark(fontSize: 32),
                      const SizedBox(height: 20),
                      Text(
                        _needsServerSetup ? 'Connect your server' : 'Pair this TV',
                        style: const TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: HomeflixColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _needsServerSetup
                            ? 'Scan this QR code with your phone camera or the HomeFlix Admin scanner on the same Wi-Fi to send your Cloudflare Worker URL.'
                            : 'Open HomeFlix Admin on your phone, go to TVs, and scan this QR code or enter the 6-digit code.',
                        style: const TextStyle(
                          fontSize: 16,
                          color: HomeflixColors.textSecondary,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 28),
                      if (_loading)
                        Row(
                          children: [
                            const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: HomeflixColors.accent,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              _needsServerSetup
                                  ? 'Starting local setup link...'
                                  : 'Requesting pairing code...',
                            ),
                          ],
                        )
                      else if (_error != null)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _error!,
                              style: const TextStyle(color: HomeflixColors.accent),
                            ),
                            const SizedBox(height: 16),
                            TvActionButton(
                              label: 'Retry',
                              icon: LucideIcons.refreshCw,
                              brandAccent: true,
                              autofocus: true,
                              onSelect: _needsServerSetup
                                  ? _startServerSetup
                                  : _startPairing,
                            ),
                          ],
                        )
                      else if (_needsServerSetup && setupUrl != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            color: HomeflixColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: HomeflixColors.divider),
                          ),
                          child: Text(
                            setupUrl,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: HomeflixColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        TvActionButton(
                          label: 'New link',
                          icon: LucideIcons.refreshCw,
                          autofocus: true,
                          onSelect: _startServerSetup,
                        ),
                      ]
                      else if (_session != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 18,
                          ),
                          decoration: BoxDecoration(
                            color: HomeflixColors.surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: HomeflixColors.divider),
                          ),
                          child: Text(
                            _formattedCode(_session!.code),
                            style: const TextStyle(
                              fontSize: 52,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 6,
                              color: HomeflixColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        TvActionButton(
                          label: 'New code',
                          icon: LucideIcons.refreshCw,
                          autofocus: true,
                          onSelect: _startPairing,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 48),
                if (_needsServerSetup && setupUrl != null)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: QrImageView(
                      data: setupUrl,
                      size: 230,
                      backgroundColor: Colors.white,
                    ),
                  )
                else if (_session != null)
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: QrImageView(
                      data: jsonEncode({
                        'code': _session!.code,
                        'worker_url': workerUrl,
                      }),
                      size: 230,
                      backgroundColor: Colors.white,
                    ),
                  )
                else
                  Container(
                    width: 270,
                    height: 270,
                    decoration: BoxDecoration(
                      color: HomeflixColors.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      LucideIcons.qrCode,
                      size: 88,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }
}
