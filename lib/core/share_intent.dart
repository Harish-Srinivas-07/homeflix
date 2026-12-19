import 'dart:async';

import 'package:flutter/services.dart';

/// Receives `text/plain` URLs shared from other Android apps (e.g. mobile browser)
/// via `ACTION_SEND` on [MainActivity]. Only used in the mobile UI tree.
class ShareIntentService {
  ShareIntentService();

  static const MethodChannel _channel =
      MethodChannel('com.harish.homeflix/share');

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  bool _initialized = false;

  Stream<String> get stream => _controller.stream;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        final text = (call.arguments as String).trim();
        if (text.isNotEmpty) {
          _controller.add(text);
        }
      }
    });

    try {
      final initial =
          await _channel.invokeMethod<String>('consumeInitialSharedText');
      if (initial != null && initial.trim().isNotEmpty) {
        _controller.add(initial.trim());
      }
    } on MissingPluginException {
      // Non-Android / widget test environment
    } on PlatformException {
      // Ignore platform channel errors safely
    }
  }

  void dispose() {
    _controller.close();
  }
}
