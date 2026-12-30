import 'dart:convert';
import 'dart:ui';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../classes/class_labels.dart';
import '../tasks/task_labels.dart';
import '../workouts/workout_labels.dart';

/// So long the widgets are right without the app.
const int kHomeWidgetDays = 14;

/// Longest break in which the first class after it is still shown.
const int _farthestClassDays = 180;

const int _mostTodos = 30;

typedef _Lesson = ({ClassItem item, DateTime start, DateTime end});

/// What the widgets show from now on, as JSON. Every text is ready to draw. The
/// frames follow each other: the last one whose local time `from` has come is
/// the present one.
String homeWidgetSnapshot({
  required DateTime now,
  required List<ClassItem> classes,
  required TaskItem? nearestTask,
  required List<Workout> Function(DateTime day) workoutsOn,
  required List<TaskItem> todos,
  required JarvisAccent accent,
}) {
  DateTime dayAhead(int days) => DateTime(now.year, now.month, now.day + days);
  final end = dayAhead(kHomeWidgetDays);
  final lessons = <_Lesson>[];
  for (var ahead = 0; ahead < _farthestClassDays; ahead++) {
    final day = dayAhead(ahead);
    for (final entry in scheduleOf(day, const [], classes)) {
      final item = entry.lesson!;
      lessons.add((
        item: item,
        start: DateTime(day.year, day.month, day.day, 0, item.start),
        end: DateTime(day.year, day.month, day.day, 0, item.end),
      ));
    }
    if (lessons.isNotEmpty && !lessons.last.start.isBefore(end)) {
      break;
    }
  }
  final times = {
    for (var ahead = 0; ahead < kHomeWidgetDays; ahead++) dayAhead(ahead),
    for (final lesson in lessons) ...[lesson.start, lesson.end],
  }.where((time) => time.isBefore(end)).toList()..sort();

  return jsonEncode({
    'frames': [
      for (final time in times)
        _frame(
          time,
          lessons.where((lesson) => lesson.end.isAfter(time)).firstOrNull,
          nearestTask,
          workoutsOn(dayOf(time)),
        ),
      {
        'from': _wallTime(end),
        'message': tr(
          'Open $assistantName to see your day',
          'Buka $assistantName untuk melihat hari Anda',
        ),
      },
    ],
    'todos': [
      for (final todo in todos.take(_mostTodos))
        {'id': todo.id, 'title': todo.title},
    ],
    'accent': [
      for (final tokens in Brightness.values.reversed.map(accent.tokens)) ...[
        tokens.brandOnAccent.toARGB32(),
        tokens.brandAccent.toARGB32(),
      ],
    ],
    'texts': {
      'nothing': tr('Nothing to do yet', 'Belum ada yang perlu dikerjakan'),
      'next_class': tr('Next class', 'Kuliah berikutnya'),
      'no_class': tr('No classes', 'Tidak ada kuliah'),
      'todos': tr('To-do', 'To-do'),
      'no_todos': tr('No to-dos', 'Tidak ada to-do'),
      'more': tr('more', 'lagi'),
      'finish': tr('Finish', 'Selesaikan'),
      'reopen': tr('Not finished', 'Belum selesai'),
      'speak': tr('Speak', 'Bicara'),
    },
  });
}

/// What the widgets show after signing out.
String emptyHomeWidgetSnapshot() => jsonEncode({
  'frames': [
    {
      'from': '',
      'message': tr(
        'Open JARVIS to sign in',
        'Buka JARVIS untuk masuk',
      ),
    },
  ],
});

/// Such as `2026-12-26T08:00`, without a time zone: a class starts at eight
/// wherever the phone is.
String _wallTime(DateTime time) => time.toIso8601String().substring(0, 16);

Map<String, Object?> _frame(
  DateTime time,
  _Lesson? lesson,
  TaskItem? task,
  List<Workout> workouts,
) {
  final isRunning = lesson != null && !lesson.start.isAfter(time);
  final lessonTime = lesson == null
      ? ''
      : isRunning
      ? tr('Until ', 'Sampai ') + formatMinutes(lesson.item.end)
      : [
          if (dayOf(lesson.start) != dayOf(time))
            formatDay(lesson.start, now: time),
          formatMinutes(lesson.item.start),
        ].join(' ');
  final place = lesson?.item.place?.trim() ?? '';
  final due = task?.dueAt;
  return {
    'from': _wallTime(time),
    'day': formatLongDay(time),
    if (lesson != null)
      'class': {
        if (isRunning) 'heading': tr('Now', 'Sedang berlangsung'),
        'name': lesson.item.course,
        'time': lessonTime,
        'place': place,
      },
    'rows': [
      if (lesson != null)
        {
          'icon': 'class',
          'title': lesson.item.course,
          'subtitle': [lessonTime, if (place.isNotEmpty) place].join(' · '),
          'colors': _colors(courseHue(lesson.item.course)),
          'page': 'classes',
        },
      if (task != null)
        {
          'icon': 'task',
          'title': task.title,
          'subtitle': due == null
              ? tr('No deadline', 'Tanpa tenggat')
              : formatDue(due, now: time),
          'colors': _colors(JarvisHue.orange),
          'page': 'task/${task.id}',
        },
      if (workouts.isNotEmpty)
        {
          'icon': 'workout',
          'title': workouts.map((workout) => workout.name).join(', '),
          'subtitle': formatExerciseCount(
            workouts.fold(0, (sum, workout) => sum + workout.exercises.length),
          ),
          'colors': _colors(JarvisHue.violet),
          'page': 'workouts',
        },
    ],
  };
}

/// Icon and circle, first in the light and then in the dark design.
List<int> _colors(JarvisHue hue) => [
  for (final brightness in Brightness.values.reversed) ...[
    hue.foregroundIn(brightness).toARGB32(),
    hue.backgroundIn(brightness).toARGB32(),
  ],
];
