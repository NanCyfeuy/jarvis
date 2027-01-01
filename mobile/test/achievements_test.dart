import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/achievements.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/achievements/achievement_labels.dart';
import 'package:jarvis_mobile/features/achievements/achievements_controller.dart';
import 'package:jarvis_mobile/features/achievements/achievements_screen.dart';

import 'support/fake_server.dart';

const _path = '/achievements';

Map<String, dynamic> _badge(
  String key,
  String kind,
  double goal, {
  double progress = 0,
  String? earned,
}) => {
  'key': key,
  'kind': kind,
  'goal': goal,
  'progress': progress,
  'earned_on': earned,
};

final _badges = [
  _badge('tasks_20', 'tasks', 20, progress: 26, earned: '2026-12-12'),
  _badge('streak_7', 'habit_streak', 7, progress: 9, earned: '2026-12-20'),
  _badge('focus_50', 'focus_hours', 50, progress: 19),
  _badge('average_350', 'average', 3.5, progress: 3.41),
  _badge('goals_3', 'goals', 3),
];

Map<String, dynamic> _body({
  int points = 1240,
  int level = 7,
  int next = 1400,
  Map<String, int> week = const {'tasks': 6, 'habit_days': 5, 'workouts': 1},
  List<Map<String, dynamic>>? badges,
}) {
  const each = {
    'tasks': 15,
    'habit_days': 10,
    'workouts': 20,
    'focus_hours': 10,
    'goals': 100,
  };
  return {
    'points': points,
    'level': level,
    'next_level_points': next,
    'week_points': week.entries.fold(
      0,
      (sum, item) => sum + item.value * each[item.key]!,
    ),
    'points_by_kind': [
      for (final MapEntry(:key, :value) in each.entries)
        {
          'kind': key,
          'each': value,
          'week_count': week[key] ?? 0,
          'week_points': (week[key] ?? 0) * value,
        },
    ],
    'badges': badges ?? _badges,
  };
}

void main() {
  late FakeServer server;
  late JarvisApiClient client;
  late AchievementsController controller;

  setUp(() {
    server = FakeServer()..bodies[_path] = _body();
    client = server.client();
    controller = AchievementsController(apiClient: client);
    addTearDown(controller.dispose);
  });
  tearDown(() => appLanguage.value = AppLanguage.en);

  Finder key(String name) => find.byKey(Key(name));

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(390, 1600),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: AchievementsScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the level, the week and the badges', (tester) async {
    await show(tester);
    expect(find.text('7'), findsOneWidget);
    expect(find.text('1,240 of 1,400 points'), findsOneWidget);
    expect(find.text('160 more for level 8'), findsOneWidget);
    expect(find.text('+160 points'), findsOneWidget);
    expect(find.text('6 tasks on time'), findsOneWidget);
    expect(find.text('+90'), findsOneWidget);
    expect(find.text('1 workout'), findsOneWidget);
    expect(find.textContaining('hours of focus'), findsNothing);
    expect(find.text('2 of 5'), findsOneWidget);
    expect(find.text('31 hours left'), findsOneWidget);
    expect(find.text('Now 3.41'), findsOneWidget);

    await tester.tap(key('badge_focus_50'));
    await tester.pumpAndSettle();
    expect(find.text('Focus for 50 hours in all.'), findsOneWidget);
    expect(find.text('19 of 50 so far'), findsOneWidget);
    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    await tester.tap(key('badge_tasks_20'));
    await tester.pumpAndSettle();
    expect(find.text('Finish 20 tasks by their deadline.'), findsOneWidget);
    expect(find.textContaining('Earned: '), findsOneWidget);
  });

  testWidgets('says for what there are points while there are none', (
    tester,
  ) async {
    server.bodies[_path] = _body(
      points: 0,
      level: 1,
      next: 50,
      week: const {},
      badges: [_badge('tasks_1', 'tasks', 1)],
    );
    await show(tester);
    expect(find.text('0 of 50 points'), findsOneWidget);
    expect(find.textContaining('Points come from what you do'), findsOneWidget);
    expect(find.text('A task finished by its deadline'), findsOneWidget);
    expect(find.text('0 of 1'), findsOneWidget);
    expect(find.textContaining('+0'), findsNothing);
  });

  testWidgets('a week without points blames nobody', (tester) async {
    server.bodies[_path] = _body(week: const {});
    await show(tester);
    expect(
      find.text('No points yet this week. Your level stays.'),
      findsOneWidget,
    );
  });

  testWidgets('keeps what it knows when loading fails', (tester) async {
    server.failures[_path] = 'Server is busy';
    await show(tester);
    expect(find.text('Server is busy'), findsOneWidget);
    expect(key('achievements_level'), findsNothing);
    server.failures.clear();
    await tester.tap(key('achievements_retry'));
    await tester.pumpAndSettle();
    expect(key('achievements_level'), findsOneWidget);
    server.failures[_path] = 'Server is busy';
    await controller.load();
    await tester.pumpAndSettle();
    expect(find.text('Server is busy'), findsOneWidget);
    expect(key('achievements_level'), findsOneWidget);
  });

  testWidgets('uses the name that the assistant was given', (tester) async {
    chosenAssistantName.value = 'Bintang';
    addTearDown(() => chosenAssistantName.value = kAppName);
    server.bodies[_path] = _body(points: 0, week: const {});
    await show(tester);
    expect(find.textContaining('what you do in Bintang'), findsOneWidget);
  });

  Map<String, dynamic> goal(
    String id,
    String name, {
    String kind = 'workouts',
    int progress = 5,
    String? reached,
    bool deleted = false,
  }) => {
    'id': id,
    'name': name,
    'kind': kind,
    'target': 25,
    'progress': progress,
    'habit_id': deleted ? 'h1' : null,
    'habit_name': deleted ? 'Read' : null,
    'habit_deleted': deleted,
    'reached_on': reached,
  };

  testWidgets('own goals stand above the badges, reached ones last', (
    tester,
  ) async {
    server.bodies[_path] = {
      ..._body(),
      'goals': [
        goal('a', 'Gym', reached: '2026-01-05', progress: 25),
        goal('b', 'Books', kind: 'habit_days', deleted: true, progress: 0),
      ],
    };
    await show(tester, size: const Size(390, 2000));
    expect(find.text('Your goals'), findsOneWidget);
    expect(find.textContaining('0 of 25'), findsOneWidget);
    expect(find.textContaining('The habit was deleted'), findsOneWidget);
    expect(find.textContaining('Reached: '), findsOneWidget);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(top(key('goal_b')), lessThan(top(key('goal_a'))));
    expect(top(key('goal_add')), lessThan(top(find.text('Badges'))));
  });

  testWidgets('a goal is added with the form', (tester) async {
    await show(tester);
    await tester.tap(key('goal_add'));
    await tester.pumpAndSettle();
    await tester.tap(key('goal_save'));
    await tester.pumpAndSettle();
    expect(find.text('Give the goal a name.'), findsOneWidget);
    await tester.enterText(key('goal_name'), '25 workouts');
    await tester.enterText(key('goal_target'), '25');
    await tester.tap(key('goal_kind'));
    await tester.pumpAndSettle();
    await tester.tap(key('option_GoalKind.workouts'));
    await tester.pumpAndSettle();
    await tester.tap(key('goal_save'));
    await tester.pumpAndSettle();
    final sent = server.changes.single;
    expect(sent.call, 'POST /achievements/goals');
    expect(sent.body, containsPair('kind', 'workouts'));
    expect(sent.body, containsPair('target', 25));
    expect(sent.body, containsPair('from_beginning', false));
    expect(key('goal_save'), findsNothing);
  });

  test('a badge or a kind that is not known yet does no harm', () {
    final read = Achievements.fromJson({
      ..._body(
        badges: [
          _badge('workouts_7', 'workouts', 7),
          _badge('x', 'moon_landings', 1),
        ],
      ),
    });
    expect(read.badges.map(badgeName), ['7 workouts']);
    expect(Achievements.fromJson(const {}).badges, isEmpty);
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      server.bodies[_path] = _body(
        points: 1234567,
        level: 222,
        next: 1240000,
        week: const {'tasks': 1200, 'habit_days': 7, 'goals': 3},
        badges: [
          ..._badges,
          _badge('streak_30', 'habit_streak', 30),
          _badge('workouts_10', 'workouts', 10, earned: '2026-01-02'),
        ],
      );
      await show(tester, size: const Size(320, 640), scale: 2);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(key('badge_streak_30'));
      await tester.pumpAndSettle();
      await tester.tap(key('badge_streak_30'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(key('badge_rule'), findsOneWidget);
    });
  }
}
