import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_titles.dart';
import 'package:jarvis_mobile/features/health/health_controller.dart';
import 'package:jarvis_mobile/features/health/health_labels.dart';
import 'package:jarvis_mobile/features/health/health_screen.dart';

import 'support/fake_server.dart';

final _today = DateTime(2028, 2, 29, 9);

Map<String, dynamic> _log({
  List<Object> sleep = const [],
  int glasses = 0,
  int goal = 8,
  List<Object> weights = const [],
  Object? change,
  double? target,
}) => {
  'today': '2028-02-29',
  'sleep': sleep,
  'water': {'day': '2028-02-29', 'glasses': glasses, 'goal': goal},
  'weights': weights,
  'weight_change': change,
  'weight_target': target,
};

Map<String, dynamic> _night(
  String day,
  String start,
  String end,
  int minutes,
) => {'day': day, 'start': start, 'end': end, 'minutes': minutes};

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    server.bodies['/health-log'] = _log();
  });
  tearDown(() => appLanguage.value = AppLanguage.en);

  Future<HealthController> pump(
    WidgetTester tester, {
    JarvisApiClient? client,
    Size size = const Size(390, 1500),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = HealthController(
      apiClient: client ?? server.client(),
      clock: () => _today,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: HealthScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Finder key(String name) => find.byKey(Key(name));

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  test('says lengths, weights and changes in neutral words', () {
    expect(formatLength(400), '6 h 40 m');
    expect(formatLength(420), '7 h');
    expect(formatLength(5), '5 m');
    expect(formatKg(64.2), '64.2');
    expect(formatKg(100), '100');
    expect(parseKg('64,25'), 64.25);
    for (final text in ['', 'x', '19.9', '500.1', '1.2.3']) {
      expect(parseKg(text), isNull, reason: text);
    }
    expect(
      minutesBetween(
        const TimeOfDay(hour: 23, minute: 40),
        const TimeOfDay(hour: 6, minute: 20),
      ),
      400,
    );
    final day = DateTime(2028, 1, 31);
    expect(
      describeChange((day: day, kg: -1.1), _today),
      'Down 1.1 kg since 31 Jan',
    );
    expect(describeChange((day: day, kg: 0), _today), 'The same as on 31 Jan');
    appLanguage.value = AppLanguage.id;
    expect(formatLength(400), '6 j 40 m');
    expect(formatKg(64.2), '64,2');
    expect(
      describeChange((day: day, kg: 0.5), _today),
      'Naik 0,5 kg sejak 31 Jan',
    );
    expect(featureActionTitle('log_water', {'glasses': 2}), '2 gelas air');
    expect(featureActionTitle('log_weight', {'kg': 64.5}), 'Berat 64,5 kg');
    expect(
      featureActionTitle('log_sleep', {'start': '23:00', 'end': '06:00'}),
      'Tidur 23.00 – 06.00',
    );
  });

  testWidgets('each part is empty by itself', (tester) async {
    await pump(tester);
    expect(find.textContaining('when you fell asleep'), findsOneWidget);
    expect(find.text('0 of 8 glasses'), findsOneWidget);
    expect(find.textContaining('want to follow it'), findsOneWidget);
    // The app proposes no weight to aim for.
    expect(find.textContaining('Target'), findsNothing);
    await tap(tester, 'health_weight');
    expect(find.text('None'), findsOneWidget);
    expect(find.text('Nothing written down yet.'), findsOneWidget);
  });

  testWidgets('shows the night, the month and the target of the user', (
    tester,
  ) async {
    server.bodies['/health-log'] = _log(
      sleep: [
        _night('2028-02-29', '23:40', '06:20', 400),
        _night('2028-02-27', '22:00', '06:00', 480),
      ],
      glasses: 5,
      weights: [
        {'day': '2028-02-29', 'kg': 64.2},
        {'day': '2028-01-30', 'kg': 65.3},
      ],
      change: {'since': '2028-01-30', 'kg': -1.1},
      target: 62,
    );
    await pump(tester);
    expect(find.text('6 h 40 m'), findsOneWidget);
    expect(find.textContaining(RegExp('40.*–.*20')), findsOneWidget);
    expect(key('health_add_sleep'), findsNothing);
    expect(find.text('5 of 8 glasses'), findsOneWidget);
    expect(find.text('64.2 kg'), findsOneWidget);
    expect(find.text('Down 1.1 kg since 30 Jan'), findsOneWidget);
    expect(find.text('Target 62 kg'), findsOneWidget);
  });

  testWidgets('every quick touch on water counts', (tester) async {
    var glasses = 0;
    final server = MockClient((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (request.method == 'POST') {
        glasses += (jsonDecode(request.body) as Map)['change'] as int;
      }
      return http.Response(
        jsonEncode(
          request.method == 'POST' ? <String, int>{} : _log(glasses: glasses),
        ),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    Future<void> answers() async {
      for (var step = 0; step < 12; step++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await pump(
      tester,
      client: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://localhost:8000',
          initialAccessToken: 'a',
          initialRefreshToken: 'r',
        ),
        httpClient: server,
      ),
    );
    await answers();
    for (var touch = 0; touch < 3; touch++) {
      await tester.tap(key('health_add_water'));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.tap(key('health_less_water'));
    await tester.pump();
    // Shown before the server has answered.
    expect(find.text('2 of 8 glasses'), findsOneWidget);
    await answers();
    expect(glasses, 2);
    expect(find.text('2 of 8 glasses'), findsOneWidget);
  });

  testWidgets('a glass that was not stored goes away with a word', (
    tester,
  ) async {
    await pump(tester);
    server.failures['POST /health-log/water'] = 'Down';
    await tap(tester, 'health_add_water');
    expect(find.text('0 of 8 glasses'), findsOneWidget);
    expect(find.text('Down'), findsOneWidget);
    // Nothing is below zero.
    expect(
      tester.widget<IconButton>(key('health_less_water')).onPressed,
      isNull,
    );
    await tap(tester, 'health_water');
    await tap(tester, 'option_6');
    expect(server.changes.last.call, 'PATCH /health-log/settings');
    expect(server.changes.last.body, {'water_goal': 6});
  });

  testWidgets('writes down a night and deletes it', (tester) async {
    await pump(tester);
    await tap(tester, 'health_add_sleep');
    expect(find.text('8 h'), findsOneWidget);
    server.bodies['/health-log'] = _log(
      sleep: [_night('2028-02-28', '23:40', '06:20', 400)],
    );
    await tap(tester, 'health_save');
    expect(server.changes.single.call, 'PUT /health-log/sleep/2028-02-29');
    expect(server.changes.single.body, {'start': '22:00', 'end': '06:00'});
    expect(key('health_save'), findsNothing);

    await tap(tester, 'health_sleep');
    await tap(tester, 'health_add');
    // A new night starts like the last one that is known.
    await tap(tester, 'health_save');
    expect(server.changes.last.body, {'start': '23:40', 'end': '06:20'});
    await tap(tester, 'sleep_2028-02-28');
    await tap(tester, 'health_delete');
    expect(find.text('Delete night?'), findsOneWidget);
    await tap(tester, 'confirm_delete_cancel');
    expect(server.changes.last.call, startsWith('PUT'));
    await tap(tester, 'health_delete');
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.last.call, 'DELETE /health-log/sleep/2028-02-28');
  });

  testWidgets('a weight and a target need a number that can be', (
    tester,
  ) async {
    await pump(tester);
    await tap(tester, 'health_add_weight');
    await tap(tester, 'health_save');
    expect(find.textContaining('from 20 to 500'), findsOneWidget);
    await tester.enterText(key('health_kg'), '64,2');
    server.failures['PUT /health-log/weight/2028-02-29'] = 'Down';
    await tap(tester, 'health_save');
    expect(find.text('Down'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'health_save');
    expect(server.changes.last.body, {'kg': 64.2});
    expect(key('health_kg'), findsNothing);

    await tap(tester, 'health_weight');
    await tap(tester, 'health_target');
    await tap(tester, 'health_save');
    expect(server.changes.last.body, {'weight_target': null});
  });

  testWidgets('says when the server is away, and fits large text', (
    tester,
  ) async {
    server.failures['/health-log'] = 'Down';
    await pump(tester, size: const Size(320, 640), scale: 2);
    expect(find.text('Down'), findsOneWidget);
    server.failures.clear();
    server.bodies['/health-log'] = _log(
      sleep: [_night('2028-02-28', '23:40', '06:20', 400)],
      glasses: 14,
      goal: 20,
      weights: [
        {'day': '2028-02-28', 'kg': 164.25},
        {'day': '2028-01-30', 'kg': 165.35},
      ],
    );
    await tap(tester, 'health_retry');
    expect(find.text('14 of 20 glasses'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
