import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/voice_panel');

/// The window of the voice panel, which stands over the app in front
/// (`VoicePanelActivity.kt`).
class VoicePanelDevice {
  const VoicePanelDevice();

  /// Calls [onRequest] when the voice button is pressed again.
  void listen(void Function() onRequest) =>
      _channel.setMethodCallHandler((_) async => onRequest());

  void stopListening() => _channel.setMethodCallHandler(null);

  /// Goes back to the app behind it. What was begun goes on until [finish].
  Future<void> hide() => _tell('hide');

  /// Ends the panel, unless it was asked for again since [hide].
  Future<void> finish() => _tell('finish');

  /// Opens JARVIS, with a conversation when there is one.
  Future<void> openApp(String? conversationId) =>
      _tell('openApp', conversationId);

  /// Opens what the phone allows JARVIS.
  Future<void> openSettings() => _tell('openSettings');

  /// Lets the app load again what it shows.
  Future<void> noteChange() => _tell('noteChange');

  Future<void> _tell(String method, [Object? argument]) async {
    try {
      await _channel.invokeMethod<void>(method, argument);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
