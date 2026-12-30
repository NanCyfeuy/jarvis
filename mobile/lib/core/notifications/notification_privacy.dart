import 'package:flutter/foundation.dart';

import '../storage/token_storage.dart';

/// Whether notifications only say what kind they are. An alarm keeps the text
/// that it was set with, so the alarms are set again after a change.
final ValueNotifier<bool> hidesNotificationContents = ValueNotifier<bool>(
  false,
);

/// Every isolate that shows or plans a notification calls this first.
Future<void> loadNotificationPrivacy(TokenStorage storage) async {
  try {
    hidesNotificationContents.value = await storage.readHideNotifications();
  } catch (_) {
    // What cannot be read could be a wish to hide them.
    hidesNotificationContents.value = true;
  }
}
