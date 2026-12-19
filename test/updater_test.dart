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
}
