import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `AlarmGuard.kt` reads what flutter_local_notifications stores. A new version
/// of the plugin that names it in another way would switch the guard off
/// without an error, so these names are compared with the plugin's own source.
void main() {
  const main = 'android/app/src/main';
  final guard = File(
    '$main/kotlin/io/github/nancyfeuy/jarvis/AlarmGuard.kt',
  ).readAsStringSync();
  final config =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final package = (config['packages'] as List<dynamic>)
      .cast<Map<String, dynamic>>()
      .singleWhere((item) => item['name'] == 'flutter_local_notifications');
  final root = package['rootUri'] as String;
  final java =
      '${Uri.parse(root.endsWith('/') ? root : '$root/').toFilePath()}'
      'android/src/main/java/com/dexterous/flutterlocalnotifications';

  test('the guard reads the list that the plugin writes', () {
    final plugin = File(
      '$java/FlutterLocalNotificationsPlugin.java',
    ).readAsStringSync();
    expect(
      plugin,
      contains('SCHEDULED_NOTIFICATIONS = "scheduled_notifications"'),
    );
    expect(guard, contains('PLUGIN_LIST = "scheduled_notifications"'));
    expect(plugin, contains('NOTIFICATION_DETAILS = "notificationDetails"'));
    expect(guard, contains('PLUGIN_EXTRA = "notificationDetails"'));

    final details = File(
      '$java/models/NotificationDetails.java',
    ).readAsStringSync();
    for (final field in ['scheduledDateTime', 'timeZoneName']) {
      expect(details, contains('public String $field;'));
      expect(guard, contains('getString("$field")'));
    }
    expect(details, contains('public String channelId = '));
    expect(guard, contains('getString("channelId")'));
  });

  test('the guard starts with the app and gets its alarm', () {
    final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:name=".JarvisApplication"'));
    expect(manifest, contains('android:name=".AlarmGuardReceiver"'));
  });
}
