import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

class Updater {
  static const _api =
      'https://api.github.com/repos/Harish-Srinivas-07/homeflix/releases/latest';
  static bool _ran = false;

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
    List<String> supportedAbis,
  ) {
    final apks = assets.where((a) {
      final name = a['name'];
      final url = a['browser_download_url'];
      return name is String &&
          name.toLowerCase().endsWith('.apk') &&
          url is String &&
          _isTrustedGitHubUrl(url);
    }).toList();
    if (apks.isEmpty) return null;

    for (final abi in supportedAbis) {
      final lowerAbi = abi.toLowerCase();
      for (final apk in apks) {
        if ((apk['name'] as String).toLowerCase().contains(lowerAbi)) {
          return apk;
        }
      }
    }

    for (final apk in apks) {
      if (RegExp(r'universal|\ball\b', caseSensitive: false)
          .hasMatch(apk['name'] as String)) {
        return apk;
      }
    }

    return apks
            .where(
              (apk) => !RegExp(
                r'(^|[_-])(arm64-v8a|armeabi-v7a|x86_64|x86)\.apk$',
                caseSensitive: false,
              ).hasMatch(apk['name'] as String),
            )
            .firstOrNull ??
        apks.first;
  }

  static Future<List<String>> _supportedAbis() async {
    try {
      return (await DeviceInfoPlugin().androidInfo).supportedAbis;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> check(BuildContext context) async {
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
      );
      if (apk == null || !context.mounted) return;

      final notes = (json['body'] as String?)?.trim();
      final shouldUpdate = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Update available ($tag)'),
          content: (notes != null && notes.isNotEmpty)
              ? SingleChildScrollView(
                  child: Text(
                    notes.length > 400 ? '${notes.substring(0, 400)}…' : notes,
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

  static Future<void> _install(
    BuildContext context,
    String tag,
    Map<String, dynamic> apk,
  ) async {
    final nav = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final progress = ValueNotifier<double?>(null);
    final status = ValueNotifier<String>('Downloading $tag...');
    var closed = false;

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
          content: ValueListenableBuilder<String>(
            valueListenable: status,
            builder: (_, s, _) => ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, p, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s),
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: p),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final rawDigest = apk['digest'] as String?;
    final digest = rawDigest != null && rawDigest.startsWith('sha256:')
        ? rawDigest.substring('sha256:'.length).toLowerCase()
        : null;

    String? errorMsg;
    try {
      await for (final e in OtaUpdate().execute(
        apk['browser_download_url'] as String,
        destinationFilename: 'homeflix-update.apk',
        sha256checksum: digest,
      )) {
        if (e.status == OtaStatus.DOWNLOADING) {
          final pct = double.tryParse(e.value ?? '');
          if (pct != null) {
            progress.value = (pct / 100).clamp(0.0, 1.0);
            status.value = 'Downloading $tag (${pct.toStringAsFixed(0)}%)';
          }
        } else if (e.status == OtaStatus.INSTALLING) {
          close();
          break;
        } else {
          errorMsg = e.value?.isNotEmpty == true
              ? e.value
              : 'Update failed (${e.status.name}).';
          close();
          break;
        }
      }
    } catch (e) {
      errorMsg = 'Update failed: $e';
    } finally {
      close();
      progress.dispose();
      status.dispose();
    }

    if (errorMsg != null) {
      messenger?.showSnackBar(SnackBar(content: Text(errorMsg)));
    }
  }
}
