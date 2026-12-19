import 'package:flutter_test/flutter_test.dart';
import 'package:homeflix/core/updater.dart';

void main() {
  test('Updater.isNewer compares semver tags with optional v prefix and build', () {
    expect(Updater.isNewer('v1.0.1', '1.0.0'), true);
    expect(Updater.isNewer('V2.0.0', '1.9.9+4'), true);
    expect(Updater.isNewer('1.2', '1.1.9'), true);
    expect(Updater.isNewer('1.0.0', '1.0.0'), false);
    expect(Updater.isNewer('v1.0.0', '1.0.0+2'), false);
    expect(Updater.isNewer('0.9.9', '1.0.0'), false);
  });

  test('Updater.selectApkAsset prefers matching ABI and rejects untrusted URLs', () {
    final assets = <Map<String, dynamic>>[
      {
        'name': 'Homeflix_1.1.0_tv-arm64-v8a.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_tv-arm64-v8a.apk',
      },
      {
        'name': 'Homeflix_1.1.0_tv-armeabi-v7a.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_tv-armeabi-v7a.apk',
      },
      {
        'name': 'Homeflix_1.1.0_armeabi-v7a.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_armeabi-v7a.apk',
      },
      {
        'name': 'Homeflix_1.1.0_arm64-v8a.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_arm64-v8a.apk',
      },
      {
        'name': 'Homeflix_1.1.0_universal.apk',
        'browser_download_url':
            'https://evil.example.com/Homeflix_1.1.0_universal.apk',
      },
      {
        'name': 'checksums.txt',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/checksums.txt',
      },
    ];

    // Phone never picks tv-* even when listed first
    expect(
      Updater.selectApkAsset(assets, ['arm64-v8a', 'armeabi-v7a'], isTv: false)?['name'],
      'Homeflix_1.1.0_arm64-v8a.apk',
    );
    expect(
      Updater.selectApkAsset(assets, ['armeabi-v7a'], isTv: false)?['name'],
      'Homeflix_1.1.0_armeabi-v7a.apk',
    );
    expect(
      Updater.selectApkAsset(assets, ['x86_64'], isTv: false)?['name'],
      'Homeflix_1.1.0_armeabi-v7a.apk',
    );
    expect(
      Updater.selectApkAsset([
        {
          'name': 'Homeflix_1.1.0_tv-arm64-v8a.apk',
          'browser_download_url':
              'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_tv-arm64-v8a.apk',
        },
      ], ['arm64-v8a'], isTv: false),
      isNull,
    );

    // TV picks tv-arm64 / tv-armeabi-v7a
    expect(
      Updater.selectApkAsset(assets, ['arm64-v8a', 'armeabi-v7a'], isTv: true)?['name'],
      'Homeflix_1.1.0_tv-arm64-v8a.apk',
    );
    expect(
      Updater.selectApkAsset(assets, ['armeabi-v7a'], isTv: true)?['name'],
      'Homeflix_1.1.0_tv-armeabi-v7a.apk',
    );

    // TV with no tv-* assets falls back to universal
    expect(
      Updater.selectApkAsset([
        {
          'name': 'Homeflix_1.1.0_universal.apk',
          'browser_download_url':
              'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/Homeflix_1.1.0_universal.apk',
        },
      ], ['arm64-v8a'], isTv: true)?['name'],
      'Homeflix_1.1.0_universal.apk',
    );

    // Untrusted URL rejected for TV and phone
    expect(
      Updater.selectApkAsset([
        {
          'name': 'Homeflix_1.1.0_tv-arm64-v8a.apk',
          'browser_download_url': 'https://evil.example.com/app-tv-release.apk',
        },
      ], ['arm64-v8a'], isTv: true),
      isNull,
    );
  });

  test('Updater extracts version section from CHANGELOG.md and parses Markdown cleanly', () {
    const md = '''
# Changelog

## 1.0.4
- **Edit Metadata:** Added TMDB/IMDb bottom sheet.
- Fixed `episodeLabel` spacing.

## 1.0.3
- Unified player.
''';

    final s104 = Updater.extractChangelogSection(md, 'v1.0.4');
    expect(s104, isNotNull);
    expect(s104, contains('Edit Metadata'));
    expect(s104, isNot(contains('Unified player')));

    final s103 = Updater.extractChangelogSection(md, '1.0.3+4');
    expect(s103, '- Unified player.');
    expect(Updater.extractChangelogSection(md, '9.9.9'), isNull);

    final parsed = Updater.parseChangelogLines('''
## What's Changed
* **Player:** Smooth subtitles
- Added `CHANGELOG.md` support

**Full Changelog**: https://github.com/Harish-Srinivas-07/homeflix/compare/v1.0.2...v1.0.3
https://github.com/Harish-Srinivas-07/homeflix/compare/v1.0.2...v1.0.3
''');
    expect(parsed.length, 3);
    expect(parsed[0], (kind: 'heading', text: "What's Changed"));
    expect(parsed[1], (kind: 'bullet', text: '**Player:** Smooth subtitles'));
    expect(parsed[2], (kind: 'bullet', text: 'Added `CHANGELOG.md` support'));
  });

  test('Updater.formatDownloadProgress computes ratio and MB labels', () {
    final half = Updater.formatDownloadProgress(20 * 1024 * 1024, 40 * 1024 * 1024);
    expect(half.ratio, closeTo(0.5, 0.001));
    expect(half.detail, '50%  ·  20.0 / 40.0 MB');

    final unknown = Updater.formatDownloadProgress(5 * 1024 * 1024, 0);
    expect(unknown.ratio, isNull);
    expect(unknown.detail, '5.0 MB downloaded');
  });
}
