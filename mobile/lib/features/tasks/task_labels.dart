import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';

/// The three states a task goes through, in order.
const taskStatuses = ['todo', 'in_progress', 'done'];

String taskStatusLabel(String status) => switch (status) {
  'in_progress' => tr('In progress', 'Dikerjakan'),
  'done' => tr('Done', 'Selesai'),
  'archived' => tr('Archived', 'Diarsipkan'),
  _ => tr('Not started', 'Belum mulai'),
};

const taskPriorities = ['low', 'medium', 'high', 'urgent'];

String taskPriorityLabel(String priority) => switch (priority) {
  'low' => tr('Low', 'Rendah'),
  'high' => tr('High', 'Tinggi'),
  'urgent' => tr('Urgent', 'Mendesak'),
  _ => tr('Normal', 'Biasa'),
};

CircleFill taskStatusFill(String status) => switch (status) {
  'in_progress' => CircleFill.half,
  'done' => CircleFill.full,
  _ => CircleFill.empty,
};

String nextTaskStatus(String status) =>
    taskStatuses[(taskStatuses.indexOf(status) + 1) % taskStatuses.length];

const _courseHues = [
  JarvisHue.violet,
  JarvisHue.blue,
  JarvisHue.green,
  JarvisHue.orange,
  JarvisHue.cyan,
];

/// The same course always has the same colour.
JarvisHue courseHue(String course) {
  final sum = course.trim().toLowerCase().codeUnits.fold(
    7,
    (sum, unit) => (sum * 31 + unit) % 100003,
  );
  return _courseHues[sum % _courseHues.length];
}

/// [names] in alphabetical order. The same name in other letters is the same
/// course, and the first way of writing it stays.
List<String> distinctCourses(Iterable<String> names) {
  final courses = <String, String>{};
  for (final name in names.map((name) => name.trim())) {
    if (name.isNotEmpty) {
      courses.putIfAbsent(name.toLowerCase(), () => name);
    }
  }
  return [for (final key in courses.keys.toList()..sort()) courses[key]!];
}

/// Such as `Yesterday`, `2 days left` or `8 Jan`.
String formatDue(DateTime due, {DateTime? now}) {
  final local = due.toLocal();
  final days = daysBetween(now ?? DateTime.now(), local);
  return switch (days) {
    0 => tr('Today', 'Hari ini'),
    1 => tr('Tomorrow', 'Besok'),
    -1 => tr('Yesterday', 'Kemarin'),
    > 1 && <= 7 => tr('$days days left', '$days hari lagi'),
    < -1 && >= -7 => tr('${-days} days ago', '${-days} hari lalu'),
    _ => formatShortDay(local, now: now),
  };
}

/// Whether the deadline of an open task needs attention now.
bool isDueSoon(TaskItem task, {DateTime? now}) {
  final due = task.dueAt;
  return due != null &&
      !task.isDone &&
      task.status != 'archived' &&
      daysBetween(now ?? DateTime.now(), due.toLocal()) <= 2;
}

bool isOpen(TaskItem task) => !task.isDone && task.status != 'archived';
