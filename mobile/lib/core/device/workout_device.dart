import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/device');

Future<void> _call(String method, Object? arguments) async {
  try {
    await _channel.invokeMethod<void>(method, arguments);
  } on MissingPluginException {
    // Only Android has this.
  } on PlatformException {
    // A training goes on without it.
  }
}

/// Keeps the screen on while a hold is timed.
Future<void> keepScreenOn(bool isKept) => _call('keepScreenOn', isKept);

/// Vibrates, and plays [sound]: `default`, the name of a sound of the app, or
/// the address of one of the phone.
Future<void> signalTimer({required bool vibrates, String? sound}) =>
    _call('timerSignal', {'vibrate': vibrates, 'sound': sound});
