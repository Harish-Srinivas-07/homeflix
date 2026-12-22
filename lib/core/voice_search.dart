import 'package:flutter/services.dart';

/// Android's speech recognition. See `VoiceSearch.kt`.
class VoiceSearch {
  const VoiceSearch._();

  static const _channel = MethodChannel('com.harish.homeflix/voice');

  /// False on devices without any speech recognition, where the microphone
  /// button stays hidden.
  static Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Listens once. Returns null when nothing was said or it was cancelled;
  /// throws a [FormatException] with a message for the user.
  static Future<String?> listen() async {
    try {
      final text = await _channel.invokeMethod<String>('listen');
      return (text == null || text.trim().isEmpty) ? null : text.trim();
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? 'Voice search did not work.');
    }
  }

  static Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // Nothing to stop.
    }
  }
}
