import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/api_client.dart';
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

  /// Bumped whenever setup or pairing restarts, so late replies are ignored.
  int _flow = 0;
  int _polls = 0;
  int _renewals = 0;
  bool _expired = false;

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
    final flow = ++_flow;
    _pollTimer?.cancel();
    await _setupServer?.stop();
    _setupServer = null;
    if (!mounted || flow != _flow) return;
    setState(() {
      _expired = false;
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
      if (!mounted || flow != _flow) {
        await server.stop();
        return;
      }
      setState(() {
        _setupServer = server;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || flow != _flow) return;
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

  /// [renewal] marks a code that replaces an expired one by itself.
  Future<void> _startPairing({bool renewal = false}) async {
    final flow = ++_flow;
    _pollTimer?.cancel();
    if (!renewal) _renewals = 0;
    await _setupServer?.stop();
    _setupServer = null;
    if (!mounted || flow != _flow) return;
    setState(() {
      _needsServerSetup = false;
      _loading = true;
      _expired = false;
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
      if (!mounted || flow != _flow) return;
      setState(() {
        _session = session;
        _loading = false;
      });
      _polls = 0;
      _scheduleNextPoll();
    } catch (e) {
      if (!mounted || flow != _flow) return;
      setState(() {
        _loading = false;
        _error = 'Could not start pairing: '
            '${e is HomeflixApiException ? e.message : e}';
      });
    }
  }

  void _scheduleNextPoll() {
    _pollTimer?.cancel();
    _pollTimer = Timer(
      _polls < AppConfig.pairingFastPolls
          ? AppConfig.pairingPollInterval
          : AppConfig.pairingSlowPollInterval,
      _pollStatus,
    );
  }

  /// One poll at a time: the next is scheduled only after this one ends.
  Future<void> _pollStatus() async {
    final session = _session;
    final client = ref.read(tvApiClientProvider);
    if (session == null || client == null) return;
    final flow = _flow;
    _polls++;

    try {
      final creds = await ref.read(tvCredentialsProvider.future);
      final poll = await client.pollPairing(session.pollId);
      if (!mounted || flow != _flow) return;
      if (poll.isApproved) {
        await ref.read(tvCredentialsProvider.notifier).setPaired(
              workerUrl: creds.workerUrl,
              deviceToken: poll.deviceToken!,
              deviceId: poll.deviceId,
            );
        // Best effort: Workers without this route expire the entry instead.
        unawaited(client.ackPairing(session.pollId).catchError((_) {}));
        return;
      }
    } catch (e) {
      if (!mounted || flow != _flow) return;
      if (e is HomeflixApiException && e.code == 'pair_expired') {
        if (_renewals < AppConfig.pairingAutoRenewals) {
          _renewals++;
          unawaited(_startPairing(renewal: true));
        } else {
          setState(() {
            _session = null;
            _expired = true;
          });
        }
        return;
      }
      // Anything else (Wi-Fi drop, storage hiccup): try again next time.
    }
    _scheduleNextPoll();
  }

  String _formattedCode(String code) {
    if (code.length != 6) return code;
    return '${code.substring(0, 3)} ${code.substring(3)}';
  }

  /// The main button plus the way to and from server setup.
  Widget _actions({
    required String label,
    bool brandAccent = false,
    bool hasServer = true,
  }) {
    return Wrap(
      spacing: 14,
      runSpacing: 12,
      children: [
        TvActionButton(
          label: label,
          icon: LucideIcons.refreshCw,
          brandAccent: brandAccent,
          autofocus: true,
          onSelect: _needsServerSetup ? _startServerSetup : _startPairing,
        ),
        if (!_needsServerSetup)
          TvActionButton(
            label: 'Change server',
            icon: LucideIcons.server,
            onSelect: _startServerSetup,
          )
        else if (hasServer)
          TvActionButton(
            label: 'Back to pairing',
            icon: LucideIcons.arrowLeft,
            onSelect: _startPairing,
          ),
      ],
    );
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
                            _actions(
                              label: 'Retry',
                              brandAccent: true,
                              hasServer: creds?.hasWorkerUrl ?? false,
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
                        _actions(
                          label: 'New link',
                          hasServer: creds?.hasWorkerUrl ?? false,
                        ),
                      ]
                      else if (_expired) ...[
                        const Text(
                          'This code expired. Get a new one when you have your phone ready.',
                          style: TextStyle(
                            fontSize: 18,
                            color: HomeflixColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 20),
                        _actions(label: 'New code'),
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
                        _actions(label: 'New code'),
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
