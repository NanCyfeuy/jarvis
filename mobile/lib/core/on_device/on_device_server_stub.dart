import '../storage/token_storage.dart';
import 'on_device_server.dart';

OnDeviceServer createOnDeviceServer(TokenStorage storage) =>
    const _UnsupportedServer();

class _UnsupportedServer implements OnDeviceServer {
  const _UnsupportedServer();

  @override
  bool get isSupported => false;

  @override
  Future<OnDeviceAddress> start() async => throw const OnDeviceStartException(
    'JARVIS cannot run its server on this device.',
  );

  @override
  Future<void> restartApp() async {}
}
