import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import 'mobile_details_screen.dart';

class MobileSearchScreen extends ConsumerStatefulWidget {
  const MobileSearchScreen({super.key});

  @override
  ConsumerState<MobileSearchScreen> createState() => _MobileSearchScreenState();
}

class _MobileSearchScreenState extends ConsumerState<MobileSearchScreen> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  List<MediaItem> _results = const [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final items = await client.getItems(query: query);
      if (!mounted) return;
      setState(() {
        _results = items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Search movies & series...',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
          ),
          onChanged: (value) {
            _debounce?.cancel();
            _debounce = Timer(
              const Duration(milliseconds: 300),
              () => _search(value),
            );
          },
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: HomeflixColors.accent),
            )
          : _results.isEmpty
              ? const Center(
                  child: Text(
                    'No matching videos found.',
                    style: TextStyle(color: HomeflixColors.textSecondary),
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    childAspectRatio: 2 / 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                  ),
                  itemCount: _results.length,
                  itemBuilder: (_, index) {
                    final item = _results[index];
                    return GestureDetector(
                      onTap: () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) =>
                              MobileDetailsScreen(initialItem: item),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: item.posterUrl != null &&
                                item.posterUrl!.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: item.posterUrl!,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                color: HomeflixColors.surface,
                                padding: const EdgeInsets.all(8),
                                alignment: Alignment.center,
                                child: Text(
                                  item.displayTitle,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                      ),
                    );
                  },
                ),
    );
  }
}
