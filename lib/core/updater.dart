import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../tv/tv_widgets.dart';
import 'config.dart';
import 'theme.dart';

class Updater {
  static String get _repo => AppConfig.updateRepo.trim();
  static String get _api =>
      'https://api.github.com/repos/$_repo/releases/latest';
  static String get _changelogUrl =>
      'https://raw.githubusercontent.com/$_repo/${AppConfig.updateBranch}/CHANGELOG.md';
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

  static void _showStatus(
    BuildContext context,
    String message, {
    required bool isTv,
  }) {
    if (!context.mounted) return;
    if (isTv) {
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: HomeflixColors.surface,
          title: const Text('HomeFlix update'),
          content: Text(message),
          actions: [
            TvDialogSingleButton(
              label: 'OK',
              onSelect: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      );
      return;
    }
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  static Future<void> check(
    BuildContext context, {
    required bool isTv,
    bool manual = false,
  }) async {
    debugCheckObserver?.call(isTv);
    if (!manual && (_ran || !Platform.isAndroid || _repo.isEmpty)) return;
    if (!manual) _ran = true;

    if (manual && _repo.isEmpty) {
      _showStatus(
        context,
        'Update checks are disabled in this local build.',
        isTv: isTv,
      );
      return;
    }
    if (manual && !Platform.isAndroid) {
      _showStatus(
        context,
        'In-app APK updates are only supported on Android.',
        isTv: isTv,
      );
      return;
    }

    try {
      final res = await http
          .get(
            Uri.parse(_api),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        if (manual && context.mounted) {
          _showStatus(
            context,
            'Could not check for updates right now (HTTP ${res.statusCode}).',
            isTv: isTv,
          );
        }
        return;
      }

      final json = jsonDecode(res.body);
      if (json is! Map<String, dynamic>) return;
      final tag = (json['tag_name'] as String?) ?? '';
      if (tag.isEmpty) return;

      final info = await PackageInfo.fromPlatform();
      if (!isNewer(tag, info.version)) {
        await _deleteDownloads();
        if (manual && context.mounted) {
          _showStatus(
            context,
            "You're up to date (v${info.version}).",
            isTv: isTv,
          );
        }
        return;
      }

      final rawAssets = json['assets'];
      if (rawAssets is! List) return;
      final abis = await _supportedAbis();
      final apk = selectApkAsset(
        rawAssets.whereType<Map<String, dynamic>>().toList(),
        abis,
        isTv: isTv,
      );
      if (apk == null || !context.mounted) {
        if (manual && context.mounted) {
          _showStatus(
            context,
            'Update $tag found, but no matching APK asset was available.',
            isTv: isTv,
          );
        }
        return;
      }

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
                  'A newer version of HomeFlix ($tag) is ready to download and install.',
                ),
          actions: isTv
              ? [
                  TvDialogButtonPair(
                    secondaryLabel: 'Later',
                    primaryLabel: 'Update now',
                    primaryBrandAccent: true,
                    focusPrimaryFirst: true,
                    onSecondary: () => Navigator.of(ctx).pop(false),
                    onPrimary: () => Navigator.of(ctx).pop(true),
                  ),
                ]
              : [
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

      await install(context, tag, apk, isTv: isTv);
    } catch (e) {
      if (manual && context.mounted) {
        _showStatus(
          context,
          'Update check failed: $e',
          isTv: isTv,
        );
      }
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

  /// Removes downloaded APKs, except the file named [keep].
  static Future<void> _deleteDownloads({String? keep}) async {
    try {
      final path = await _channel.invokeMethod<String>('getUpdateDir');
      if (path == null || path.isEmpty) return;
      await for (final entry in Directory(path).list()) {
        if (entry is File && entry.uri.pathSegments.last != keep) {
          await entry.delete();
        }
      }
    } catch (_) {
      // Only frees storage; never block an update on it.
    }
  }

  /// Tells the user what to do on the Settings page that opens next.
  static Future<bool> _explainPermission(
    BuildContext context, {
    required bool isTv,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Allow HomeFlix to install updates'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: const Text(
            'On the next screen, turn on HomeFlix, then press Back. '
            'The update continues by itself. You only do this once.',
          ),
        ),
        actions: isTv
            ? [
                TvDialogButtonPair(
                  secondaryLabel: 'Later',
                  primaryLabel: 'Open settings',
                  primaryBrandAccent: true,
                  onSecondary: () => Navigator.of(ctx).pop(false),
                  onPrimary: () => Navigator.of(ctx).pop(true),
                ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Later'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Open settings'),
                ),
              ],
      ),
    );
    return ok ?? false;
  }

  /// Downloads [apk] (or reuses a finished download) and opens the installer.
  @visibleForTesting
  static Future<void> install(
    BuildContext context,
    String tag,
    Map<String, dynamic> apk, {
    required bool isTv,
  }) async {
    final nav = Navigator.of(context, rootNavigator: true);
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
          title: const Text('Updating HomeFlix'),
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
          actions: isTv
              ? [
                  TvDialogSingleButton(
                    label: 'Cancel',
                    onSelect: () {
                      cancelled = true;
                      close();
                    },
                  ),
                ]
              : [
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
    String? errorMsg;

    try {
      final updateDir = await _channel.invokeMethod<String>('getUpdateDir');
      if (updateDir == null || updateDir.isEmpty) {
        throw StateError('Update storage directory unavailable.');
      }
      final name =
          'homeflix-${tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.apk';
      final apkFile = File('$updateDir/$name');
      await _deleteDownloads(keep: name);

      Future<void> download() async {
        // A half-finished file never gets the final name.
        final part = File('${apkFile.path}.part');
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

        sink = part.openWrite();
        status.value = 'Downloading $tag...';
        final initial = formatDownloadProgress(0, total);
        progress.value = initial.ratio;
        detail.value = initial.detail;

        await for (final chunk in response.stream) {
          if (cancelled) break;
          sink!.add(chunk);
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

        await sink!.flush();
        await sink!.close();
        sink = null;

        if (cancelled) {
          await part.delete();
          return;
        }
        await part.rename(apkFile.path);
        detail.value =
            formatDownloadProgress(received, total > 0 ? total : received)
                .detail;
      }

      var reused = apiSize > 0 &&
          await apkFile.exists() &&
          await apkFile.length() == apiSize;
      if (!reused) await download();
      if (cancelled) return;

      if (await _channel.invokeMethod<bool>('needsInstallPermission') ??
          false) {
        if (!context.mounted) return;
        if (!await _explainPermission(context, isTv: isTv)) return;
      }

      while (true) {
        progress.value = null;
        status.value = 'Verifying & opening installer...';
        try {
          await _channel.invokeMethod<bool>('installApk', {
            'path': apkFile.path,
            'sha256': digest,
          });
          break;
        } on PlatformException catch (e) {
          // The saved file was damaged (and is now deleted): fetch it again.
          if (e.code != 'CHECKSUM_ERROR' || !reused) rethrow;
          reused = false;
          await download();
          if (cancelled) return;
        }
      }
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

    if (errorMsg != null && context.mounted) {
      _showStatus(context, errorMsg, isTv: isTv);
    }
  }
}
