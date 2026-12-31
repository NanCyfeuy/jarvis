import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _main = 'android/app/src/main';

String? _value(String tag, String name) =>
    RegExp('android:$name="([^"]*)"').firstMatch(tag)?[1];

/// The app stands once in the list of recent apps. Only a phone can show that;
/// these are the rules in the sources that it depends on.
void main() {
  final manifest = File('$_main/AndroidManifest.xml').readAsStringSync();
  final sources = {
    for (final file in Directory(
      '$_main/kotlin',
    ).listSync(recursive: true).whereType<File>())
      file.uri.pathSegments.last: file.readAsStringSync(),
  };

  test('the app takes its old entries away whenever it opens anew', () {
    final onCreate = RegExp(
      r'override fun onCreate\(.*?\n    \}',
      dotAll: true,
    ).firstMatch(sources['AppActivity.kt']!)![0]!;
    expect(onCreate, contains('AppTasks.keepOnly(this)'));
  });

  test('the helpers have tasks of their own that this leaves alone', () {
    final kept = RegExp(r'(\w+)::class\.java\.name')
        .allMatches(sources['AppTasks.kt']!)
        .map((match) => '.${match[1]}')
        .toSet();
    final helpers = {
      for (final match in RegExp(r'<activity\s[^>]*>').allMatches(manifest))
        if (_value(match[0]!, 'name') != '.AppActivity')
          _value(match[0]!, 'name'): match[0]!,
    };
    expect(helpers.keys.toSet(), kept);
    final affinities = <String?>{};
    for (final helper in helpers.values) {
      expect(_value(helper, 'excludeFromRecents'), 'true');
      expect(_value(helper, 'taskAffinity'), isNotEmpty);
      affinities.add(_value(helper, 'taskAffinity'));
    }
    expect(affinities, hasLength(helpers.length));
  });

  test('nothing asks Android for a second task', () {
    final all = [manifest, ...sources.values].join();
    expect(all, isNot(contains('FLAG_ACTIVITY_MULTIPLE_TASK')));
    expect(all, isNot(contains('FLAG_ACTIVITY_NEW_DOCUMENT')));
    expect(all, isNot(contains('documentLaunchMode')));
  });
}
