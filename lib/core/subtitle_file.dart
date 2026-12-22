import 'dart:convert';

import 'package:flutter/services.dart';

/// A subtitle file added by the user, either saved on the Worker ([url]) or
/// just picked on this phone ([text]).
class ExternalSubtitle {
  const ExternalSubtitle({
    this.id,
    required this.label,
    this.language,
    this.url,
    this.text,
  });

  final String? id;
  final String label;
  final String? language;
  final String? url;
  final String? text;

  ExternalSubtitle withLabel(String value) => ExternalSubtitle(
        id: id,
        label: value,
        language: language,
        url: url,
        text: text,
      );

  factory ExternalSubtitle.fromJson(Map<String, dynamic> json) =>
      ExternalSubtitle(
        id: json['id'] as String?,
        label: (json['label'] as String?) ?? 'Subtitle',
        language: json['language'] as String?,
        url: json['url'] as String?,
      );
}

const _channel = MethodChannel('com.harish.homeflix/files');

const _languages = <String, String>{
  'en': 'English',
  'eng': 'English',
  'english': 'English',
  'ta': 'Tamil',
  'tam': 'Tamil',
  'tamil': 'Tamil',
  'hi': 'Hindi',
  'hin': 'Hindi',
  'hindi': 'Hindi',
  'te': 'Telugu',
  'tel': 'Telugu',
  'telugu': 'Telugu',
  'ml': 'Malayalam',
  'mal': 'Malayalam',
  'malayalam': 'Malayalam',
  'kn': 'Kannada',
  'kan': 'Kannada',
  'kannada': 'Kannada',
  'es': 'Spanish',
  'spa': 'Spanish',
  'spanish': 'Spanish',
  'fr': 'French',
  'fre': 'French',
  'french': 'French',
};

const _languageCodes = <String, String>{
  'English': 'en',
  'Tamil': 'ta',
  'Hindi': 'hi',
  'Telugu': 'te',
  'Malayalam': 'ml',
  'Kannada': 'kn',
  'Spanish': 'es',
  'French': 'fr',
};

/// Opens Android's file picker (files up to 2 MB). Returns null when
/// cancelled; throws a [FormatException] with a user-facing message.
Future<({String? name, Uint8List bytes})?> pickSmallFile() async {
  final Map<dynamic, dynamic>? raw;
  try {
    raw = await _channel.invokeMethod<Map<dynamic, dynamic>>('pickFile');
  } on PlatformException catch (e) {
    throw FormatException(e.message ?? 'Could not open that file.');
  }
  if (raw == null) return null;
  return (name: raw['name'] as String?, bytes: raw['bytes'] as Uint8List);
}

/// Like [pickSmallFile], for a subtitle file.
Future<ExternalSubtitle?> pickSubtitleFile() async {
  final file = await pickSmallFile();
  if (file == null) return null;
  return parseSubtitleFile(file.name ?? 'Subtitle.srt', file.bytes);
}

ExternalSubtitle parseSubtitleFile(String name, Uint8List bytes) {
  final text = _decode(bytes);
  if (!RegExp(r'\d{2}:\d{2}[,.]\d{1,3}\s*-->').hasMatch(text)) {
    throw const FormatException('Choose a .srt or .vtt subtitle file.');
  }
  final base = name.replaceFirst(RegExp(r'\.(srt|vtt)$', caseSensitive: false), '');
  // "Movie.2014.ta.srt" / "Movie_Tamil.srt": the language is the last word.
  final last = base.split(RegExp(r'[^A-Za-z]+')).where((w) => w.isNotEmpty);
  final language = last.length > 1 || base == last.join()
      ? _languages[last.isEmpty ? '' : last.last.toLowerCase()]
      : null;
  final label = language ?? (base.trim().isEmpty ? 'Subtitle' : base.trim());
  return ExternalSubtitle(
    label: label.length > 60 ? label.substring(0, 60) : label,
    language: _languageCodes[language],
    text: text,
  );
}

/// UTF-8 or UTF-16 when marked as such; older files fall back to Latin-1.
String _decode(Uint8List b) {
  if (b.length >= 2 &&
      ((b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF))) {
    final little = b[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2)
        little ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1],
    ]);
  }
  try {
    final text = utf8.decode(b);
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  } on FormatException {
    return latin1.decode(b);
  }
}
