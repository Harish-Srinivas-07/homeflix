import 'package:flutter/services.dart';

/// Android picture-in-picture, through the player channel.
class Pip {
  static const _channel = MethodChannel('com.harish.homeflix/player');

  // A new player can start before the old one is disposed; only the latest
  // may clear the shared handler.
  static Pip? _owner;
  bool _wanted = false;

  void listen(ValueChanged<bool> onChanged) {
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPipChanged') onChanged(call.arguments == true);
      return null;
    });
  }

  Future<bool> supported() async => await _invoke('pipSupported') == true;

  Future<bool> enter() async => await _invoke('enterPip') == true;

  void setWanted(bool value) {
    if (value == _wanted) return;
    _wanted = value;
    _invoke('setPipWanted', value);
  }

  void dispose() {
    if (_owner != this) return;
    setWanted(false);
    _owner = null;
    _channel.setMethodCallHandler(null);
  }

  Future<Object?> _invoke(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, argument);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
