import 'dart:async';

import 'package:flutter/services.dart';

typedef SharedFile = ({String? name, Uint8List bytes});

/// Receives what other Android apps hand to HomeFlix: shared `text/plain` links
/// and opened magnet links on [stream], opened `.torrent` files on [files].
/// Only used in the mobile UI tree.
class ShareIntentService {
  ShareIntentService();

  static const MethodChannel _channel =
      MethodChannel('com.harish.homeflix/share');

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final StreamController<SharedFile> _files =
      StreamController<SharedFile>.broadcast();
  bool _initialized = false;

  Stream<String> get stream => _controller.stream;
  Stream<SharedFile> get files => _files.stream;

  void _addFile(Object? raw) {
    if (raw case {'name': final String? name, 'bytes': final Uint8List bytes}) {
      _files.add((name: name, bytes: bytes));
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        final text = (call.arguments as String).trim();
        if (text.isNotEmpty) {
          _controller.add(text);
        }
      } else if (call.method == 'onSharedFile') {
        _addFile(call.arguments);
      }
    });

    try {
      final initial =
          await _channel.invokeMethod<String>('consumeInitialSharedText');
      if (initial != null && initial.trim().isNotEmpty) {
        _controller.add(initial.trim());
      }
      _addFile(
        await _channel.invokeMethod<Object?>('consumeInitialSharedFile'),
      );
    } on MissingPluginException {
      // Non-Android / widget test environment
    } on PlatformException {
      // Ignore platform channel errors safely
    }
  }

  void dispose() {
    _controller.close();
    _files.close();
  }
}
