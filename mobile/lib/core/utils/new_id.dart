import 'dart:math';

/// A random id (UUID version 4). Two requests with the same one count once.
String newId() {
  final random = Random.secure();
  final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = [
    for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// The id of what a form stores. The same content keeps its id when it is sent
/// again, so that a lost answer does not store it twice.
class RequestId {
  String? _content;
  String _id = '';

  String of(Map<String, dynamic> fields) {
    final content = '$fields';
    if (content != _content) {
      _content = content;
      _id = newId();
    }
    return _id;
  }
}
