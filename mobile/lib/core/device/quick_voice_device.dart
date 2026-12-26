import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/quick_voice');

/// The buttons outside the app that open it to listen.
class QuickVoiceDevice {
  const QuickVoiceDevice();

  /// Calls [onRequest] when the user pressed such a button, also when that is
  /// what started the app.
  void listen(void Function() onRequest) {
    Future<void> check() async {
      if (await _ask('takeRequest')) {
        onRequest();
      }
    }

    _channel.setMethodCallHandler((_) => check());
    check();
  }

  void stopListening() => _channel.setMethodCallHandler(null);

  /// Shows what the user did before opening the app.
  Future<bool> leaveApp() => _ask('leaveApp');

  /// Both answer false where the phone cannot add the button.
  Future<bool> addToHomeScreen() => _ask('addToHomeScreen');

  Future<bool> addToQuickSettings() => _ask('addToQuickSettings');

  Future<bool> _ask(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
