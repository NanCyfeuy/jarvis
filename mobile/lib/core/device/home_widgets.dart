import 'package:flutter/services.dart';

import '../background/android_host_check_stub.dart'
    if (dart.library.io) '../background/android_host_check_io.dart';

/// The widgets on the home screen of the phone. They draw what they got last,
/// also while the app is closed.
abstract class HomeWidgets {
  /// Calls [onTouch] when a widget was touched while the app runs.
  void listen(void Function() onTouch);

  void stopListening();

  Future<void> show(String snapshot);

  /// Like [show], but also forgets the ticks.
  Future<void> reset(String snapshot);

  /// The ids of the to-dos that were ticked on the home screen. They stay until
  /// [takeTick].
  Future<Set<String>> readTicks();

  /// Forgets a tick and takes its to-do off the home screen. False when the
  /// user took the tick back.
  Future<bool> takeTick(String taskId);

  /// The page that belongs to what the user touched, once.
  Future<String?> takePage();
}

class DeviceHomeWidgets implements HomeWidgets {
  const DeviceHomeWidgets();

  static const _channel = MethodChannel('jarvis/home_widgets');

  @override
  void listen(void Function() onTouch) {
    if (isAndroidHost) {
      _channel.setMethodCallHandler((_) async => onTouch());
    }
  }

  @override
  void stopListening() {
    if (isAndroidHost) {
      _channel.setMethodCallHandler(null);
    }
  }

  @override
  Future<void> show(String snapshot) => _ask('show', snapshot);

  @override
  Future<void> reset(String snapshot) => _ask('reset', snapshot);

  @override
  Future<Set<String>> readTicks() async => {
    ...?(await _ask<List<Object?>>('ticks'))?.cast<String>(),
  };

  @override
  Future<bool> takeTick(String taskId) async =>
      await _ask<bool>('takeTick', taskId) ?? false;

  @override
  Future<String?> takePage() => _ask('takePage');

  Future<T?> _ask<T>(String method, [String? argument]) async {
    if (!isAndroidHost) {
      return null;
    }
    try {
      return await _channel.invokeMethod<T>(method, argument);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

class InMemoryHomeWidgets implements HomeWidgets {
  String? snapshot;
  Set<String> ticks = {};
  String? page;
  void Function()? onTouch;

  @override
  void listen(void Function() onTouch) => this.onTouch = onTouch;

  @override
  void stopListening() => onTouch = null;

  @override
  Future<void> show(String snapshot) async => this.snapshot = snapshot;

  @override
  Future<void> reset(String snapshot) async {
    this.snapshot = snapshot;
    ticks = {};
  }

  @override
  Future<Set<String>> readTicks() async => {...ticks};

  @override
  Future<bool> takeTick(String taskId) async => ticks.remove(taskId);

  @override
  Future<String?> takePage() async {
    final touched = page;
    page = null;
    return touched;
  }
}
