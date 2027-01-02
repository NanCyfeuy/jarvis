import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/share');

/// What another app shared. Pictures are JPEG, already made small.
class SharedContent {
  const SharedContent({
    this.text = '',
    this.title = '',
    this.images = const [],
    this.problem,
    this.isCut = false,
  });

  factory SharedContent.fromMap(Map<Object?, Object?> map) => SharedContent(
    text: '${map['text'] ?? ''}'.trim(),
    title: '${map['title'] ?? ''}'.trim(),
    images: [
      if (map['images'] case final List<Object?> images)
        ...images.whereType<Uint8List>(),
    ],
    problem: map['problem'] as String?,
    isCut: map['dropped'] == true,
  );

  final String text;
  final String title;
  final List<Uint8List> images;

  /// Why something was left out: `type`, `size` or `empty`.
  final String? problem;

  /// There were more pictures than are taken.
  final bool isCut;

  bool get isEmpty => text.isEmpty && title.isEmpty && images.isEmpty;
}

/// What was shared and is not shown yet. It waits here while the user is not
/// signed in or the app is locked.
final wantedShare = ValueNotifier<SharedContent?>(null);

/// Moves what Android holds into [wantedShare], now and whenever more comes.
void listenForShares() {
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'arrived') {
      await takeShare();
    }
  });
  takeShare();
}

Future<void> takeShare() async {
  try {
    final map = await _channel.invokeMethod<Map<Object?, Object?>>('take');
    if (map != null) {
      wantedShare.value = SharedContent.fromMap(map);
    }
  } on MissingPluginException {
    // Not on Android.
  } on PlatformException {
    // Nothing to take.
  }
}

/// [picture] with no side over [side], or as it is when that cannot be done.
Future<Uint8List> shrinkPicture(
  Uint8List picture, {
  required int side,
  required int quality,
}) async {
  try {
    return await _channel.invokeMethod<Uint8List>('shrink', {
          'bytes': picture,
          'side': side,
          'quality': quality,
        }) ??
        picture;
  } on MissingPluginException {
    return picture;
  } on PlatformException {
    return picture;
  }
}
