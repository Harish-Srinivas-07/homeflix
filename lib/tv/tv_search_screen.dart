import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'tv_details_screen.dart';
import 'tv_widgets.dart';

class TvSearchScreen extends ConsumerStatefulWidget {
  const TvSearchScreen({super.key});

  @override
  ConsumerState<TvSearchScreen> createState() => _TvSearchScreenState();
}

class _TvSearchScreenState extends ConsumerState<TvSearchScreen> {
  final _controller = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'tv_search_input');
  Timer? _debounce;
  List<MediaItem> _results = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _runSearch('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      _runSearch(value);
    });
  }

  Future<void> _runSearch(String query) async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final items = await client.getItems(query: query);
      if (!mounted) return;
      setState(() {
        _results = items;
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: TvSafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TvActionButton(
                  label: 'Back',
                  icon: LucideIcons.arrowLeft,
                  onSelect: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: DpadFocusable(
                    autofocus: true,
                    excludeChildFocus: false,
                    onSelect: () => _searchFocus.requestFocus(),
                    effects: tvFocusEffects(radius: 10, scale: 1.01),
                    child: TextField(
                      focusNode: _searchFocus,
                      controller: _controller,
                      onChanged: _onChanged,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (value) => _runSearch(value),
                      style: const TextStyle(
                        fontSize: 18,
                        color: HomeflixColors.textPrimary,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Search movies and series...',
                        prefixIcon: Icon(LucideIcons.search),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (_loading)
              const Expanded(
                child: Center(
                  child: CircularProgressIndicator(color: HomeflixColors.accent),
                ),
              )
            else if (_error != null)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        style: const TextStyle(color: HomeflixColors.accent),
                      ),
                      const SizedBox(height: 16),
                      TvActionButton(
                        label: 'Retry',
                        icon: LucideIcons.refreshCw,
                        primary: true,
                        onSelect: () => _runSearch(_controller.text),
                      ),
                    ],
                  ),
                ),
              )
            else if (_results.isEmpty)
              const Expanded(
                child: Center(
                  child: Text(
                    'No matching videos found.',
                    style: TextStyle(
                      fontSize: 18,
                      color: HomeflixColors.textSecondary,
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: DpadRegion(
                  child: GridView.builder(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 190,
                      childAspectRatio: 2 / 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                    ),
                    itemCount: _results.length,
                    itemBuilder: (context, index) {
                      final item = _results[index];
                      return TvPosterCard(
                        item: item,
                        entry: index == 0,
                        onSelect: () {
                          Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => TvDetailsScreen(initialItem: item),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
