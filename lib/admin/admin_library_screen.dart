import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';

class AdminLibraryScreen extends ConsumerStatefulWidget {
  const AdminLibraryScreen({super.key});

  @override
  ConsumerState<AdminLibraryScreen> createState() => _AdminLibraryScreenState();
}

class _AdminLibraryScreenState extends ConsumerState<AdminLibraryScreen> {
  List<MediaItem> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final client = ref.read(adminApiClientProvider);
    if (client == null) {
      setState(() {
        _loading = false;
        _error = 'Configure Worker URL and token in Setup first.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final items = await client.getAdminItems();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _deleteItem(MediaItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Delete Video?'),
        content: Text(
          'This removes "${item.displayTitle}" from D1 and deletes its file from R2.',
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
      await client.deleteItem(item.id);
      _refresh();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Delete failed: $e')),
      );
    }
  }

  Future<void> _editItem(MediaItem item) async {
    final titleCtrl = TextEditingController(text: item.title);
    final seriesCtrl = TextEditingController(text: item.seriesTitle ?? '');
    final yearCtrl = TextEditingController(text: item.year?.toString() ?? '');
    final overviewCtrl = TextEditingController(text: item.overview ?? '');
    final genresCtrl = TextEditingController(text: item.genres.join(', '));

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: HomeflixColors.surface,
        title: const Text('Edit Metadata'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              const SizedBox(height: 10),
              if (item.kind == ItemKind.episode) ...[
                TextField(
                  controller: seriesCtrl,
                  decoration: const InputDecoration(labelText: 'Series Title'),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: yearCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Year'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: genresCtrl,
                decoration: const InputDecoration(
                  labelText: 'Genres (comma-separated)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: overviewCtrl,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Overview'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (saved == true) {
      final client = ref.read(adminApiClientProvider);
      if (client != null) {
        try {
          await client.updateItem(item.id, {
            'title': titleCtrl.text.trim(),
            if (item.kind == ItemKind.episode)
              'series_title': seriesCtrl.text.trim(),
            'year': int.tryParse(yearCtrl.text.trim()),
            'overview': overviewCtrl.text.trim(),
            'genres': genresCtrl.text
                .split(',')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList(),
          });
          _refresh();
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Update failed: $e')),
            );
          }
        }
      }
    }

    titleCtrl.dispose();
    seriesCtrl.dispose();
    yearCtrl.dispose();
    overviewCtrl.dispose();
    genresCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: HomeflixColors.accent),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: HomeflixColors.accent),
              ),
              const SizedBox(height: 14),
              ElevatedButton(onPressed: _refresh, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: _items.isEmpty
          ? ListView(
              children: const [
                SizedBox(height: 160),
                Center(
                  child: Text(
                    'Library is empty. Tap Add to ingest a video.',
                    style: TextStyle(color: HomeflixColors.textSecondary),
                  ),
                ),
              ],
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = _items[index];
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(10),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 48,
                        height: 72,
                        child: item.posterUrl != null &&
                                item.posterUrl!.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: item.posterUrl!,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                color: HomeflixColors.surfaceElevated,
                                child: const Icon(LucideIcons.film, size: 20),
                              ),
                      ),
                    ),
                    title: Text(
                      item.displayTitle,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.episodeLabel != null)
                          Text(item.episodeLabel!),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _StatusChip(status: item.status),
                            if (item.sizeBytes != null)
                              Text(
                                formatBytes(item.sizeBytes),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: HomeflixColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (action) {
                        if (action == 'edit') _editItem(item);
                        if (action == 'delete') _deleteItem(item);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final ItemStatus status;

  @override
  Widget build(BuildContext context) {
    final Color color;
    switch (status) {
      case ItemStatus.ready:
        color = HomeflixColors.matchGreen;
      case ItemStatus.failed:
        color = HomeflixColors.accent;
      case ItemStatus.processing:
        color = HomeflixColors.warning;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(36),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color),
      ),
      child: Text(
        status.name,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
