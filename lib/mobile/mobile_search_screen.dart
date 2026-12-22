import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../core/voice_search.dart';
import 'mobile_details_screen.dart';
import 'mobile_widgets.dart';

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
  bool _failed = false;
  String _query = '';
  int _seq = 0;
  bool _voice = false;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    _search('');
    VoiceSearch.isAvailable().then((yes) {
      if (yes && mounted) setState(() => _voice = true);
    });
  }

  Future<void> _listen() async {
    if (_listening) {
      await VoiceSearch.cancel();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _listening = true);
    String? said, problem;
    try {
      said = await VoiceSearch.listen();
    } on FormatException catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    setState(() => _listening = false);
    if (said != null) {
      _debounce?.cancel();
      _ctrl.text = said;
      _search(said);
    }
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  void dispose() {
    if (_listening) VoiceSearch.cancel();
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;
    final seq = ++_seq;
    setState(() {
      _loading = true;
      _failed = false;
      _query = query.trim();
    });
    try {
      final items = await client.getItems(query: query);
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = collapseSeries(items);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _seq) return;
      setState(() {
        _results = const [];
        _failed = true;
        _loading = false;
      });
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _seq++; // Anything still in flight is for an older query.
    setState(() {}); // Show or hide the clear button.
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(value));
  }

  void _clear() {
    _debounce?.cancel();
    _ctrl.clear();
    _search('');
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: HomeflixColors.accent),
      );
    }
    if (_failed) {
      return MobileMessage(
        message: 'Could not search. Check your connection and try again.',
        onRetry: () => _search(_ctrl.text),
      );
    }
    if (_results.isEmpty) {
      return MobileMessage(
        message: _query.isEmpty
            ? 'No videos yet. Add a video from the Add tab.'
            : 'No results for "$_query". Try another title.',
      );
    }
    return SafeArea(
      top: false,
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          if (_query.isEmpty)
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(12, 12, 12, 0),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'All titles',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: HomeflixColors.textPrimary,
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.all(12),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 130,
                childAspectRatio: 2 / 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemCount: _results.length,
              itemBuilder: (_, index) {
                final item = _results[index];
                return MobilePosterCard(
                  item: item,
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => MobileDetailsScreen(initialItem: item),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _ctrl,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: _listening ? 'Listening…' : 'Search movies and series',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            suffixIcon: _ctrl.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(LucideIcons.x, size: 20),
                    onPressed: _clear,
                  ),
          ),
          onChanged: _onChanged,
        ),
        actions: [
          if (_voice)
            IconButton(
              key: const Key('voice_search'),
              tooltip: _listening ? 'Stop listening' : 'Search by voice',
              icon: Icon(
                LucideIcons.mic,
                color: _listening ? HomeflixColors.accent : null,
              ),
              onPressed: _listen,
            ),
        ],
      ),
      body: _body(),
    );
  }
}
