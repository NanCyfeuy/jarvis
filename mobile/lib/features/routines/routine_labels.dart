import '../../core/models/domain_models.dart';

/// Step types a routine can be built from, in the order they are offered.
const List<(String, String)> routineStepOptions = <(String, String)>[
  ('summarize_tasks', 'Summarize Tasks'),
  ('check_calendar', 'Check Calendar'),
  ('summarize_unread_emails', 'Unread Emails'),
  ('finance_check', 'Finance Check'),
  ('daily_briefing', 'Daily Briefing'),
  ('propose_task', 'Propose Task'),
  ('propose_reminder', 'Propose Reminder'),
];

/// Short day names; the index is the day number, 0 = Monday.
const List<String> routineDayNames = <String>[
  'Mon',
  'Tue',
  'Wed',
  'Thu',
  'Fri',
  'Sat',
  'Sun',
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
    '0123456' => 'Every day',
    '01234' => 'Weekdays',
    '56' => 'Weekends',
    _ => sorted.map((day) => routineDayNames[day]).join(', '),
  };
}

String formatRoutineSubtitle(RoutineItem routine) {
  final count = routine.steps.length;
  final steps = count == 1 ? '1 step' : '$count steps';
  final time = routine.scheduleTime?.trim();
  if (routine.triggerType == 'schedule' && time != null && time.isNotEmpty) {
    return '${formatRoutineDays(routine.scheduleDays)} $time · $steps';
  }
  return 'Manual · $steps';
}
