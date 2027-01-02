import '../l10n.dart';

class HabitItem {
  const HabitItem({
    required this.id,
    required this.name,
    required this.icon,
    this.color,
    required this.weekdays,
    required this.remindTime,
    required this.sharesWithAi,
    required this.startDate,
    required this.currentStreak,
    required this.bestStreak,
    required this.doneDays,
  });

  factory HabitItem.fromJson(Map<String, dynamic> json) {
    List<dynamic> list(String key) =>
        json[key] is List ? json[key] as List : const <dynamic>[];
    return HabitItem(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      icon: (json['icon'] ?? '').toString(),
      color: json['color']?.toString(),
      weekdays: list('weekdays').whereType<int>().toList(growable: false),
      remindTime: json['remind_time']?.toString(),
      sharesWithAi: json['share_with_ai'] == true,
      startDate:
          DateTime.tryParse('${json['start_date']}') ?? dayOf(DateTime.now()),
      currentStreak: json['current_streak'] is int ? json['current_streak'] : 0,
      bestStreak: json['best_streak'] is int ? json['best_streak'] : 0,
      doneDays: {
        for (final day in list('done_days')) ?DateTime.tryParse('$day'),
      },
    );
  }

  final String id;
  final String name;
  final String icon;

  /// Name of the hue the user gave it; null for that of its symbol.
  final String? color;

  /// Days on which it is due, from [DateTime.monday] to [DateTime.sunday].
  final List<int> weekdays;

  /// Local time `HH:MM` of its reminder.
  final String? remindTime;
  final bool sharesWithAi;
  final DateTime startDate;
  final int currentStreak;
  final int bestStreak;

  /// Local dates on which it was done.
  final Set<DateTime> doneDays;

  bool isDueOn(DateTime day) => weekdays.contains(day.weekday);

  bool isDoneOn(DateTime day) => doneDays.contains(dayOf(day));

  HabitItem withDays(Set<DateTime> days, {int? current, int? best}) =>
      HabitItem(
        id: id,
        name: name,
        icon: icon,
        color: color,
        weekdays: weekdays,
        remindTime: remindTime,
        sharesWithAi: sharesWithAi,
        startDate: startDate,
        currentStreak: current ?? currentStreak,
        bestStreak: best ?? bestStreak,
        doneDays: days,
      );
}
