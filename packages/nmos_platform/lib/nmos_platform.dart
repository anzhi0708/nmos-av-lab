/// Minimal native platform bridge for NMOS AV Lab.
///
/// Android: WifiManager.MulticastLock and FLAG_KEEP_SCREEN_ON.
/// Desktop: keep-screen-on is a no-op (wake lock handled by media_kit Video).
library;

import 'dart:async';

import 'package:flutter/services.dart';

class NmosPlatform {
  NmosPlatform._();

  static const MethodChannel _channel =
      MethodChannel('com.nmoslab.nmos_platform/methods');

  /// Acquires or releases the Android Wi-Fi MulticastLock. Returns true when the
  /// lock is held. On non-Android platforms this is a no-op returning false.
  static Future<bool> setMulticastLock(bool enabled) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'setMulticastLock',
        {'enabled': enabled},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Sets FLAG_KEEP_SCREEN_ON on the Android activity.
  static Future<bool> setKeepScreenOn(bool enabled) async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'setKeepScreenOn',
        {'enabled': enabled},
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Returns the Android SDK level, or 0 on other platforms.
  static Future<int> androidSdkInt() async {
    try {
      final result = await _channel.invokeMethod<int>('getAndroidSdkInt');
      return result ?? 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }
}
