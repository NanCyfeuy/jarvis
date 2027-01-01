import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/l10n.dart';

const int kMaxVisionImageBytes = 5 * 1024 * 1024;

enum VisionImageSource { camera, gallery }

class PickedVisionImage {
  const PickedVisionImage({
    required this.bytes,
    required this.mimeType,
    required this.fileName,
  });

  final Uint8List bytes;
  final String mimeType;
  final String fileName;
}

class VisionPickerException implements Exception {
  const VisionPickerException(this.message);

  final String message;

  @override
  String toString() => message;
}

String? inferVisionMimeType(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'image/png';
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'image/webp';
  }
  return null;
}

abstract class VisionImagePicker {
  Future<PickedVisionImage?> pickImage(VisionImageSource source);

  /// Up to [limit] pictures of the gallery.
  Future<List<PickedVisionImage>> pickImages({required int limit}) async => [
    ?await pickImage(VisionImageSource.gallery),
  ];
}

class DeviceVisionImagePicker extends VisionImagePicker {
  DeviceVisionImagePicker({
    ImagePicker? picker,
    this.maxSide = 1600,
    this.quality = 85,
  }) : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  /// A larger picture is made smaller, in pixels.
  final double maxSide;
  final int quality;

  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) =>
      _guard(() async {
        final file = await _picker.pickImage(
          source: source == VisionImageSource.camera
              ? ImageSource.camera
              : ImageSource.gallery,
          maxWidth: maxSide,
          maxHeight: maxSide,
          imageQuality: quality,
        );
        return file == null ? null : _read(file);
      });

  @override
  Future<List<PickedVisionImage>> pickImages({required int limit}) =>
      _guard(() async {
        final files = await _picker.pickMultiImage(
          maxWidth: maxSide,
          maxHeight: maxSide,
          imageQuality: quality,
          limit: limit,
        );
        // Older phones do not keep to the limit.
        return [for (final file in files.take(limit)) await _read(file)];
      });

  Future<PickedVisionImage> _read(XFile file) async {
    final bytes = await file.readAsBytes();
    return PickedVisionImage(
      bytes: bytes,
      mimeType:
          inferVisionMimeType(bytes) ??
          file.mimeType ??
          'application/octet-stream',
      fileName: file.name.isNotEmpty ? file.name : 'photo.jpg',
    );
  }

  Future<T> _guard<T>(Future<T> Function() pick) async {
    try {
      return await pick();
    } on MissingPluginException {
      throw VisionPickerException(
        tr('Camera and photo gallery are unavailable on this device.', 'Kamera dan galeri tidak tersedia di perangkat ini.'),
      );
    } on PlatformException catch (e) {
      final details = e.message?.trim();
      throw VisionPickerException(
        details != null && details.isNotEmpty
            ? details
            : tr('Unable to access camera or photo gallery.', 'Kamera atau galeri tidak bisa dibuka.'),
      );
    }
  }
}
