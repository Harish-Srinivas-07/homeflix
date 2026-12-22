import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'subtitles_sheet.dart';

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
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: HomeflixColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _EditMetadataSheet(item: item),
    );
    if (saved == true) {
      _refresh();
    }
  }

  Future<void> _openSubtitles(MediaItem item) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: HomeflixColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => SubtitlesSheet(item: item),
      );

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
                        if (action == 'subtitles') _openSubtitles(item);
                        if (action == 'delete') _deleteItem(item);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('Edit')),
                        PopupMenuItem(
                          value: 'subtitles',
                          child: Text('Subtitles'),
                        ),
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

class _EditMetadataSheet extends ConsumerStatefulWidget {
  const _EditMetadataSheet({required this.item});

  final MediaItem item;

  @override
  ConsumerState<_EditMetadataSheet> createState() => _EditMetadataSheetState();
}

class _EditMetadataSheetState extends ConsumerState<_EditMetadataSheet> {
  late final TextEditingController _tmdbCtrl;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _seriesCtrl;
  late final TextEditingController _seasonCtrl;
  late final TextEditingController _episodeCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _genresCtrl;
  late final TextEditingController _overviewCtrl;

  late ItemKind _kind = widget.item.kind;
  late int? _tmdbId = widget.item.tmdbId;
  late String? _posterPreviewUrl = widget.item.posterUrl;
  String? _newPosterUrl;
  bool _posterDirty = false;
  String? _newBackdropUrl;
  bool _backdropDirty = false;

  bool _searchingTmdb = false;
  bool _tmdbSearched = false;
  String? _tmdbError;
  String _lastTmdbQuery = '';
  int _tmdbSearchSeq = 0;
  List<TmdbSearchResult> _tmdbResults = const [];

  bool _uploadingPoster = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _tmdbCtrl = TextEditingController(
      text: item.displayTitle,
    );
    _titleCtrl = TextEditingController(text: item.title);
    _seriesCtrl = TextEditingController(text: item.seriesTitle ?? '');
    _seasonCtrl = TextEditingController(text: item.season?.toString() ?? '');
    _episodeCtrl = TextEditingController(text: item.episode?.toString() ?? '');
    _yearCtrl = TextEditingController(text: item.year?.toString() ?? '');
    _genresCtrl = TextEditingController(text: item.genres.join(', '));
    _overviewCtrl = TextEditingController(text: item.overview ?? '');
  }

  @override
  void dispose() {
    _tmdbCtrl.dispose();
    _titleCtrl.dispose();
    _seriesCtrl.dispose();
    _seasonCtrl.dispose();
    _episodeCtrl.dispose();
    _yearCtrl.dispose();
    _genresCtrl.dispose();
    _overviewCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchTmdb() async {
    final query = _tmdbCtrl.text.trim().isNotEmpty
        ? _tmdbCtrl.text.trim()
        : _titleCtrl.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a title or IMDb ID (e.g. tt0816692).'),
        ),
      );
      return;
    }
    final client = ref.read(adminApiClientProvider);
    if (client == null) {
      setState(() {
        _tmdbError = 'Worker URL is not configured. Open Setup first.';
        _tmdbSearched = false;
        _tmdbResults = const [];
      });
      return;
    }

    final seq = ++_tmdbSearchSeq;
    setState(() {
      _searchingTmdb = true;
      _tmdbError = null;
      _lastTmdbQuery = query;
    });
    try {
      final results = await client.searchTmdb(query);
      if (!mounted || seq != _tmdbSearchSeq) return;
      setState(() {
        _tmdbResults = results;
        _tmdbSearched = true;
        _searchingTmdb = false;
      });
    } catch (e) {
      if (!mounted || seq != _tmdbSearchSeq) return;
      final raw = e is HomeflixApiException ? e.message : e.toString();
      final message = raw.toLowerCase().startsWith('tmdb')
          ? raw
          : 'TMDB search failed: $raw';
      setState(() {
        _searchingTmdb = false;
        _tmdbSearched = false;
        _tmdbResults = const [];
        _tmdbError = message;
      });
    }
  }

  void _applyTmdbMatch(TmdbSearchResult match) {
    setState(() {
      _kind = match.kind;
      _tmdbId = match.tmdbId;
      if (match.kind == ItemKind.episode) {
        _seriesCtrl.text = match.title;
        if (_titleCtrl.text.trim().isEmpty) {
          _titleCtrl.text = match.title;
        }
      } else {
        _titleCtrl.text = match.title;
      }
      _yearCtrl.text = match.year?.toString() ?? '';
      _genresCtrl.text = match.genres.join(', ');
      _overviewCtrl.text = match.overview;
      _newPosterUrl = match.posterUrl;
      _posterPreviewUrl = match.posterUrl;
      _posterDirty = true;
      _newBackdropUrl = match.backdropUrl;
      _backdropDirty = true;
      _tmdbResults = const [];
      _tmdbSearched = false;
      _tmdbError = null;
    });
  }

  Future<void> _pickManualPoster() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1000,
      imageQuality: 88,
    );
    if (picked == null) return;

    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    setState(() => _uploadingPoster = true);
    try {
      final bytes = await picked.readAsBytes();
      final lower = picked.name.toLowerCase();
      final contentType = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      final uploaded = await client.uploadPoster(
        bytes,
        contentType: contentType,
      );
      if (!mounted) return;
      setState(() {
        _newPosterUrl = uploaded.posterUrl;
        _posterPreviewUrl = uploaded.previewUrl;
        _posterDirty = true;
        _uploadingPoster = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingPoster = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Poster upload failed: $e')),
      );
    }
  }

  Future<void> _save() async {
    final title = _titleCtrl.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Title is required.')),
      );
      return;
    }
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    setState(() => _saving = true);
    try {
      final payload = <String, dynamic>{
        'kind': _kind.name,
        'title': title,
        'series_title': _kind == ItemKind.episode
            ? (_seriesCtrl.text.trim().isEmpty
                ? null
                : _seriesCtrl.text.trim())
            : null,
        'season': _kind == ItemKind.episode
            ? int.tryParse(_seasonCtrl.text.trim())
            : null,
        'episode': _kind == ItemKind.episode
            ? int.tryParse(_episodeCtrl.text.trim())
            : null,
        'year': int.tryParse(_yearCtrl.text.trim()),
        'overview': _overviewCtrl.text.trim().isEmpty
            ? null
            : _overviewCtrl.text.trim(),
        'genres': _genresCtrl.text
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
        'tmdb_id': _tmdbId,
        if (_posterDirty) 'poster_url': _newPosterUrl,
        if (_backdropDirty) 'backdrop_url': _newBackdropUrl,
      };
      await client.updateItem(widget.item.id, payload);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Update failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: HomeflixColors.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 10),
              child: Row(
                children: [
                  const Icon(
                    LucideIcons.pencil,
                    size: 18,
                    color: HomeflixColors.accent,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Edit Metadata',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(LucideIcons.x, size: 20),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: HomeflixColors.divider),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('edit_tmdb_query'),
                            controller: _tmdbCtrl,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _searchTmdb(),
                            decoration: const InputDecoration(
                              labelText: 'TMDB title or IMDb ID',
                              hintText: 'e.g. Interstellar or tt0816692',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 48,
                          child: ElevatedButton.icon(
                            key: const Key('edit_tmdb_search'),
                            onPressed: _searchingTmdb ? null : _searchTmdb,
                            icon: _searchingTmdb
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(LucideIcons.search, size: 17),
                            label: const Text('Search'),
                          ),
                        ),
                      ],
                    ),
                    if (_tmdbError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _tmdbError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: HomeflixColors.accent,
                        ),
                      ),
                    ] else if (!_searchingTmdb &&
                        _tmdbSearched &&
                        _tmdbResults.isEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'No TMDB matches found for "$_lastTmdbQuery". Try searching just the title or an IMDb ID.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: HomeflixColors.textSecondary,
                        ),
                      ),
                    ],
                    if (_tmdbResults.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 204,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _tmdbResults.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (_, index) {
                            final match = _tmdbResults[index];
                            return InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _applyTmdbMatch(match),
                              child: Container(
                                width: 112,
                                decoration: BoxDecoration(
                                  color: HomeflixColors.surfaceElevated,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: match.posterUrl != null
                                          ? CachedNetworkImage(
                                              imageUrl: match.posterUrl!,
                                              fit: BoxFit.cover,
                                              placeholder: (_, _) =>
                                                  const Center(
                                                child: Icon(
                                                  LucideIcons.film,
                                                  size: 22,
                                                ),
                                              ),
                                              errorWidget: (_, _, _) =>
                                                  const Center(
                                                child: Icon(
                                                  LucideIcons.film,
                                                  size: 22,
                                                ),
                                              ),
                                            )
                                          : const Icon(
                                              LucideIcons.film,
                                              size: 24,
                                            ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            match.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            '${match.kind == ItemKind.episode ? 'TV' : 'Movie'}'
                                            '${match.year != null ? ' · ${match.year}' : ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color:
                                                  HomeflixColors.textSecondary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SegmentedButton<ItemKind>(
                      segments: const [
                        ButtonSegment(
                          value: ItemKind.movie,
                          label: Text('Movie'),
                        ),
                        ButtonSegment(
                          value: ItemKind.episode,
                          label: Text('Episode'),
                        ),
                      ],
                      selected: {_kind},
                      onSelectionChanged: (sel) =>
                          setState(() => _kind = sel.first),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _titleCtrl,
                      decoration: const InputDecoration(labelText: 'Title'),
                    ),
                    if (_kind == ItemKind.episode) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _seriesCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Series Title'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _seasonCtrl,
                              keyboardType: TextInputType.number,
                              decoration:
                                  const InputDecoration(labelText: 'Season'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _episodeCtrl,
                              keyboardType: TextInputType.number,
                              decoration:
                                  const InputDecoration(labelText: 'Episode'),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _yearCtrl,
                            keyboardType: TextInputType.number,
                            decoration:
                                const InputDecoration(labelText: 'Year'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: _genresCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Genres (comma-separated)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _overviewCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(labelText: 'Overview'),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (_posterPreviewUrl != null &&
                            _posterPreviewUrl!.isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: CachedNetworkImage(
                              imageUrl: _posterPreviewUrl!,
                              width: 48,
                              height: 72,
                              fit: BoxFit.cover,
                              placeholder: (_, _) => const SizedBox(
                                width: 48,
                                height: 72,
                                child: Center(
                                  child: Icon(LucideIcons.image, size: 18),
                                ),
                              ),
                              errorWidget: (_, _, _) => const SizedBox(
                                width: 48,
                                height: 72,
                                child: Center(
                                  child: Icon(LucideIcons.imageOff, size: 18),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              OutlinedButton.icon(
                                onPressed:
                                    _uploadingPoster ? null : _pickManualPoster,
                                icon: _uploadingPoster
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(LucideIcons.image, size: 16),
                                label: const Text('Upload Poster'),
                              ),
                              if (_posterPreviewUrl != null &&
                                  _posterPreviewUrl!.isNotEmpty)
                                TextButton(
                                  onPressed: () => setState(() {
                                    _posterPreviewUrl = null;
                                    _newPosterUrl = null;
                                    _posterDirty = true;
                                  }),
                                  child: const Text('Clear'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: HomeflixColors.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      key: const Key('edit_metadata_save'),
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Save'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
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
