import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/achievements.dart';
import '../../core/theme.dart';

({IconData icon, JarvisHue hue}) kindLook(
  AchievementKind kind,
) => switch (kind) {
  AchievementKind.tasks => (icon: LucideIcons.target, hue: JarvisHue.orange),
  AchievementKind.habitDays => (icon: LucideIcons.repeat, hue: JarvisHue.green),
  AchievementKind.habitStreak => (
    icon: LucideIcons.flame,
    hue: JarvisHue.orange,
  ),
  AchievementKind.workouts => (
    icon: LucideIcons.dumbbell,
    hue: JarvisHue.violet,
  ),
  AchievementKind.focusHours => (icon: LucideIcons.timer, hue: JarvisHue.blue),
  AchievementKind.goals => (icon: LucideIcons.piggyBank, hue: JarvisHue.green),
  AchievementKind.average => (
    icon: LucideIcons.graduationCap,
    hue: JarvisHue.cyan,
  ),
};

/// Such as `6 tasks on time`.
String countOf(AchievementKind kind, int count) {
  String number(String one, String more, String id) =>
      tr('$count ${count == 1 ? one : more}', '$count $id');
  return switch (kind) {
    AchievementKind.tasks => number(
      'task on time',
      'tasks on time',
      'tugas tepat waktu',
    ),
    AchievementKind.habitDays => number(
      'complete habit day',
      'complete habit days',
      'hari kebiasaan lengkap',
    ),
    AchievementKind.habitStreak => number(
      'day in a row',
      'days in a row',
      'hari beruntun',
    ),
    AchievementKind.workouts => number('workout', 'workouts', 'latihan'),
    AchievementKind.focusHours => number(
      'hour of focus',
      'hours of focus',
      'jam fokus',
    ),
    AchievementKind.goals => number(
      'savings goal',
      'savings goals',
      'target tabungan',
    ),
    AchievementKind.average => '',
  };
}

/// For what the points of a kind are given.
String pointRule(AchievementKind kind) => switch (kind) {
  AchievementKind.tasks => tr(
    'A task finished by its deadline',
    'Tugas selesai sebelum tenggat',
  ),
  AchievementKind.habitDays => tr(
    'A day with every habit done',
    'Sehari penuh kebiasaan lengkap',
  ),
  AchievementKind.workouts => tr('A workout', 'Satu latihan'),
  AchievementKind.focusHours => tr('An hour of focus', 'Satu jam fokus'),
  AchievementKind.goals => tr(
    'A savings goal that is reached',
    'Target tabungan tercapai',
  ),
  AchievementKind.habitStreak || AchievementKind.average => '',
};

String badgeName(AchievementBadge badge) => switch (badge.key) {
  'tasks_1' => tr('First task', 'Tugas pertama'),
  'tasks_20' => tr('On time', 'Tepat waktu'),
  'tasks_100' => tr('Reliable', 'Andal'),
  'tasks_250' => tr('Clockwork', 'Seperti jam'),
  'streak_7' => tr('Seven days', 'Tujuh hari'),
  'streak_30' => tr('Thirty days', 'Tiga puluh hari'),
  'streak_100' => tr('Hundred days', 'Seratus hari'),
  'habit_days_10' => tr('Full days', 'Hari lengkap'),
  'habit_days_50' => tr('Steady', 'Konsisten'),
  'workouts_10' => tr('In motion', 'Mulai bergerak'),
  'workouts_50' => tr('Strong', 'Makin kuat'),
  'workouts_100' => tr('Athlete', 'Atlet'),
  'goals_1' => tr('First goal', 'Target pertama'),
  'goals_3' => tr('Saver', 'Rajin menabung'),
  _ => switch (badge.kind) {
    AchievementKind.focusHours => tr(
      '${badge.goal.round()} focus hours',
      '${badge.goal.round()} jam fokus',
    ),
    AchievementKind.average => tr(
      'GPA ${_average(badge.goal)}',
      'IPK ${_average(badge.goal)}',
    ),
    _ => countOf(badge.kind, badge.goal.round()),
  },
};

String _average(double value) =>
    value.toStringAsFixed(2).replaceFirst('.', tr('.', ','));

/// What the badge is for once it is earned, or else what is missing.
String badgeNote(AchievementBadge badge) {
  final goal = badge.goal.round();
  if (badge.kind == AchievementKind.average) {
    return badge.isEarned || badge.progress == 0
        ? tr('Grades', 'Nilai')
        : tr(
            'Now ${_average(badge.progress)}',
            'Kini ${_average(badge.progress)}',
          );
  }
  if (!badge.isEarned) {
    final left = goal - badge.progress.floor();
    return switch (badge.kind) {
      AchievementKind.habitDays || AchievementKind.habitStreak => tr(
        left == 1 ? '1 day left' : '$left days left',
        '$left hari lagi',
      ),
      AchievementKind.focusHours => tr(
        left == 1 ? '1 hour left' : '$left hours left',
        '$left jam lagi',
      ),
      _ => tr('$left more', '$left lagi'),
    };
  }
  return switch (badge.kind) {
    AchievementKind.tasks => tr(
      goal == 1 ? '1 task' : '$goal tasks',
      '$goal tugas',
    ),
    AchievementKind.habitDays ||
    AchievementKind.habitStreak => tr('Habits', 'Kebiasaan'),
    AchievementKind.workouts => tr('$goal times', '$goal kali'),
    AchievementKind.focusHours => tr('Focus', 'Fokus'),
    _ => tr('Savings', 'Tabungan'),
  };
}

/// What has to be done for the badge.
String badgeRule(AchievementBadge badge) {
  final goal = badge.goal.round();
  return switch (badge.kind) {
    AchievementKind.tasks => tr(
      goal == 1
          ? 'Finish a task by its deadline.'
          : 'Finish $goal tasks by their deadline.',
      'Selesaikan $goal tugas sebelum tenggatnya.',
    ),
    AchievementKind.habitDays => tr(
      'Do every habit of the day on $goal days.',
      'Lengkapi semua kebiasaan hari itu, sebanyak $goal hari.',
    ),
    AchievementKind.habitStreak => tr(
      'Do one habit $goal times in a row, on the days on which it is due.',
      'Jalankan satu kebiasaan $goal kali beruntun, pada hari jadwalnya.',
    ),
    AchievementKind.workouts => tr(
      'Log $goal workouts.',
      'Catat $goal latihan.',
    ),
    AchievementKind.focusHours => tr(
      'Focus for $goal hours in all.',
      'Fokus selama $goal jam seluruhnya.',
    ),
    AchievementKind.goals => tr(
      goal == 1 ? 'Reach a savings goal.' : 'Reach $goal savings goals.',
      'Capai $goal target tabungan.',
    ),
    AchievementKind.average => tr(
      'Have a grade average of ${_average(badge.goal)} or more, over at least '
          '18 credits.',
      'Punya IPK ${_average(badge.goal)} atau lebih, dari minimal 18 SKS.',
    ),
  };
}

/// Such as `19 of 50`, while the badge is not earned.
String badgeProgress(AchievementBadge badge) {
  String number(double value) => badge.kind == AchievementKind.average
      ? _average(value)
      : '${value.floor()}';
  return tr(
    '${number(badge.progress)} of ${number(badge.goal)} so far',
    'Sejauh ini ${number(badge.progress)} dari ${number(badge.goal)}',
  );
}

({IconData icon, JarvisHue hue}) goalLook(GoalKind kind) => switch (kind) {
  GoalKind.tasks => kindLook(AchievementKind.tasks),
  GoalKind.habitDays => kindLook(AchievementKind.habitDays),
  GoalKind.habitStreak => kindLook(AchievementKind.habitStreak),
  GoalKind.workouts => kindLook(AchievementKind.workouts),
  GoalKind.focusHours => kindLook(AchievementKind.focusHours),
  GoalKind.journalDays => (icon: LucideIcons.bookHeart, hue: JarvisHue.orange),
};

String goalKindName(GoalKind kind) => switch (kind) {
  GoalKind.tasks => tr('Finished tasks', 'Tugas selesai'),
  GoalKind.habitDays => tr('Days of a habit', 'Hari sebuah kebiasaan'),
  GoalKind.habitStreak => tr('Streak of a habit', 'Beruntun sebuah kebiasaan'),
  GoalKind.workouts => tr('Workouts', 'Latihan'),
  GoalKind.focusHours => tr('Focus hours', 'Jam fokus'),
  GoalKind.journalDays => tr('Journal days', 'Hari berjurnal'),
};

/// What is counted and of what, such as `Days of a habit · Read`.
String goalSubject(GoalKind kind, {String? category, String? habit}) => [
  goalKindName(kind),
  if (kind.ofHabit && habit != null) habit,
  if (kind.hasCategory && category != null) category,
].join(' · ');
