import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/device');

/// The IANA name of the phone's time zone, such as `Asia/Makassar`, or null
/// where the platform does not tell it.
Future<String?> readDeviceTimeZone() async {
  try {
    final name = await _channel.invokeMethod<String>('timeZone');
    return name == null || name.trim().isEmpty ? null : name.trim();
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}
