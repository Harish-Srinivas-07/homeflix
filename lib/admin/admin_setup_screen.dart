import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/about_screen.dart';
import '../core/api_client.dart';
import '../core/providers.dart';
import '../core/theme.dart';

class AdminSetupScreen extends ConsumerStatefulWidget {
  const AdminSetupScreen({super.key, this.onSaved});

  final VoidCallback? onSaved;

  @override
  ConsumerState<AdminSetupScreen> createState() => _AdminSetupScreenState();
}

class _AdminSetupScreenState extends ConsumerState<AdminSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool _obscureToken = true;
  bool _saving = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    final creds = ref.read(adminCredentialsProvider).value;
    if (creds != null) {
      _urlCtrl.text = creds.workerUrl;
      _tokenCtrl.text = creds.adminToken;
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final url = _urlCtrl.text.trim().replaceAll(RegExp(r'/+$'), '');
    final token = _tokenCtrl.text.trim();

    try {
      final probe = HomeflixApiClient(baseUrl: url, adminToken: token);
      final healthy = await probe.checkHealth();
      if (!healthy) {
        throw const HomeflixApiException(message: 'Worker health check failed');
      }
      // Verify admin token works against /admin/items
      await probe.getAdminItems();

      await ref.read(adminCredentialsProvider.notifier).save(
            workerUrl: url,
            adminToken: token,
          );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusMessage = 'Connected and saved securely.';
        _statusIsError = false;
      });
      widget.onSaved?.call();
    } catch (e) {
      await ref.read(adminCredentialsProvider.notifier).save(
            workerUrl: url,
            adminToken: token,
          );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusMessage = 'Saved locally, but connection check failed: $e';
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(adminCredentialsProvider, (_, next) {
      final value = next.value;
      if (value != null && _urlCtrl.text.isEmpty) {
        _urlCtrl.text = value.workerUrl;
        _tokenCtrl.text = value.adminToken;
      }
    });

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Worker Connection',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        const Text(
          'Enter your Cloudflare Worker URL and ADMIN_TOKEN once. Both are stored in device secure storage.',
          style: TextStyle(color: HomeflixColors.textSecondary),
        ),
        const SizedBox(height: 20),
        Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Cloudflare Worker URL',
                  hintText: 'https://homeflix-worker.your-subdomain.workers.dev',
                ),
                validator: (v) {
                  final text = v?.trim() ?? '';
                  if (!text.startsWith('http://') &&
                      !text.startsWith('https://')) {
                    return 'Enter a valid http/https URL';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _tokenCtrl,
                obscureText: _obscureToken,
                decoration: InputDecoration(
                  labelText: 'Admin Secret Token',
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureToken ? LucideIcons.eye : LucideIcons.eyeOff,
                      size: 18,
                    ),
                    onPressed: () =>
                        setState(() => _obscureToken = !_obscureToken),
                  ),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Token is required' : null,
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: _saving ? null : _saveAndTest,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(LucideIcons.circleCheck, size: 18),
                  label: Text(_saving ? 'Testing...' : 'Save & Test Connection'),
                ),
              ),
            ],
          ),
        ),
        if (_statusMessage != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: HomeflixColors.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _statusIsError
                    ? HomeflixColors.accent
                    : HomeflixColors.matchGreen,
              ),
            ),
            child: Text(
              _statusMessage!,
              style: TextStyle(
                color: _statusIsError
                    ? HomeflixColors.accent
                    : HomeflixColors.matchGreen,
              ),
            ),
          ),
        ],
        const SizedBox(height: 28),
        Card(
          child: ListTile(
            leading: const Icon(
              LucideIcons.info,
              color: HomeflixColors.textSecondary,
            ),
            title: const Text('About HomeFlix'),
            subtitle: const Text('Check for updates, repository & developer info'),
            trailing: const Icon(
              LucideIcons.chevronRight,
              size: 18,
              color: HomeflixColors.textMuted,
            ),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const AboutScreen(isTv: false),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
