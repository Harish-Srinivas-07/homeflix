import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';

class AdminAddVideoScreen extends ConsumerStatefulWidget {
  const AdminAddVideoScreen({
    super.key,
    this.onUploadStarted,
    this.sharedLinkListenable,
  });

  final VoidCallback? onUploadStarted;
  final ValueListenable<String?>? sharedLinkListenable;

  @override
  ConsumerState<AdminAddVideoScreen> createState() =>
      _AdminAddVideoScreenState();
}

class _AdminAddVideoScreenState extends ConsumerState<AdminAddVideoScreen> {
  final _linkCtrl = TextEditingController();
  final _tmdbCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _seriesTitleCtrl = TextEditingController();
  final _yearCtrl = TextEditingController();
  final _genresCtrl = TextEditingController();
  final _overviewCtrl = TextEditingController();
  final _seasonCtrl = TextEditingController();
  final _episodeCtrl = TextEditingController();

  ItemKind _kind = ItemKind.movie;
  int? _tmdbId;
  String? _posterUrl;
  String? _posterPreviewUrl;
  String? _backdropUrl;

  LinkCheckResult? _linkCheck;
  bool _checkingLink = false;
  bool _searchingTmdb = false;
  bool _tmdbSearched = false;
  String? _tmdbError;
  String _lastTmdbQuery = '';
  int _tmdbSearchSeq = 0;
  bool _uploadingPoster = false;
  bool _startingUpload = false;
  List<TmdbSearchResult> _tmdbResults = const [];

  @override
  void initState() {
    super.initState();
    _applySharedLink();
    widget.sharedLinkListenable?.addListener(_applySharedLink);
  }

  void _applySharedLink() {
    final shared = widget.sharedLinkListenable?.value;
    if (shared != null && shared.trim().isNotEmpty) {
      _linkCtrl.text = shared.trim();
    }
  }

  @override
  void dispose() {
    widget.sharedLinkListenable?.removeListener(_applySharedLink);
    _linkCtrl.dispose();
    _tmdbCtrl.dispose();
    _titleCtrl.dispose();
    _seriesTitleCtrl.dispose();
    _yearCtrl.dispose();
    _genresCtrl.dispose();
    _overviewCtrl.dispose();
    _seasonCtrl.dispose();
    _episodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkLink() async {
    final url = _linkCtrl.text.trim();
    if (url.isEmpty) return;
    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    setState(() {
      _checkingLink = true;
      _linkCheck = null;
    });

    try {
      final result = await client.checkLink(url);
      if (!mounted) return;
      setState(() {
        _linkCheck = result;
        _checkingLink = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _checkingLink = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Link check failed: $e')),
      );
    }
  }

  Future<void> _searchTmdb() async {
    final query = _tmdbCtrl.text.trim().isNotEmpty
        ? _tmdbCtrl.text.trim()
        : _titleCtrl.text.trim();
    if (query.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a movie or series title to search TMDB.')),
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
      final message = raw.toLowerCase().startsWith('tmdb search failed')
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
        _seriesTitleCtrl.text = match.title;
        if (_titleCtrl.text.trim().isEmpty) {
          _titleCtrl.text = match.title;
        }
      } else {
        _titleCtrl.text = match.title;
      }
      _yearCtrl.text = match.year?.toString() ?? '';
      _genresCtrl.text = match.genres.join(', ');
      _overviewCtrl.text = match.overview;
      _posterUrl = match.posterUrl;
      _posterPreviewUrl = match.posterUrl;
      _backdropUrl = match.backdropUrl;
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
        _posterUrl = uploaded.posterUrl;
        _posterPreviewUrl = uploaded.previewUrl;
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

  Future<void> _startUpload() async {
    final link = _linkCtrl.text.trim();
    final title = _titleCtrl.text.trim();
    if (link.isEmpty || title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Source link and title are required.')),
      );
      return;
    }

    final client = ref.read(adminApiClientProvider);
    if (client == null) return;

    setState(() => _startingUpload = true);
    try {
      await client.startUpload(
        sourceUrl: link,
        kind: _kind,
        title: title,
        seriesTitle: _kind == ItemKind.episode ? _seriesTitleCtrl.text.trim() : null,
        year: int.tryParse(_yearCtrl.text.trim()),
        overview: _overviewCtrl.text.trim(),
        genres: _genresCtrl.text
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(),
        tmdbId: _tmdbId,
        posterUrl: _posterUrl,
        backdropUrl: _backdropUrl,
        season: _kind == ItemKind.episode
            ? int.tryParse(_seasonCtrl.text.trim())
            : null,
        episode: _kind == ItemKind.episode
            ? int.tryParse(_episodeCtrl.text.trim())
            : null,
      );

      if (!mounted) return;
      setState(() => _startingUpload = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Upload started on Cloudflare Worker.')),
      );
      widget.onUploadStarted?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _startingUpload = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start upload: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _linkCtrl,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'Direct Video Download URL',
            hintText: 'https://...',
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            SizedBox(
              height: 44,
              child: ElevatedButton.icon(
                onPressed: _checkingLink ? null : _checkLink,
                icon: _checkingLink
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(LucideIcons.link, size: 16),
                label: const Text('Check link'),
              ),
            ),
            const SizedBox(width: 12),
            if (_linkCheck != null)
              Expanded(
                child: Text(
                  '${formatBytes(_linkCheck!.sizeBytes)} · '
                  '${_linkCheck!.contentType ?? 'unknown'} · '
                  '${_linkCheck!.acceptRanges ? 'Ranges OK' : 'No ranges'}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: HomeflixColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
        if (_linkCheck != null &&
            !_linkCheck!.acceptRanges &&
            (_linkCheck!.sizeBytes ?? 0) > 150 * 1024 * 1024)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Warning: Source does not support HTTP Range requests. Files over 150 MB cannot be streamed in one Worker invocation on Cloudflare Free Tier.',
              style: TextStyle(fontSize: 12, color: HomeflixColors.accent),
            ),
          ),
        if (_linkCheck?.faststartHint == 'moov_after_mdat')
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Warning: MP4 moov atom is after mdat; seeking may start slowly unless remuxed with +faststart.',
              style: TextStyle(fontSize: 12, color: HomeflixColors.warning),
            ),
          ),
        const Divider(height: 28),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _tmdbCtrl,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _searchTmdb(),
                decoration: const InputDecoration(
                  labelText: 'Search TMDB',
                  hintText: 'Title, year, or IMDb ID (tt...)',
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _searchingTmdb ? null : _searchTmdb,
                child: _searchingTmdb
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Search'),
              ),
            ),
          ],
        ),
        if (_tmdbError != null) ...[
          const SizedBox(height: 10),
          Text(
            _tmdbError!,
            style: const TextStyle(fontSize: 12, color: HomeflixColors.accent),
          ),
        ] else if (!_searchingTmdb && _tmdbSearched && _tmdbResults.isEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'No TMDB matches found for "$_lastTmdbQuery". Try searching just the title.',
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
                  onTap: () => _applyTmdbMatch(match),
                  child: Container(
                    width: 112,
                    decoration: BoxDecoration(
                      color: HomeflixColors.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: match.posterUrl != null
                              ? CachedNetworkImage(
                                  imageUrl: match.posterUrl!,
                                  fit: BoxFit.cover,
                                  placeholder: (_, _) => const Center(
                                    child: Icon(LucideIcons.film, size: 22),
                                  ),
                                  errorWidget: (_, _, _) => const Center(
                                    child: Icon(LucideIcons.film, size: 22),
                                  ),
                                )
                              : const Icon(LucideIcons.film, size: 24),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                                  color: HomeflixColors.textSecondary,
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
            ButtonSegment(value: ItemKind.movie, label: Text('Movie')),
            ButtonSegment(value: ItemKind.episode, label: Text('Episode')),
          ],
          selected: {_kind},
          onSelectionChanged: (sel) => setState(() => _kind = sel.first),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _titleCtrl,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        if (_kind == ItemKind.episode) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _seriesTitleCtrl,
            decoration: const InputDecoration(labelText: 'Series Title'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _seasonCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Season'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _episodeCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Episode'),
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
                decoration: const InputDecoration(labelText: 'Year'),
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
            if (_posterPreviewUrl != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: CachedNetworkImage(
                  imageUrl: _posterPreviewUrl!,
                  width: 56,
                  height: 84,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => const SizedBox(
                    width: 56,
                    height: 84,
                    child: Center(child: Icon(LucideIcons.image, size: 20)),
                  ),
                  errorWidget: (_, _, _) => const SizedBox(
                    width: 56,
                    height: 84,
                    child: Center(child: Icon(LucideIcons.imageOff, size: 20)),
                  ),
                ),
              ),
            if (_posterPreviewUrl != null) const SizedBox(width: 12),
            SizedBox(
              height: 44,
              child: OutlinedButton.icon(
                onPressed: _uploadingPoster ? null : _pickManualPoster,
                icon: _uploadingPoster
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(LucideIcons.image, size: 17),
                label: const Text('Choose Poster from Gallery'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        SizedBox(
          height: 48,
          child: ElevatedButton.icon(
            onPressed: _startingUpload ? null : _startUpload,
            icon: _startingUpload
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(LucideIcons.cloudUpload, size: 18),
            label: Text(_startingUpload ? 'Starting...' : 'Start Upload'),
          ),
        ),
      ],
    );
  }
}
