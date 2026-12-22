import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/library_view.dart';
import '../core/models.dart';
import '../core/providers.dart';
import '../core/theme.dart';
import '../core/voice_search.dart';
import 'tv_details_screen.dart';
import 'tv_widgets.dart';

/// Keypad layout: a row of wide keys, a–z and 0–9 in six columns, then voice
/// (where the TV has it) and the system keyboard. Multi-character entries are
/// commands.
List<List<String>> _buildKeyRows({required bool voice}) => [
  const ['space', 'delete', 'clear'],
  for (var i = 0; i < 36; i += 6)
    'abcdefghijklmnopqrstuvwxyz0123456789'.substring(i, i + 6).split(''),
  [if (voice) 'voice', 'keyboard'],
];

const _keyLabels = {
  'space': 'Space',
  'delete': 'Delete',
  'clear': 'Clear',
  'voice': 'Speak',
  'keyboard': 'Use keyboard',
};

final _typeable = RegExp(r'^[a-zA-Z0-9 ]$');

class TvSearchScreen extends ConsumerStatefulWidget {
  const TvSearchScreen({super.key});

  @override
  ConsumerState<TvSearchScreen> createState() => _TvSearchScreenState();
}

class _TvSearchScreenState extends ConsumerState<TvSearchScreen> {
  final _controller = TextEditingController();

  /// The real text field, only focused on request (system keyboard, voice).
  final _fieldFocus = FocusNode(
    debugLabel: 'tv_search_input',
    skipTraversal: true,
  );
  List<List<String>> _keyRows = _buildKeyRows(voice: false);
  bool _listening = false;
  late final _keys = {
    for (final row in _buildKeyRows(voice: true))
      for (final k in row) k: FocusNode(debugLabel: 'search_key_$k'),
  };
  final _resultsKey = GlobalKey<DpadRegionState>();
  String _lastKey = 'a';

  Timer? _debounce;
  int _request = 0;
  List<MediaItem> _all = const [];
  List<MediaItem> _continue = const [];
  List<MediaItem> _matches = const [];

  /// The query [_matches] answers; empty while there are no search results.
  String _resultQuery = '';
  String? _genre;
  bool _loading = true;
  String? _error;

  String get _query => _controller.text.trim();

  @override
  void initState() {
    super.initState();
    _fieldFocus.addListener(_onFieldFocus);
    FocusManager.instance.addEarlyKeyEventHandler(_onHardwareKey);
    _loadLibrary();
    VoiceSearch.isAvailable().then((yes) {
      if (yes && mounted) {
        setState(() => _keyRows = _buildKeyRows(voice: true));
      }
    });
  }

  @override
  void dispose() {
    if (_listening) VoiceSearch.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_onHardwareKey);
    _fieldFocus.removeListener(_onFieldFocus);
    _debounce?.cancel();
    _controller.dispose();
    _fieldFocus.dispose();
    for (final node in _keys.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _onFieldFocus() => setState(() {});

  Future<void> _loadLibrary() async {
    final client = ref.read(tvApiClientProvider);
    if (client == null) return;
    try {
      final results = await Future.wait([
        client.getItems(),
        client.getContinueWatching(),
      ]);
      if (!mounted) return;
      setState(() {
        _all = results[0];
        _continue = results[1];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    _request++; // Anything still in flight is now stale.
    setState(() {
      _error = null;
      if (_query.isEmpty) {
        _resultQuery = '';
        _matches = const [];
      } else {
        _genre = null;
        _debounce = Timer(const Duration(milliseconds: 250), _search);
      }
    });
  }

  Future<void> _search() async {
    _debounce?.cancel();
    final client = ref.read(tvApiClientProvider);
    final query = _query;
    if (client == null || query.isEmpty) return;
    final request = ++_request;
    try {
      final items = await client.getItems(query: query);
      if (!mounted || request != _request) return;
      setState(() {
        _matches = items;
        _resultQuery = query;
        _error = null;
      });
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() => _error = '$e');
    }
  }

  void _retry() {
    _focusKeypad();
    setState(() => _error = null);
    if (_query.isEmpty) {
      _loadLibrary();
    } else {
      _search();
    }
  }

  void _setQuery(String value) {
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    _onQueryChanged();
  }

  void _delete() {
    final text = _controller.text;
    if (text.isEmpty) return;
    _setQuery(text.characters.skipLast(1).toString());
  }

  Future<void> _listen() async {
    if (_listening) {
      await VoiceSearch.cancel();
      return;
    }
    setState(() => _listening = true);
    String? said, problem;
    try {
      said = await VoiceSearch.listen();
    } on FormatException catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    setState(() => _listening = false);
    if (said != null) _setQuery(said);
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  void _press(String key) {
    switch (key) {
      case 'voice':
        _listen();
      case 'space':
        _setQuery('${_controller.text} ');
      case 'delete':
        _delete();
      case 'clear':
        _setQuery('');
      case 'keyboard':
        _fieldFocus.requestFocus();
      default:
        _setQuery('${_controller.text}$key');
    }
  }

  void _focusKeypad() => _keys[_lastKey]!.requestFocus();

  /// Hardware and Bluetooth keyboards. Runs before the focus tree so Space
  /// types instead of pressing the focused key.
  KeyEventResult _onHardwareKey(KeyEvent event) {
    if (event is KeyUpEvent || !mounted) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (_fieldFocus.hasPrimaryFocus) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowUp) {
        _focusKeypad();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (!_keys.values.any((node) => node.hasPrimaryFocus)) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _delete();
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null && _typeable.hasMatch(character)) {
      _setQuery('${_controller.text}${character.toLowerCase()}');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _onKeypadDirection(int row, int column, TraversalDirection direction) {
    final length = _keyRows[row].length;
    switch (direction) {
      case TraversalDirection.left:
        if (column > 0) _keys[_keyRows[row][column - 1]]!.requestFocus();
      case TraversalDirection.right:
        if (column < length - 1) {
          _keys[_keyRows[row][column + 1]]!.requestFocus();
        } else {
          _focusResults();
        }
      case TraversalDirection.up:
      case TraversalDirection.down:
        final next = row + (direction == TraversalDirection.up ? -1 : 1);
        if (next >= 0 && next < _keyRows.length) {
          final target = _keyRows[next];
          final index = ((column + 0.5) / length * target.length).floor();
          _keys[target[index]]!.requestFocus();
        }
    }
    return true;
  }

  void _focusResults() {
    final region = _resultsKey.currentState;
    if (region == null) return;
    final nodes = region.focusNodes.toList();
    if (nodes.isEmpty) return;
    var target = region.lastFocused;
    if (target == null || !nodes.contains(target)) {
      nodes.sort((a, b) {
        final top = a.rect.top.compareTo(b.rect.top);
        return top != 0 ? top : a.rect.left.compareTo(b.rect.left);
      });
      target = nodes.first;
    }
    target.requestFocus();
  }

  /// Left from the first column of the results goes back to the keypad.
  bool _onResultDirection(TraversalDirection direction) {
    if (direction != TraversalDirection.left) return false;
    final current = FocusManager.instance.primaryFocus;
    final region = _resultsKey.currentState;
    if (current == null || region == null) return false;
    final from = current.rect;
    final hasNeighbor = region.focusNodes.any(
      (node) =>
          node != current &&
          node.rect.center.dx < from.center.dx &&
          node.rect.top < from.bottom &&
          node.rect.bottom > from.top,
    );
    if (hasNeighbor) return false;
    _focusKeypad();
    return true;
  }

  Future<void> _openDetails(MediaItem item) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => TvDetailsScreen(initialItem: item)),
    );
    if (mounted) _loadLibrary();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_fieldFocus.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _focusKeypad();
      },
      child: Scaffold(
        body: TvSafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: constraints.maxWidth * 0.32,
                  child: _buildKeypad(
                    (constraints.maxHeight / 13).clamp(30.0, 44.0),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(child: _buildResults()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeypad(double keyHeight) {
    const queryStyle = TextStyle(
      fontSize: 24,
      fontWeight: FontWeight.w700,
      color: HomeflixColors.textPrimary,
    );
    final typing = _fieldFocus.hasFocus;
    final text = _controller.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 52,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Opacity(
                opacity: typing ? 1 : 0,
                child: TextField(
                  focusNode: _fieldFocus,
                  controller: _controller,
                  onChanged: (_) => _onQueryChanged(),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) {
                    _search();
                    _focusKeypad();
                  },
                  style: queryStyle.copyWith(fontSize: 20),
                  decoration: const InputDecoration(hintText: 'Search titles'),
                ),
              ),
              if (!typing)
                Container(
                  alignment: Alignment.centerLeft,
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: HomeflixColors.inputBorder),
                    ),
                  ),
                  child: Row(
                    children: [
                      if (text.isNotEmpty)
                        Flexible(
                          // Keep the end of a long query visible.
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            reverse: true,
                            child: Text(text, style: queryStyle),
                          ),
                        ),
                      // A static caret: a blinking one never settles.
                      Container(
                        width: 2,
                        height: 28,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        color: HomeflixColors.accent,
                      ),
                      if (text.isEmpty)
                        Flexible(
                          child: Text(
                            _listening ? 'Listening…' : 'Search titles',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: queryStyle.copyWith(
                              color: HomeflixColors.textMuted,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        for (final (row, keys) in _keyRows.indexed)
          Padding(
            padding: EdgeInsets.only(top: row == _keyRows.length - 1 ? 8 : 0),
            child: SizedBox(
              height: keyHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (column, key) in keys.indexed)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: _Keycap(
                          key: Key('search_key_$key'),
                          label: key == 'voice' && _listening
                              ? 'Stop'
                              : _keyLabels[key] ?? key,
                          focusNode: _keys[key]!,
                          autofocus: key == 'a',
                          onSelect: () => _press(key),
                          onFocus: () => _lastKey = key,
                          onDirection: (d) =>
                              _onKeypadDirection(row, column, d),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildResults() {
    final size = MediaQuery.sizeOf(context);
    final cardWidth = (size.width * 0.11).clamp(96.0, 140.0);

    Widget heading(String text) => Padding(
          key: ValueKey('heading_$text'),
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: HomeflixColors.textPrimary,
            ),
          ),
        );

    Widget grid(String section, List<MediaItem> items) => Wrap(
          key: ValueKey('grid_$section'),
          children: [
            for (final item in items)
              TvPosterCard(
                key: ValueKey(item.id),
                item: item,
                width: cardWidth,
                subtitle: section == 'continue'
                    ? timeLeftLabel(item)
                    : episodeCountLabel(item, _all),
                onDirection: _onResultDirection,
                onSelect: () => _openDetails(item),
              ),
          ],
        );

    Widget chips(String section, List<Widget> children) => Padding(
          key: ValueKey('chips_$section'),
          padding: const EdgeInsets.all(6),
          child: Wrap(spacing: 10, runSpacing: 10, children: children),
        );

    final library = collapseSeries(_all, continueItems: _continue);
    final List<Widget> sections;

    if (_error != null) {
      sections = [
        Padding(
          padding: const EdgeInsets.all(6),
          child: Text(
            _error!,
            style: const TextStyle(color: HomeflixColors.accent),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TvActionButton(
              label: 'Retry',
              primary: true,
              onDirection: _onResultDirection,
              onSelect: _retry,
            ),
          ),
        ),
      ];
    } else if (_loading) {
      sections = [heading('Loading your library…')];
    } else if (_query.isNotEmpty && _resultQuery.isNotEmpty) {
      final results = collapseSeries(_matches, continueItems: _continue);
      final typed = _query.toLowerCase();
      final suggestions = {
        for (final item in results)
          if (item.displayTitle.toLowerCase().contains(typed) &&
              item.displayTitle.toLowerCase() != typed)
            item.displayTitle,
      }.take(6);
      sections = [
        if (suggestions.isNotEmpty)
          chips('suggestions', [
            for (final title in suggestions)
              TvActionButton(
                key: ValueKey('search_suggestion_$title'),
                label: title.characters.length > 28
                    ? '${title.characters.take(27)}…'
                    : title,
                onDirection: _onResultDirection,
                onSelect: () {
                  // This chip is about to disappear.
                  _focusKeypad();
                  _setQuery(title);
                },
              ),
          ]),
        if (results.isEmpty) ...[
          heading('No results for “$_resultQuery”'),
          if (library.isNotEmpty) heading('Recently added'),
          grid('recent', library.take(12).toList()),
        ] else ...[
          heading('Results for “$_resultQuery”'),
          grid('results', results),
        ],
      ];
    } else {
      final watching = collapseSeries(_continue, continueItems: _continue);
      final watchingTitles = {for (final i in watching) i.displayTitle};
      final genres = groupByGenre(library);
      final filtered = genres[_genre];
      sections = [
        if (genres.isNotEmpty)
          chips('genres', [
            for (final genre in genres.keys)
              TvActionButton(
                key: ValueKey('search_genre_$genre'),
                label: genre,
                primary: genre == _genre,
                onDirection: _onResultDirection,
                onSelect: () => setState(
                  () => _genre = genre == _genre ? null : genre,
                ),
              ),
          ]),
        if (filtered != null) ...[
          heading(_genre!),
          grid('genre', filtered),
        ] else if (library.isEmpty && watching.isEmpty)
          heading('No videos yet. Add videos from HomeFlix on your phone.')
        else ...[
          if (watching.isNotEmpty) ...[
            heading('Continue watching'),
            grid('continue', watching),
          ],
          if (library.any((i) => !watchingTitles.contains(i.displayTitle))) ...[
            heading('Recently added'),
            grid(
              'recent',
              library
                  .where((i) => !watchingTitles.contains(i.displayTitle))
                  .take(12)
                  .toList(),
            ),
          ],
        ],
      ];
    }

    return DpadRegion(
      key: _resultsKey,
      horizontalEdge: DpadEdgeBehavior.stop,
      verticalEdge: DpadEdgeBehavior.stop,
      child: SingleChildScrollView(
        key: const Key('search_results'),
        clipBehavior: Clip.none,
        padding: const EdgeInsets.only(bottom: 48),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: sections,
        ),
      ),
    );
  }
}

class _Keycap extends StatelessWidget {
  const _Keycap({
    super.key,
    required this.label,
    required this.focusNode,
    required this.autofocus,
    required this.onSelect,
    required this.onFocus,
    required this.onDirection,
  });

  final String label;
  final FocusNode focusNode;
  final bool autofocus;
  final VoidCallback onSelect;
  final VoidCallback onFocus;
  final DpadDirectionCallback onDirection;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      entry: autofocus,
      semanticLabel: label,
      onSelect: onSelect,
      onDirection: onDirection,
      onFocusChange: (focused) {
        if (focused) onFocus();
      },
      builder: (context, state, _) => Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: state.focused
              ? HomeflixColors.textPrimary
              : HomeflixColors.surfaceElevated,
          borderRadius: BorderRadius.circular(4),
        ),
        child: ExcludeSemantics(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                fontSize: label.length > 1 ? 13 : 16,
                fontWeight: FontWeight.w700,
                color: state.focused
                    ? HomeflixColors.background
                    : HomeflixColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
      child: const SizedBox.shrink(),
    );
  }
}
