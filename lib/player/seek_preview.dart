import 'package:flutter/services.dart';

/// Small pictures of the video shown while seeking. Every failure just means
/// no picture, so seeking is never affected.
class SeekPreview {
  SeekPreview(this.onChanged);

  static const _channel = MethodChannel('com.harish.homeflix/preview');
  static const _cacheLimit = 60;

  final VoidCallback onChanged;

  /// The newest picture for the current scrub, if any.
  Uint8List? picture;

  final _cache = <int, Uint8List>{};
  String? _url;
  bool _opened = false;
  bool _busy = false;
  int _generation = 0;
  int? _wanted;

  void show(String url, Duration target) {
    if (url != _url) {
      reset();
      _url = url;
    }
    final ms = (target.inMilliseconds / 10000).round() * 10000;
    final cached = _cache[ms];
    if (cached != null) {
      _wanted = null;
      picture = cached;
      onChanged();
      return;
    }
    _wanted = ms;
    _pump();
  }

  /// The scrub ended.
  void hide() {
    _wanted = null;
    picture = null;
  }

  /// Forgets the current video.
  void reset() {
    if (_url == null) return;
    _generation++;
    _url = null;
    _opened = false;
    _cache.clear();
    hide();
    _invoke('close');
  }

  Future<void> _pump() async {
    if (_busy) return;
    _busy = true;
    final generation = _generation;
    try {
      if (!_opened) {
        await _channel.invokeMethod<void>('open', {'url': _url});
        if (generation != _generation) return;
        _opened = true;
      }
      while (_wanted != null) {
        final ms = _wanted!;
        _wanted = null;
        final bytes =
            await _channel.invokeMethod<Uint8List>('frame', {'ms': ms});
        if (generation != _generation) return;
        if (bytes == null) continue;
        _cache[ms] = bytes;
        if (_cache.length > _cacheLimit) _cache.remove(_cache.keys.first);
        picture = bytes;
        onChanged();
      }
    } on MissingPluginException {
      _wanted = null;
    } on PlatformException {
      _wanted = null;
    } finally {
      _busy = false;
      // A newer video asked for a picture while the old one was loading.
      if (generation != _generation && _wanted != null) _pump();
    }
  }

  Future<void> _invoke(String method) async {
    try {
      await _channel.invokeMethod<void>(method);
    } on MissingPluginException {
      // No preview support on this device.
    } on PlatformException {
      // Best-effort cleanup.
    }
  }
}
