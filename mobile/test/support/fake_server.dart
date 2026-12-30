import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

String isoDay(DateTime day) =>
    '${day.year}-${'${day.month}'.padLeft(2, '0')}-'
    '${'${day.day}'.padLeft(2, '0')}';

Map<String, dynamic> taskJson(
  String id,
  String title, {
  String kind = 'task',
  String status = 'todo',
  DateTime? due,
  DateTime? completed,
  String? course,
  String? note,
  String? parent,
}) => {
  'id': id,
  'title': title,
  'kind': kind,
  'status': status,
  'priority': 'medium',
  'due_at': due?.toUtc().toIso8601String(),
  'completed_at': completed?.toUtc().toIso8601String(),
  'project_tag': course,
  'description': note,
  'parent_task_id': parent,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> habitJson(
  String id,
  String name, {
  List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
  List<DateTime> done = const [],
  String? remind,
  int current = 0,
  int best = 0,
  DateTime? start,
}) => {
  'id': id,
  'name': name,
  'icon': 'run',
  'weekdays': weekdays,
  'remind_time': remind,
  'share_with_ai': false,
  'start_date': isoDay(start ?? DateTime(2026, 12, 1)),
  'current_streak': current,
  'best_streak': best,
  'done_days': done.map(isoDay).toList(),
};

Map<String, dynamic> classJson(
  String id,
  String course,
  int weekday, {
  String start = '08:00',
  String end = '09:40',
  String? place,
  int? remind,
  DateTime? since,
  DateTime? until,
  String? semester,
  bool follows = false,
}) => {
  'id': id,
  'course': course,
  'weekday': weekday,
  'start_time': start,
  'end_time': end,
  'place': place,
  'note': null,
  'remind_minutes': remind,
  'since': since == null ? null : isoDay(since),
  'until': until == null ? null : isoDay(until),
  'semester_id': semester,
  'follows_semester': follows,
};

Map<String, dynamic> semesterJson(
  String id,
  String name,
  DateTime start,
  DateTime end, {
  int? remind,
}) => {
  'id': id,
  'name': name,
  'start_day': isoDay(start),
  'end_day': isoDay(end),
  'remind_minutes': remind,
};

Map<String, dynamic> exerciseJson(
  String id,
  String name, {
  String unit = 'reps',
  bool perSide = false,
  (int, int, int?) target = (3, 8, 12),
  List<String> muscles = const ['chest'],
  String? note,
  Map<String, dynamic>? last,
}) => {
  'id': id,
  'name': name,
  'muscles': muscles,
  'unit': unit,
  'per_side': perSide,
  'target': {'sets': target.$1, 'min': target.$2, 'max': target.$3},
  'note': note,
  'last_result': last,
};

/// [exercises] are ids, with a target of its own or null.
Map<String, dynamic> workoutJson(
  String id,
  String name, {
  List<int> weekdays = const [],
  Map<String, (int, int, int?)?> exercises = const {},
  String? remind,
}) => {
  'id': id,
  'name': name,
  'weekdays': weekdays,
  'remind_time': remind,
  'exercises': [
    for (final MapEntry(:key, :value) in exercises.entries)
      {
        'exercise_id': key,
        'target': value == null
            ? null
            : {'sets': value.$1, 'min': value.$2, 'max': value.$3},
      },
  ],
};

/// [entries] are exercises as id, name, sets and amount.
Map<String, dynamic> sessionJson(
  String id,
  String? workoutId,
  String name,
  DateTime day,
  List<(String?, String, int, int)> entries,
) => {
  'id': id,
  'workout_id': workoutId,
  'workout_name': name,
  'day': isoDay(day),
  'note': null,
  'entries': [
    for (final (exerciseId, exercise, sets, amount) in entries)
      {
        'exercise_id': exerciseId,
        'name': exercise,
        'unit': 'reps',
        'per_side': false,
        'sets': sets,
        'amount': amount,
        'note': null,
      },
  ],
};

/// A week that is seen on Saturday 26 December 2026.
Map<String, dynamic> weekJson({
  DateTime? start,
  Object? tasks = const {'done': 9, 'due_next': 2},
  Object? workouts = const {
    'done': 2,
    'planned': 3,
    'extra': 0,
    'missed': ['Pull'],
  },
  Object? habits = const {'percent': 86, 'best': 'Read'},
  Object? expenses = const {
    'currency': 'IDR',
    'total': 312000,
    'days': [24000, 38000, 15000, 55000, 0, 180000, 0],
    'top_category': {
      'category': 'food',
      'name': 'Food',
      'icon': 'restaurant',
      'color': '#F97316',
      'total': 170000,
      'count': 9,
      'share_percent': 54.5,
    },
  },
  List<Object> nextWeek = const [
    {'task_id': 'a', 'title': 'Lab report', 'day': '2026-12-29'},
    {'task_id': 'b', 'title': 'Essay on statistics', 'day': '2027-01-01'},
  ],
}) {
  final monday = start ?? DateTime(2026, 12, 21);
  return {
    'today': '2026-12-26',
    'timezone': 'Asia/Jakarta',
    'start': isoDay(monday),
    'end': isoDay(DateTime(monday.year, monday.month, monday.day + 6)),
    'tasks': tasks,
    'workouts': workouts,
    'habits': habits,
    'expenses': expenses,
    'next_week': nextWeek,
  };
}

Map<String, dynamic> emptyWeekJson({DateTime? start}) => weekJson(
  start: start,
  tasks: null,
  workouts: null,
  habits: null,
  expenses: null,
  nextWeek: const [],
);

/// Answers with [bodies] and keeps every request that changes something.
class FakeServer {
  final Map<String, Object> bodies = {};

  /// Paths, with or without a method, that answer with 503 and this message.
  final Map<String, String> failures = {};
  final List<({String call, Object? body})> changes = [];
  final List<Uri> reads = [];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    final call = '${request.method} $path';
    if (request.method != 'GET') {
      changes.add((
        call: call,
        body: request.body.isEmpty ? null : jsonDecode(request.body),
      ));
    } else {
      reads.add(request.url);
    }
    final failure = failures[call] ?? failures[path];
    final status = request.url.queryParameters['status'];
    final body = failure != null
        ? {
            'error': {'code': 'DOWN', 'message': failure, 'details': {}},
          }
        : bodies[call] ??
              bodies['$path?$status'] ??
              bodies[path] ??
              {'items': <Object>[], 'total': 0};
    return http.Response(
      jsonEncode(body),
      failure == null ? 200 : 503,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }

  JarvisApiClient client() => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    ),
    httpClient: MockClient(handle),
  );
}
