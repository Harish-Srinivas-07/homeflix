import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../tv/tv_setup_server.dart';

class AdminTvsScreen extends ConsumerStatefulWidget {
  const AdminTvsScreen({super.key});

  @override
  ConsumerState<AdminTvsScreen> createState() => _AdminTvsScreenState();
}

class _AdminTvsScreenState extends ConsumerState<AdminTvsScreen> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController(text: 'Living Room TV');
  List<PairedDevice> _devices = const [];
  bool _loading = true;
  bool _claiming = false;

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) {
      setState(() => _loading = false);
      return;
    }

    setState(() => _loading = true);
    try {
      final devices = await client.getDevices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _claimCode(String code) async {
    final cleanCode = code.replaceAll(RegExp(r'\D'), '');
    if (cleanCode.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid 6-digit pairing code.')),
      );
      return;
    }

    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    setState(() => _claiming = true);
    try {
      await client.claimPairingCode(
        code: cleanCode,
        deviceName: _nameCtrl.text.trim().isEmpty
            ? 'Living Room TV'
            : _nameCtrl.text.trim(),
      );
      _codeCtrl.clear();
      if (!mounted) return;
      setState(() => _claiming = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('TV approved and paired.')),
      );
      _loadDevices();
    } catch (e) {
      if (!mounted) return;
      setState(() => _claiming = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pairing failed: $e')),
      );
    }
  }

  Future<void> _sendWorkerUrlToTv(
    ({Uri endpoint, String token}) target,
  ) async {
    final creds = ref.read(adminCredentialsProvider).value;
    if (creds == null || creds.workerUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configure your Worker URL in Setup first.'),
        ),
      );
      return;
    }

    setState(() => _claiming = true);
    try {
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      await dio.post<dynamic>(
        target.endpoint.toString(),
        data: {
          'token': target.token,
          'worker_url': creds.workerUrl,
        },
      );
      if (!mounted) return;
      setState(() => _claiming = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Worker URL sent to TV. Now scan the TV pairing QR to approve.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _claiming = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send Worker URL to TV: $e')),
      );
    }
  }

  Future<void> _scanQr() async {
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _QrScannerPage()),
    );
    if (scanned == null || scanned.isEmpty) return;

    final setupTarget = TvSetupServer.parseSetupQr(scanned);
    if (setupTarget != null) {
      await _sendWorkerUrlToTv(setupTarget);
      return;
    }

    var code = scanned;
    try {
      final decoded = jsonDecode(scanned);
      if (decoded is Map<String, dynamic> && decoded['code'] is String) {
        code = decoded['code'] as String;
      }
    } catch (_) {
      // Plain 6-digit code
    }
    _codeCtrl.text = code;
    await _claimCode(code);
  }

  Future<void> _revokeDevice(PairedDevice device) async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;
    try {
      await client.revokeDevice(device.id);
      _loadDevices();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Revoke failed: $e')),
      );
    }
  }

  Future<void> _deleteDevice(PairedDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Delete Revoked Device?'),
        content: Text(
          'This removes "${device.name}" from your paired devices list.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final client = ref.read(adminApiClientProvider);
    if (client == null) return;
    try {
      await client.deleteDevice(device.id);
      _loadDevices();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Approve a TV',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(labelText: 'TV Name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _codeCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: '6-digit Pairing Code',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 46,
                        child: ElevatedButton.icon(
                          onPressed: _claiming
                              ? null
                              : () => _claimCode(_codeCtrl.text),
                          icon: const Icon(LucideIcons.check, size: 18),
                          label: Text(_claiming ? 'Approving...' : 'Approve TV'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      height: 46,
                      child: OutlinedButton.icon(
                        onPressed: _claiming ? null : _scanQr,
                        icon: const Icon(LucideIcons.scanQrCode, size: 18),
                        label: const Text('Scan QR'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Text(
              'Paired Devices',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            IconButton(
              onPressed: _loadDevices,
              icon: const Icon(LucideIcons.refreshCw, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(color: HomeflixColors.accent),
            ),
          )
        else if (_devices.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text(
              'No TVs paired yet.',
              style: TextStyle(color: HomeflixColors.textSecondary),
            ),
          )
        else
          ..._devices.map(
            (d) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                onLongPress: d.revoked ? () => _deleteDevice(d) : null,
                leading: Icon(
                  LucideIcons.tv,
                  color: d.revoked
                      ? HomeflixColors.textSecondary
                      : HomeflixColors.matchGreen,
                ),
                title: Text(d.name),
                subtitle: Text(
                  d.revoked ? 'Revoked · Hold to delete' : 'Active',
                ),
                trailing: d.revoked
                    ? null
                    : TextButton(
                        onPressed: () => _revokeDevice(d),
                        child: const Text(
                          'Revoke',
                          style: TextStyle(color: HomeflixColors.accent),
                        ),
                      ),
              ),
            ),
          ),
      ],
    );
  }
}

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  bool _popped = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan TV QR Code')),
      body: MobileScanner(
        onDetect: (capture) {
          if (_popped) return;
          for (final barcode in capture.barcodes) {
            final value = barcode.rawValue;
            if (value != null && value.isNotEmpty) {
              _popped = true;
              Navigator.of(context).pop(value);
              break;
            }
          }
        },
      ),
    );
  }
}
