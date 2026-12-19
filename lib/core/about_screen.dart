import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../tv/tv_widgets.dart';
import 'config.dart';
import 'theme.dart';
import 'updater.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, required this.isTv});

  final bool isTv;

  static String get repoSlug => AppConfig.updateRepo.trim();
  static String get repoUrl =>
      repoSlug.isNotEmpty ? 'https://github.com/$repoSlug' : '';
  static const String authorName = 'Harish Srinivas';
  static const String authorGithub = 'https://github.com/Harish-Srinivas-07';
  static const String authorPortfolio = 'https://harishsrinivas.netlify.app';
  static const String licenseName = 'GNU GPL v3.0';

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _version = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _version = 'v${info.version} (${info.buildNumber})');
    } catch (_) {
      // Ignore in widget tests without platform plugin.
    }
  }

  Future<void> _checkUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await Updater.check(context, isTv: widget.isTv, manual: true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('$label copied to clipboard')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tv = widget.isTv;
    final body = ListView(
      padding: EdgeInsets.all(tv ? 0 : 20),
      children: [
        if (tv) ...[
          Row(
            children: [
              TvActionButton(
                label: 'Back',
                icon: LucideIcons.arrowLeft,
                onSelect: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: 20),
              const Text(
                'About',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: HomeflixColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: HomeflixColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HomeflixColors.divider),
          ),
          child: Row(
            children: [
              const HomeflixMonogram(size: 56),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'HomeFlix',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: HomeflixColors.accent,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _version.isNotEmpty
                          ? 'Self-hosted personal streaming · $_version'
                          : 'Self-hosted personal streaming',
                      style: const TextStyle(
                        fontSize: 13,
                        color: HomeflixColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (tv)
                TvActionButton(
                  label: _checking ? 'Checking...' : 'Check for updates',
                  icon: LucideIcons.refreshCw,
                  primary: true,
                  autofocus: true,
                  entry: true,
                  onSelect: _checkUpdates,
                ),
            ],
          ),
        ),
        if (!tv) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              onPressed: _checking ? null : _checkUpdates,
              icon: _checking
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 18),
              label: Text(_checking ? 'Checking...' : 'Check for updates'),
            ),
          ),
        ],
        const SizedBox(height: 20),
        _SectionCard(
          title: 'Repository',
          isTv: tv,
          rows: [
            if (AboutScreen.repoUrl.isNotEmpty)
              _DetailRow(
                icon: LucideIcons.gitBranch,
                label: 'GitHub',
                value: AboutScreen.repoUrl,
                isTv: tv,
                onTap: () => _copy('Repository URL', AboutScreen.repoUrl),
              ),
            _DetailRow(
              icon: LucideIcons.scale,
              label: 'License',
              value: AboutScreen.licenseName,
              isTv: tv,
            ),
            _DetailRow(
              icon: LucideIcons.layers,
              label: 'Powered by',
              value: 'Flutter · media_kit (libmpv) · Cloudflare Workers',
              isTv: tv,
            ),
            _DetailRow(
              icon: LucideIcons.download,
              label: 'Update source',
              value: AppConfig.updateRepo.trim().isNotEmpty
                  ? AppConfig.updateRepo.trim()
                  : 'Disabled (local build)',
              isTv: tv,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Developer',
          isTv: tv,
          rows: [
            _DetailRow(
              icon: LucideIcons.user,
              label: AboutScreen.authorName,
              value: 'Creator of HomeFlix, Hivefy & Hivetube',
              isTv: tv,
            ),
            _DetailRow(
              icon: LucideIcons.globe,
              label: 'Portfolio',
              value: AboutScreen.authorPortfolio,
              isTv: tv,
              onTap: () => _copy('Portfolio URL', AboutScreen.authorPortfolio),
            ),
            _DetailRow(
              icon: LucideIcons.code,
              label: 'GitHub Profile',
              value: AboutScreen.authorGithub,
              isTv: tv,
              onTap: () => _copy('GitHub profile URL', AboutScreen.authorGithub),
            ),
          ],
        ),
      ],
    );

    return Scaffold(
      backgroundColor: HomeflixColors.background,
      appBar: tv
          ? null
          : AppBar(
              backgroundColor: HomeflixColors.background,
              title: const Text('About HomeFlix'),
            ),
      body: tv
          ? TvSafeArea(child: DpadRegion(child: body))
          : body,
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.rows,
    required this.isTv,
  });

  final String title;
  final List<_DetailRow> rows;
  final bool isTv;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: HomeflixColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HomeflixColors.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: HomeflixColors.textSecondary,
              ),
            ),
          ),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, indent: 52, color: HomeflixColors.divider),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.isTv,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool isTv;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Icon(icon, size: 18, color: HomeflixColors.textSecondary),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: HomeflixColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: HomeflixColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null)
            const Icon(
              LucideIcons.copy,
              size: 16,
              color: HomeflixColors.textMuted,
            ),
        ],
      ),
    );

    if (onTap == null) return row;
    if (isTv) {
      return DpadFocusable(
        onSelect: onTap,
        effects: tvFocusEffects(radius: 8, scale: 1.01),
        child: row,
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: row,
    );
  }
}
