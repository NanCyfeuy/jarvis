import 'dart:convert';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import 'task_labels.dart';

enum TaskSort { due, given, course }

enum GivenRange { any, last30Days, semester, custom }

/// First day of the running semester: August to January, or February to July.
DateTime semesterStart(DateTime now) => switch (now.month) {
  1 => DateTime(now.year - 1, 8),
  >= 8 => DateTime(now.year, 8),
  _ => DateTime(now.year, 2),
};

/// Which tasks the list shows, and in which order.
class TaskFilters {
  const TaskFilters({
    this.statuses = openStatuses,
    this.courses = const <String>{},
    this.given = GivenRange.any,
    this.from,
    this.to,
    this.sort = TaskSort.due,
  });

  /// The last choice; the default when there is none that can be read.
  factory TaskFilters.decode(String? text) {
    try {
      final json = jsonDecode(text ?? '') as Map<String, dynamic>;
      Set<String> names(String key) => {
        for (final name in json[key] as List<dynamic>) '$name',
      };
      return TaskFilters(
        statuses: names('statuses').intersection(taskStatuses.toSet()),
        courses: names('courses'),
        given: GivenRange.values.byName('${json['given']}'),
        from: DateTime.tryParse('${json['from']}'),
        to: DateTime.tryParse('${json['to']}'),
        sort: TaskSort.values.byName('${json['sort']}'),
      );
    } catch (_) {
      return const TaskFilters();
    }
  }

  static const Set<String> openStatuses = {'todo', 'in_progress'};

  /// None means every status.
  final Set<String> statuses;

  /// None means every course.
  final Set<String> courses;
  final GivenRange given;

  /// First and last day of a [GivenRange.custom].
  final DateTime? from;
  final DateTime? to;
  final TaskSort sort;

  bool get showsOpenOnly =>
      statuses.length == openStatuses.length &&
      statuses.containsAll(openStatuses);

  bool get showsEveryStatus =>
      statuses.isEmpty || statuses.length == taskStatuses.length;

  String encode() => jsonEncode({
    'statuses': statuses.toList(),
    'courses': courses.toList(),
    'given': given.name,
    'from': from?.toIso8601String(),
    'to': to?.toIso8601String(),
    'sort': sort.name,
  });

  TaskFilters copyWith({
    Set<String>? statuses,
    Set<String>? courses,
    TaskSort? sort,
  }) => TaskFilters(
    statuses: statuses ?? this.statuses,
    courses: courses ?? this.courses,
    given: given,
    from: from,
    to: to,
    sort: sort ?? this.sort,
  );

  TaskFilters withGiven(GivenRange given, {DateTime? from, DateTime? to}) =>
      TaskFilters(
        statuses: statuses,
        courses: courses,
        given: given,
        from: from,
        to: to,
        sort: sort,
      );

  bool _wasGivenInRange(TaskItem task, DateTime now) {
    final today = dayOf(now);
    final (DateTime? first, DateTime? last) = switch (given) {
      GivenRange.any => (null, null),
      GivenRange.last30Days => (
        DateTime(today.year, today.month, today.day - 30),
        null,
      ),
      GivenRange.semester => (semesterStart(today), null),
      GivenRange.custom => (from, to),
    };
    if (first == null && last == null) {
      return true;
    }
    final day = task.givenOn;
    return day != null &&
        (first == null || !dayOf(day).isBefore(dayOf(first))) &&
        (last == null || !dayOf(day).isAfter(dayOf(last)));
  }

  bool matches(TaskItem task, {DateTime? now}) {
    // An archived task is one that is over.
    final status = task.status == 'archived' ? 'done' : task.status;
    return (showsEveryStatus || statuses.contains(status)) &&
        (courses.isEmpty || courses.contains(task.projectTag?.trim())) &&
        _wasGivenInRange(task, now ?? DateTime.now());
  }
}

typedef TaskGroup = ({String title, List<TaskItem> tasks});

int _byDue(TaskItem a, TaskItem b) {
  final aDue = a.dueAt;
  final bDue = b.dueAt;
  if (aDue == null || bDue == null) {
    return aDue == bDue ? 0 : (aDue == null ? 1 : -1);
  }
  return aDue.compareTo(bDue);
}

/// Puts [tasks] in order and under the headings that belong to that order.
List<TaskGroup> groupTasks(
  Iterable<TaskItem> tasks,
  TaskSort sort, {
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final groups = <String, List<TaskItem>>{};
  void add(String title, TaskItem task) =>
      groups.putIfAbsent(title, () => []).add(task);

  final byDue = tasks.toList()..sort(_byDue);
  switch (sort) {
    case TaskSort.due:
      final late = tr('Overdue', 'Terlambat');
      final week = tr('Next 7 days', '7 hari ke depan');
      final later = tr('Later', 'Nanti');
      final none = tr('No deadline', 'Tanpa tenggat');
      final over = tr('Finished', 'Selesai');
      for (final title in [late, week, later, none, over]) {
        groups[title] = [];
      }
      for (final task in byDue) {
        final due = task.dueAt?.toLocal();
        add(
          !isOpen(task)
              ? over
              : due == null
              ? none
              : due.isBefore(today)
              ? late
              : daysBetween(today, due) <= 7
              ? week
              : later,
          task,
        );
      }
    case TaskSort.given:
      final dated = tasks.where((task) => task.givenOn != null).toList()
        ..sort((a, b) => b.givenOn!.compareTo(a.givenOn!));
      for (final task in dated) {
        final day = task.givenOn!;
        add('${monthName(day.month)} ${day.year}', task);
      }
      for (final task in tasks.where((task) => task.givenOn == null)) {
        add(tr('No date', 'Tanpa tanggal'), task);
      }
    case TaskSort.course:
      String courseOf(TaskItem task) => task.projectTag?.trim() ?? '';
      final courses = byDue.map(courseOf).toSet().toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      for (final course in [
        ...courses.where((course) => course.isNotEmpty),
        '',
      ]) {
        for (final task in byDue.where((task) => courseOf(task) == course)) {
          add(
            course.isEmpty ? tr('No course', 'Tanpa mata kuliah') : course,
            task,
          );
        }
      }
  }
  return [
    for (final MapEntry(:key, :value) in groups.entries)
      if (value.isNotEmpty) (title: key, tasks: value),
  ];
}
