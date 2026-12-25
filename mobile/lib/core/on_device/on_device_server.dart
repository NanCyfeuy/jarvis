import '../storage/token_storage.dart';
import 'on_device_server_stub.dart'
    if (dart.library.io) 'on_device_server_io.dart'
    as platform;

/// Where the server inside the app listens, and the key each request must carry.
class OnDeviceAddress {
  const OnDeviceAddress({required this.url, required this.appKey});

  final String url;
  final String appKey;
}

/// The server inside the app did not start.
class OnDeviceStartException implements Exception {
  const OnDeviceStartException(this.message, {this.details = ''});

  /// Shown to the user.
  final String message;

  /// For a bug report. Holds no user data and no keys.
  final String details;

  @override
  String toString() => message;
}

/// Runs the JARVIS server inside the app, so that the data stays on the phone.
abstract class OnDeviceServer {
  /// Whether this build and phone can run it.
  bool get isSupported;

  /// Starts the server, or finds the one that already runs in this process.
  /// Throws [OnDeviceStartException].
  Future<OnDeviceAddress> start();

  /// Ends the app and opens it again. Python can only start once per process.
  Future<void> restartApp();
}

OnDeviceServer createOnDeviceServer(TokenStorage storage) =>
    platform.createOnDeviceServer(storage);
