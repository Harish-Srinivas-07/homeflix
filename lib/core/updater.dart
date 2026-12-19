import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'theme.dart';

class Updater {
  static const _api =
      'https://api.github.com/repos/Harish-Srinivas-07/homeflix/releases/latest';
  static const _changelogUrl =
      'https://raw.githubusercontent.com/Harish-Srinivas-07/homeflix/master/CHANGELOG.md';
  static const _channel = MethodChannel('com.harish.homeflix/updater');
  static bool _ran = false;

  @visibleForTesting
  static void Function(bool isTv)? debugCheckObserver;

  static List<int> _parseVersion(String s) => s
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first
      .split('.')
      .map((e) => int.tryParse(e) ?? 0)
      .toList();

  @visibleForTesting
  static bool isNewer(String remote, String local) {
    final r = _parseVersion(remote);
    final l = _parseVersion(local);
    final len = r.length > l.length ? r.length : l.length;
    for (var i = 0; i < len; i++) {
      final a = i < r.length ? r[i] : 0;
      final b = i < l.length ? l[i] : 0;
      if (a != b) return a > b;
    }
    return false;
  }

  static bool _isTrustedGitHubUrl(String? rawUrl) {
    final uri = rawUrl != null ? Uri.tryParse(rawUrl) : null;
    return uri != null &&
        uri.scheme == 'https' &&
        (uri.host == 'github.com' ||
            uri.host == 'objects.githubusercontent.com');
  }

  @visibleForTesting
  static Map<String, dynamic>? selectApkAsset(
    List<Map<String, dynamic>> assets,
    List<String> supportedAbis, {
    required bool isTv,
  }) {
    final apks = assets.where((a) {
      final name = a['name'];
      final url = a['browser_download_url'];
      return name is String &&
          name.toLowerCase().endsWith('.apk') &&
          url is String &&
          _isTrustedGitHubUrl(url);
    }).toList();
    if (apks.isEmpty) return null;

    if (isTv) {
      for (final abi in supportedAbis) {
        final target = 'tv-${abi.toLowerCase()}';
        for (final apk in apks) {
          if ((apk['name'] as String).toLowerCase().contains(target)) {
            return apk;
          }
        }
      }
    }

    final candidates = apks
        .where((a) => !(a['name'] as String).toLowerCase().contains('_tv-'))
        .toList();
    if (candidates.isEmpty) return null;

    for (final abi in supportedAbis) {
      final lowerAbi = abi.toLowerCase();
      for (final apk in candidates) {
        if ((apk['name'] as String).toLowerCase().contains(lowerAbi)) {
          return apk;
        }
      }
    }

    for (final apk in candidates) {
      if (RegExp(r'universal|\ball\b', caseSensitive: false)
          .hasMatch(apk['name'] as String)) {
        return apk;
      }
    }

    return candidates
            .where(
              (apk) => !RegExp(
                r'(^|[_-])(arm64-v8a|armeabi-v7a|x86_64|x86)\.apk$',
                caseSensitive: false,
              ).hasMatch(apk['name'] as String),
            )
            .firstOrNull ??
        candidates.first;
  }

  static Future<List<String>> _supportedAbis() async {
    try {
      return (await DeviceInfoPlugin().androidInfo).supportedAbis;
    } catch (_) {
      return const [];
    }
  }

  /// Extracts the Markdown body for [tag] (e.g. `v1.0.4` or `1.0.4`) from a
  /// `CHANGELOG.md` document containing `## x.y.z` headings.
  @visibleForTesting
  static String? extractChangelogSection(String markdown, String tag) {
    final target = tag.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    if (target.isEmpty) return null;
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final headingRe = RegExp(r'^#{1,3}\s+[vV]?(\d+\.\d+(?:\.\d+)*(?:-[0-9A-Za-z.-]+)?)\b');

    int? start;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final m = headingRe.firstMatch(line);
      if (m != null) {
        if (start != null) {
          final body = lines.sublist(start, i).join('\n').trim();
          return body.isEmpty ? null : body;
        }
        if (m.group(1) == target) {
          start = i + 1;
        }
      }
    }
    if (start != null) {
      final body = lines.sublist(start).join('\n').trim();
      return body.isEmpty ? null : body;
    }
    return null;
  }

  /// Cleans raw release/changelog Markdown into structured lines, dropping
  /// GitHub's `**Full Changelog**: ...` footer and trailing compare URLs.
  @visibleForTesting
  static List<({String kind, String text})> parseChangelogLines(String raw) {
    final out = <({String kind, String text})>[];
    for (final rawLine in raw.replaceAll('\r\n', '\n').split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (RegExp(r'^\*{0,2}Full Changelog\*{0,2}\s*:', caseSensitive: false)
          .hasMatch(line)) {
        continue;
      }
      if (RegExp(r'^https?://github\.com/\S+/compare/\S+$').hasMatch(line)) {
        continue;
      }
      final heading = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(line);
      if (heading != null) {
        out.add((kind: 'heading', text: heading.group(1)!.trim()));
        continue;
      }
      final bullet = RegExp(r'^[-*+]\s+(.+)$').firstMatch(line);
      if (bullet != null) {
        out.add((kind: 'bullet', text: bullet.group(1)!.trim()));
        continue;
      }
      out.add((kind: 'text', text: line));
    }
    return out;
  }

  static List<InlineSpan> _inlineSpans(String input, TextStyle base) {
    final spans = <InlineSpan>[];
    final tokenRe = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
    var last = 0;
    for (final m in tokenRe.allMatches(input)) {
      if (m.start > last) {
        spans.add(TextSpan(text: input.substring(last, m.start), style: base));
      }
      final bold = m.group(1);
      final code = m.group(2);
      if (bold != null) {
        spans.add(
          TextSpan(
            text: bold,
            style: base.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? 14) - 1,
            ),
          ),
        );
      }
      last = m.end;
    }
    if (last < input.length) {
      spans.add(TextSpan(text: input.substring(last), style: base));
    }
    return spans;
  }

  static Widget _buildChangelogView(String raw) {
    final entries = parseChangelogLines(raw);
    if (entries.isEmpty) return const SizedBox.shrink();

    const baseStyle = TextStyle(fontSize: 13.5, height: 1.4);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < entries.length; i++)
          Padding(
            padding: EdgeInsets.only(
              top: entries[i].kind == 'heading' && i > 0 ? 10 : 0,
              bottom: 6,
            ),
            child: switch (entries[i].kind) {
              'heading' => Text(
                  entries[i].text,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              'bullet' => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1, right: 8),
                      child: Text('•', style: baseStyle),
                    ),
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: _inlineSpans(entries[i].text, baseStyle),
                        ),
                      ),
                    ),
                  ],
                ),
              _ => Text.rich(
                  TextSpan(
                    children: _inlineSpans(entries[i].text, baseStyle),
                  ),
                ),
            },
          ),
      ],
    );
  }

  static Future<String?> _fetchChangelogNotes(
    String tag,
    String? fallbackBody,
  ) async {
    try {
      final res = await http
          .get(Uri.parse(_changelogUrl))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final section = extractChangelogSection(res.body, tag);
        if (section != null && section.isNotEmpty) return section;
      }
    } catch (_) {
      // Fall back to GitHub release body below.
    }
    final clean = fallbackBody?.trim();
    return (clean != null && clean.isNotEmpty) ? clean : null;
  }

  static Future<void> check(BuildContext context, {required bool isTv}) async {
    debugCheckObserver?.call(isTv);
    if (_ran || !Platform.isAndroid) return;
    _ran = true;

    try {
      final res = await http
          .get(
            Uri.parse(_api),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;

      final json = jsonDecode(res.body);
      if (json is! Map<String, dynamic>) return;
      final tag = (json['tag_name'] as String?) ?? '';
      if (tag.isEmpty) return;

      final info = await PackageInfo.fromPlatform();
      if (!isNewer(tag, info.version)) return;

      final rawAssets = json['assets'];
      if (rawAssets is! List) return;
      final abis = await _supportedAbis();
      final apk = selectApkAsset(
        rawAssets.whereType<Map<String, dynamic>>().toList(),
        abis,
        isTv: isTv,
      );
      if (apk == null || !context.mounted) return;

      final notes = await _fetchChangelogNotes(tag, json['body'] as String?);
      if (!context.mounted) return;
      final parsedLines =
          notes != null ? parseChangelogLines(notes) : const [];
      final shouldUpdate = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Update available ($tag)'),
          content: parsedLines.isNotEmpty
              ? ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.55,
                    maxWidth: 460,
                  ),
                  child: SingleChildScrollView(
                    child: _buildChangelogView(notes!),
                  ),
                )
              : Text(
                  'A newer version of Homeflix ($tag) is ready to download and install.',
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Later'),
            ),
            ElevatedButton(
              autofocus: true,
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Update now'),
            ),
          ],
        ),
      );
      if (shouldUpdate != true || !context.mounted) return;

      await _install(context, tag, apk);
    } catch (_) {
      // Fail silently on startup update checks.
    }
  }

  /// Formats downloaded byte progress as `(ratio, label)` using `totalBytes`
  /// (with GitHub API `apk['size']` as fallback when `Content-Length` is absent).
  @visibleForTesting
  static ({double? ratio, String detail}) formatDownloadProgress(
    int received,
    int total,
  ) {
    final recMb = (received / (1024 * 1024)).toStringAsFixed(1);
    if (total > 0) {
      final ratio = (received / total).clamp(0.0, 1.0);
      final totMb = (total / (1024 * 1024)).toStringAsFixed(1);
      final pct = (ratio * 100).round();
      return (ratio: ratio, detail: '$pct%  ·  $recMb / $totMb MB');
    }
    return (ratio: null, detail: '$recMb MB downloaded');
  }

  static Future<void> _install(
    BuildContext context,
    String tag,
    Map<String, dynamic> apk,
  ) async {
    final nav = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final progress = ValueNotifier<double?>(null);
    final status = ValueNotifier<String>('Starting download for $tag...');
    final detail = ValueNotifier<String>('');
    var closed = false;
    var cancelled = false;

    void close() {
      if (!closed) {
        closed = true;
        if (nav.mounted) nav.pop();
      }
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Updating Homeflix'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 260),
            child: ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (_, s, _) => ValueListenableBuilder<String>(
                valueListenable: detail,
                builder: (_, d, _) => ValueListenableBuilder<double?>(
                  valueListenable: progress,
                  builder: (_, p, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: p,
                          minHeight: 8,
                          color: HomeflixColors.accent,
                          backgroundColor: HomeflixColors.emptyTrack,
                        ),
                      ),
                      if (d.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          d,
                          style: const TextStyle(
                            fontSize: 12,
                            color: HomeflixColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelled = true;
                close();
              },
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );

    final rawDigest = apk['digest'] as String?;
    final digest = rawDigest != null && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : null;
    final apiSize = apk['size'] is int ? apk['size'] as int : 0;

    final client = http.Client();
    IOSink? sink;
    File? apkFile;
    String? errorMsg;

    try {
      final updateDir = await _channel.invokeMethod<String>('getUpdateDir');
      if (updateDir == null || updateDir.isEmpty) {
        throw StateError('Update storage directory unavailable.');
      }
      apkFile = File('$updateDir/homeflix-update.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }

      final request = http.Request(
        'GET',
        Uri.parse(apk['browser_download_url'] as String),
      );
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw HttpException('Download failed (HTTP ${response.statusCode}).');
      }

      final headerLen = response.contentLength ?? 0;
      final total = headerLen > 0 ? headerLen : apiSize;
      var received = 0;
      var lastEmit = DateTime.fromMillisecondsSinceEpoch(0);

      sink = apkFile.openWrite();
      status.value = 'Downloading $tag...';
      final initial = formatDownloadProgress(0, total);
      progress.value = initial.ratio;
      detail.value = initial.detail;

      await for (final chunk in response.stream) {
        if (cancelled) break;
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastEmit).inMilliseconds >= 80 ||
            (total > 0 && received >= total)) {
          lastEmit = now;
          final fmt = formatDownloadProgress(received, total);
          progress.value = fmt.ratio;
          detail.value = fmt.detail;
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (cancelled) {
        if (await apkFile.exists()) await apkFile.delete();
        return;
      }

      final doneFmt = formatDownloadProgress(received, total > 0 ? total : received);
      progress.value = 1.0;
      status.value = 'Verifying & opening installer...';
      detail.value = doneFmt.detail;

      await _channel.invokeMethod<bool>('installApk', {
        'path': apkFile.path,
        'sha256': digest,
      });
      close();
    } on PlatformException catch (e) {
      errorMsg = e.message ?? 'Update failed (${e.code}).';
    } catch (e) {
      if (!cancelled) errorMsg = 'Update failed: $e';
    } finally {
      await sink?.close();
      client.close();
      close();
      progress.dispose();
      status.dispose();
      detail.dispose();
    }

    if (errorMsg != null) {
      messenger?.showSnackBar(SnackBar(content: Text(errorMsg)));
    }
  }
}
