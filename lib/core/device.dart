import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DeviceFormFactor {
  const DeviceFormFactor({
    required this.isTv,
    required this.deviceName,
    this.hasLeanbackFeature = false,
  });

  final bool isTv;
  final String deviceName;
  final bool hasLeanbackFeature;
}

Future<DeviceFormFactor> detectDeviceFormFactor() async {
  if (kIsWeb || !Platform.isAndroid) {
    return const DeviceFormFactor(
      isTv: false,
      deviceName: 'HomeFlix Device',
      hasLeanbackFeature: false,
    );
  }

  try {
    final androidInfo = await DeviceInfoPlugin().androidInfo;
    final hasLeanback =
        androidInfo.systemFeatures.contains('android.software.leanback');
    final manufacturer = androidInfo.manufacturer.trim();
    final model = androidInfo.model.trim();
    final label = [manufacturer, model]
        .where((s) => s.isNotEmpty)
        .join(' ');

    return DeviceFormFactor(
      isTv: hasLeanback,
      deviceName: label.isEmpty ? 'Android Device' : label,
      hasLeanbackFeature: hasLeanback,
    );
  } catch (_) {
    return const DeviceFormFactor(
      isTv: false,
      deviceName: 'Android Device',
      hasLeanbackFeature: false,
    );
  }
}

final deviceFormFactorProvider = FutureProvider<DeviceFormFactor>(
  (ref) => detectDeviceFormFactor(),
);
