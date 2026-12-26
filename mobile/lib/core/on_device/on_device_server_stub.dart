import '../../core/l10n.dart';
import '../storage/token_storage.dart';
import 'on_device_server.dart';

OnDeviceServer createOnDeviceServer(TokenStorage storage) =>
    const _UnsupportedServer();

class _UnsupportedServer implements OnDeviceServer {
  const _UnsupportedServer();

  @override
  bool get isSupported => false;

  @override
  Future<OnDeviceAddress> start() async => throw OnDeviceStartException(
    tr('JARVIS cannot run its server on this device.', 'JARVIS tidak bisa menjalankan servernya di perangkat ini.'),
  );

  @override
  Future<void> restartApp() async {}
}
