import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/subtitle_file.dart';
import '../core/theme.dart';

/// Lists, adds and deletes the subtitle files saved for one video.
class SubtitlesSheet extends ConsumerStatefulWidget {
  const SubtitlesSheet({super.key, required this.item, this.pickFile});

  final MediaItem item;

  /// Overridable file picker for tests.
  final Future<ExternalSubtitle?> Function()? pickFile;

  @override
  ConsumerState<SubtitlesSheet> createState() => _SubtitlesSheetState();
}

class _SubtitlesSheetState extends ConsumerState<SubtitlesSheet> {
  List<ExternalSubtitle>? _subs;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(() async {});
  }

  /// Runs [action], then reloads the list; errors stay visible in the sheet.
  Future<void> _run(Future<void> Function() action) async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) {
      setState(() => _error = 'Add your Worker URL and token in Setup first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    List<ExternalSubtitle>? subs;
    try {
      await action();
      subs = await client.getSubtitles(widget.item.id);
    } on FormatException catch (e) {
      error = e.message;
    } catch (e) {
      error = '$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _subs = subs ?? _subs;
    });
  }

  Future<void> _add() => _run(() async {
        final sub = await (widget.pickFile ?? pickSubtitleFile)();
        if (sub == null) return;
        await ref
            .read(adminApiClientProvider)!
            .uploadSubtitle(widget.item.id, sub);
      });

  Future<void> _delete(ExternalSubtitle sub) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Delete subtitle?'),
        content: Text('"${sub.label}" will be removed from all your devices.'),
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
    if (ok != true || !mounted) return;
    await _run(() => ref.read(adminApiClientProvider)!.deleteSubtitle(sub.id!));
  }

  @override
  Widget build(BuildContext context) {
    final subs = _subs;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Subtitles', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              [
                widget.item.displayTitle,
                ?widget.item.episodeLabel,
              ].join(', '),
              style: const TextStyle(color: HomeflixColors.textSecondary),
            ),
            const SizedBox(height: 12),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: HomeflixColors.warning),
                ),
              ),
            if (subs != null && subs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No subtitle files yet. Add a .srt or .vtt file and it will '
                  'show in the player on your phone and TVs.',
                  style: TextStyle(color: HomeflixColors.textSecondary),
                ),
              ),
            if (subs != null)
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final sub in subs)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(LucideIcons.captions),
                        title: Text(sub.label),
                        trailing: IconButton(
                          tooltip: 'Delete ${sub.label}',
                          icon: const Icon(LucideIcons.trash2, size: 20),
                          onPressed: _busy ? null : () => _delete(sub),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              key: const Key('subtitle_add'),
              onPressed: _busy ? null : _add,
              icon: const Icon(LucideIcons.plus, size: 18),
              label: Text(_busy ? 'Working…' : 'Add subtitle file'),
            ),
          ],
        ),
      ),
    );
  }
}
