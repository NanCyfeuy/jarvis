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

Map<String, dynamic> eventJson(
  String id,
  String title,
  DateTime day, {
  DateTime? endDay,
  String? start,
  String? end,
  String? place,
  String? note,
  int? remind,
  String? repeat,
  int every = 1,
  DateTime? until,
  String sync = 'local',
  String? syncError,
}) => {
  'id': id,
  'title': title,
  'day': isoDay(day),
  'end_day': isoDay(endDay ?? day),
  'start_time': start,
  'end_time': end,
  'place': place,
  'note': note,
  'remind_minutes': remind,
  'repeat': repeat,
  'repeat_every': every,
  'repeat_until': until == null ? null : isoDay(until),
  'sync': sync,
  'sync_error': syncError,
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

/// [payments] are amounts, given back on [day].
Map<String, dynamic> debtJson(
  String id,
  String person,
  double amount, {
  bool isLent = true,
  String? note,
  String day = '2026-12-18',
  String? promised,
  String? bill,
  bool inWallet = false,
  List<double> payments = const [],
}) {
  final paid = payments.fold(0.0, (sum, payment) => sum + payment);
  return {
    'id': id,
    'person': person,
    'direction': isLent ? 'lent' : 'borrowed',
    'amount': amount,
    'paid': paid,
    'remaining': amount - paid,
    'currency': 'IDR',
    'note': note,
    'occurred_on': day,
    'promised_on': promised,
    'bill_id': bill,
    'transaction_id': inWallet ? 'x$id' : null,
    'payments': [
      for (final (index, payment) in payments.indexed)
        {
          'id': '${id}p$index',
          'amount': payment,
          'paid_on': day,
          'transaction_id': inWallet ? 'x$id$index' : null,
        },
    ],
    'created_at': '2026-12-18T04:00:00Z',
  };
}

Map<String, dynamic> subscriptionJson(
  String id,
  String name,
  double amount, {
  String frequency = 'monthly',
  int interval = 1,
  String? due = '2027-01-05',
  bool isActive = true,
  int? remindDays = 1,
  String? used,
  String created = '2026-10-20',
  bool needsLook = false,
  String category = 'bills',
  int payments = 0,
}) => {
  'id': id,
  'name': name,
  'payment_count': payments,
  'amount': amount,
  'currency': 'IDR',
  'wallet_id': 'w1',
  'category': category,
  'frequency': frequency,
  'interval': interval,
  'next_due_on': due,
  'is_active': isActive,
  'remind_days': remindDays,
  'last_used_on': used,
  'created_on': created,
  'needs_look': needsLook,
  'per_month': frequency == 'yearly' ? amount / 12 : amount,
};

Map<String, dynamic> walletJson(
  String id,
  String name, {
  String currency = 'IDR',
  bool isDefault = false,
}) => {
  'id': id,
  'name': name,
  'wallet_type': 'cash',
  'icon': 'cash',
  'color': '#16A34A',
  'currency': currency,
  'initial_balance': 0,
  'balance': 100000,
  'is_default': isDefault,
  'is_archived': false,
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

  /// Their addresses, with the query.
  final List<Uri> writes = [];
  final List<Uri> reads = [];

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    final call = '${request.method} $path';
    if (request.method != 'GET') {
      writes.add(request.url);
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

/// What `/focus` answers at [now]. [session] is `focus` or `break`, which ends
/// after [left] and stopped going on at [now] when it [isPaused].
Map<String, dynamic> focusJson({
  required DateTime now,
  String? session,
  Duration left = const Duration(minutes: 25),
  bool isPaused = false,
  int round = 1,
  int minutes = 25,
  String? taskId,
  String? title,
  String? course,
  (String, int, int) next = const ('focus', 1, 25),
}) => {
  'now': now.toUtc().toIso8601String(),
  'lengths': {
    'focus_minutes': 25,
    'break_minutes': 5,
    'long_break_minutes': 15,
  },
  'rounds': 4,
  'session': session == null
      ? null
      : {
          'id': 'f1',
          'kind': session,
          'state': 'running',
          'task_id': taskId,
          'title': title,
          'course': course,
          'round': round,
          'planned_minutes': session == 'break' ? 5 : 25,
          'minutes': minutes,
          'started_at': now.toUtc().toIso8601String(),
          'ends_at': now.add(left).toUtc().toIso8601String(),
          'paused_at': isPaused ? now.toUtc().toIso8601String() : null,
        },
  'next': {'kind': next.$1, 'round': next.$2, 'minutes': next.$3},
};

/// The usual scale: letter, points and lowest score.
const usualScale = <(String, double, double)>[
  ('A', 4, 85),
  ('A-', 3.75, 80),
  ('B+', 3.5, 75),
  ('B', 3, 70),
  ('B-', 2.75, 65),
  ('C', 2, 50),
  ('D', 1, 40),
  ('E', 0, 0),
];

/// One with other letters.
const otherScale = <(String, double, double)>[
  ('A', 4, 80),
  ('AB', 3.5, 75),
  ('B', 3, 65),
  ('C+', 2.5, 60),
  ('C', 2, 50),
  ('D', 1, 35),
  ('E', 0, 0),
];

List<Map<String, dynamic>> scaleJson(List<(String, double, double)> scale) => [
  for (final (letter, points, score) in scale)
    {'letter': letter, 'points': points, 'min_score': score},
];

Map<String, dynamic> gradeJson(
  String id,
  String course, {
  int credits = 3,
  String? letter,
  String? target,
  String? semester,
  List<(String, double, double?)> components = const [],
  List<(String, String, double)> needed = const [],
  double? known,
  double? finalScore,
  String? finalLetter,
}) => {
  'id': id,
  'semester_id': semester,
  'course': course,
  'credits': credits,
  'letter': letter,
  'points': [
    for (final (name, points, _) in [...usualScale, ...otherScale])
      if (name == letter) points,
  ].firstOrNull,
  'target_letter': target,
  'components': [
    for (final (name, weight, score) in components)
      {'name': name, 'weight': weight, 'score': score},
  ],
  'known_average': known,
  'needed': [
    for (final (letter, state, score) in needed)
      {'letter': letter, 'state': state, 'score': score},
  ],
  'final_score': finalScore,
  'final_letter': finalLetter,
};

/// [earlier] are the semesters without courses: number, average and credits.
Map<String, dynamic> gradesJson({
  double? average,
  int credits = 0,
  Map<String, dynamic>? target,
  List<Map<String, dynamic>> grades = const [],
  double? termAverage,
  List<(int, double, int)> earlier = const [],
  List<(String, double, double)> scale = usualScale,
  bool isRepeated = false,
}) => {
  'average': average,
  'credits': credits,
  'open_credits': 0,
  'has_repeated_courses': isRepeated,
  'scale': scaleJson(scale),
  'target': target,
  'terms': [
    if (grades.isNotEmpty)
      {
        'semester_id': 's5',
        'earlier_id': null,
        'name': 'Semester 5',
        'number': null,
        'start_day': '2026-08-01',
        'average': termAverage,
        'credits': 0,
        'grades': grades,
      },
    for (final (number, average, credits) in earlier)
      {
        'semester_id': null,
        'earlier_id': 'e$number',
        'name': null,
        'number': number,
        'start_day': null,
        'average': average,
        'credits': credits,
        'grades': <Object>[],
      },
  ],
};
