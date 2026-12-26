import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';

/// Step types a routine can be built from, in the order they are offered.
List<(String, String)> get routineStepOptions => <(String, String)>[
  ('summarize_tasks', tr('Summarize Tasks', 'Ringkas tugas')),
  ('check_calendar', tr('Check Calendar', 'Periksa kalender')),
  ('summarize_unread_emails', tr('Unread Emails', 'Email belum dibaca')),
  ('finance_check', tr('Finance Check', 'Periksa keuangan')),
  ('daily_briefing', tr('Daily Briefing', 'Ringkasan hari ini')),
  ('propose_task', tr('Propose Task', 'Usulkan tugas')),
  ('propose_reminder', tr('Propose Reminder', 'Usulkan pengingat')),
];

/// Short day names; the index is the day number, 0 = Monday.
List<String> get routineDayNames => <String>[
  for (var day = 1; day <= 7; day++) weekdayShort(day),
];

String routineStepLabel(String stepType) {
  for (final (type, label) in routineStepOptions) {
    if (type == stepType) {
      return label;
    }
  }
  return stepType;
}

/// The days a schedule runs on; no stored days means every day.
Set<int> effectiveRoutineDays(List<int>? days) {
  return days == null || days.isEmpty
      ? <int>{0, 1, 2, 3, 4, 5, 6}
      : days.toSet();
}

String formatRoutineDays(List<int>? days) {
  final sorted = effectiveRoutineDays(
    days,
  ).where((day) => day >= 0 && day < routineDayNames.length).toList()..sort();
  return switch (sorted.join()) {
    '0123456' => tr('Every day', 'Setiap hari'),
    '01234' => tr('Weekdays', 'Hari kerja'),
    '56' => tr('Weekends', 'Akhir pekan'),
    _ => sorted.map((day) => routineDayNames[day]).join(', '),
  };
}

String formatRoutineSubtitle(RoutineItem routine) {
  final count = routine.steps.length;
  final steps = count == 1 ? tr('1 step', '1 langkah') : tr('$count steps', '$count langkah');
  final time = routine.scheduleTime?.trim();
  if (routine.triggerType == 'schedule' && time != null && time.isNotEmpty) {
    return '${formatRoutineDays(routine.scheduleDays)} $time · $steps';
  }
  return 'Manual · $steps';
}
