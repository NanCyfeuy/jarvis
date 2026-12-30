import 'package:flutter/services.dart';

/// A button on the home screen of the phone that opens the app.
class HomeShortcut {
  const HomeShortcut();

  static const _channel = MethodChannel('jarvis/home_shortcut');

  /// Android asks the user to confirm. False where the phone cannot add one.
  Future<bool> add(String name) async {
    try {
      return await _channel.invokeMethod<bool>('add', name) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
