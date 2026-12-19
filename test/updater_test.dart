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
        'name': 'app-armeabi-v7a-release.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/app-armeabi-v7a-release.apk',
      },
      {
        'name': 'app-arm64-v8a-release.apk',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/app-arm64-v8a-release.apk',
      },
      {
        'name': 'app-universal-release.apk',
        'browser_download_url':
            'https://evil.example.com/app-universal-release.apk',
      },
      {
        'name': 'checksums.txt',
        'browser_download_url':
            'https://github.com/Harish-Srinivas-07/homeflix/releases/download/v1.1.0/checksums.txt',
      },
    ];

    expect(
      Updater.selectApkAsset(assets, ['arm64-v8a', 'armeabi-v7a'])?['name'],
      'app-arm64-v8a-release.apk',
    );
    expect(
      Updater.selectApkAsset(assets, ['armeabi-v7a'])?['name'],
      'app-armeabi-v7a-release.apk',
    );
    expect(
      Updater.selectApkAsset(assets, ['x86_64'])?['name'],
      'app-armeabi-v7a-release.apk',
    );
    expect(
      Updater.selectApkAsset([
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://evil.example.com/app-release.apk',
        },
      ], ['arm64-v8a']),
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
