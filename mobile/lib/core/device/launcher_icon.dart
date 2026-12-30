import 'package:flutter/services.dart';

import '../background/android_host_check_stub.dart'
    if (dart.library.io) '../background/android_host_check_io.dart';

/// The icon of the app on the home screen of the phone.
abstract class LauncherIcon {
  bool get isSupported;

  /// Shows the icon called [name] once the user has left the app.
  Future<void> choose(String name);
}

class DeviceLauncherIcon implements LauncherIcon {
  const DeviceLauncherIcon();

  static const _channel = MethodChannel('jarvis/launcher_icon');

  @override
  bool get isSupported => isAndroidHost;

  @override
  Future<void> choose(String name) async {
    if (!isSupported) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('choose', name);
    } on PlatformException {
      // The icon stays as it was.
    } on MissingPluginException {
      // The same.
    }
  }
}
