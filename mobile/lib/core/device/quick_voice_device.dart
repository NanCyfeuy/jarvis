import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/quick_voice');

enum TileAnswer {
  added,

  /// It was there before.
  present,
  declined,

  /// The user has to add it by hand.
  manual,
}

/// The buttons outside the app that open it to listen.
class QuickVoiceDevice {
  const QuickVoiceDevice();

  /// Calls [onRequest] when the user pressed such a button while the app was in
  /// front. The voice panel stands over everything else, and tells the app about
  /// a conversation that goes on here, and that it changed something. All of
  /// that also counts when it came before this call.
  void listen({
    required void Function() onRequest,
    required void Function(String conversationId) onConversation,
    required void Function() onChanged,
  }) {
    Future<void> check() async {
      if (await _ask('takeRequest')) {
        onRequest();
      }
      if (await _read('takeConversation') case final String id) {
        onConversation(id);
      }
      if (await _ask('takeChanges')) {
        onChanged();
      }
    }

    _channel.setMethodCallHandler((_) => check());
    check();
  }

  void stopListening() => _channel.setMethodCallHandler(null);

  /// Shows what the user did before opening the app.
  Future<bool> leaveApp() => _ask('leaveApp');

  /// False where the phone cannot add the button.
  Future<bool> addToHomeScreen() => _ask('addToHomeScreen');

  Future<TileAnswer> addToQuickSettings() async {
    try {
      final answer = await _channel.invokeMethod<String>('addToQuickSettings');
      return TileAnswer.values.asNameMap()[answer] ?? TileAnswer.manual;
    } on PlatformException {
      return TileAnswer.manual;
    } on MissingPluginException {
      return TileAnswer.manual;
    }
  }

  /// Whether the voice panel changed something since the last question.
  Future<bool> takeChanges() => _ask('takeChanges');

  Future<bool> _ask(String method) async => await _read(method) == true;

  Future<Object?> _read(String method) async {
    try {
      return await _channel.invokeMethod<Object?>(method);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
