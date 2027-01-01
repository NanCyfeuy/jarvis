import '../l10n.dart';

/// Whether Google Calendar has a copy of an event.
enum EventSync { local, waiting, synced, refused }

/// An activity that JARVIS keeps.
class EventItem {
  const EventItem({
    required this.id,
    required this.title,
    required this.day,
    required this.endDay,
    this.start,
    this.end,
    this.place,
    this.note,
    this.remindMinutes,
    this.repeat,
    this.repeatEvery = 1,
    this.repeatUntil,
    this.sync = EventSync.local,
    this.syncError,
  });

  factory EventItem.fromJson(Map<String, dynamic> json) {
    final day = DateTime.tryParse('${json['day']}') ?? DateTime(1970);
    int? number(Object? value) => value is int ? value : null;
    return EventItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      day: day,
      endDay: DateTime.tryParse('${json['end_day']}') ?? day,
      start: _minutes(json['start_time']),
      end: _minutes(json['end_time']),
      place: json['place']?.toString(),
      note: json['note']?.toString(),
      remindMinutes: number(json['remind_minutes']),
      repeat: json['repeat']?.toString(),
      repeatEvery: number(json['repeat_every']) ?? 1,
      repeatUntil: DateTime.tryParse('${json['repeat_until']}'),
      sync: EventSync.values.asNameMap()['${json['sync']}'] ?? EventSync.local,
      syncError: json['sync_error']?.toString(),
    );
  }

  static int? _minutes(Object? time) {
    final parts = '$time'.split(':').map(int.tryParse).toList();
    return parts.length == 2 && !parts.contains(null)
        ? parts[0]! * 60 + parts[1]!
        : null;
  }

  final String id;
  final String title;

  /// The first and the last local day, of the first time if it repeats.
  final DateTime day;
  final DateTime endDay;

  /// Minutes of the day. Null when it lasts all day.
  final int? start;
  final int? end;
  final String? place;
  final String? note;
  final int? remindMinutes;

  /// `daily`, `weekly` or `monthly`.
  final String? repeat;
  final int repeatEvery;
  final DateTime? repeatUntil;
  final EventSync sync;
  final String? syncError;

  bool get isAllDay => start == null;
}

/// Such as `every 2 weeks`. A year is stored as twelve months.
String eventRepeatLabel(String? repeat, int every) => switch (repeat) {
  null => tr('Once', 'Sekali'),
  'monthly' when every % 12 == 0 => everyPeriod('yearly', every ~/ 12),
  _ => everyPeriod(repeat, every),
};
