import 'dart:convert';

import 'package:flutter/foundation.dart';

/// How the running training is laid out. The names are stored.
enum TrainingLayout { list, full, card, classic }

/// The rests that can be chosen, in seconds. 0 is none.
const restChoices = [0, 30, 45, 60, 90, 120, 180, 300];
const maxRestSeconds = 900;

/// What the user chose for the running training on this phone.
@immutable
class TimerSettings {
  const TimerSettings({
    this.layout = TrainingLayout.card,
    this.restSeconds = 90,
    this.startsRest = true,
    this.vibrates = true,
    this.sounds = true,
    this.countsDown = true,
    this.goesOn = false,
  });

  /// What cannot be understood has the default.
  factory TimerSettings.read(String? text) {
    Object? json;
    try {
      json = jsonDecode(text ?? '{}');
    } on FormatException {
      // As if nothing had been chosen.
    }
    final map = json is Map ? json : const {};
    const usual = TimerSettings();
    bool flag(String name, bool fallback) {
      final value = map[name];
      return value is bool ? value : fallback;
    }

    final rest = map['rest'];
    return TimerSettings(
      layout: TrainingLayout.values.asNameMap()[map['layout']] ?? usual.layout,
      restSeconds: rest is int && rest >= 0 && rest <= maxRestSeconds
          ? rest
          : usual.restSeconds,
      startsRest: flag('auto', usual.startsRest),
      vibrates: flag('vibrate', usual.vibrates),
      sounds: flag('sound', usual.sounds),
      countsDown: flag('countdown', usual.countsDown),
      goesOn: flag('go_on', usual.goesOn),
    );
  }

  final TrainingLayout layout;
  final int restSeconds;

  /// Whether a rest starts as soon as a set is marked.
  final bool startsRest;
  final bool vibrates;
  final bool sounds;

  /// Whether a hold starts after 3-2-1.
  final bool countsDown;

  /// Whether a hold is counted past its target.
  final bool goesOn;

  TimerSettings copyWith({
    TrainingLayout? layout,
    int? restSeconds,
    bool? startsRest,
    bool? vibrates,
    bool? sounds,
    bool? countsDown,
    bool? goesOn,
  }) => TimerSettings(
    layout: layout ?? this.layout,
    restSeconds: restSeconds ?? this.restSeconds,
    startsRest: startsRest ?? this.startsRest,
    vibrates: vibrates ?? this.vibrates,
    sounds: sounds ?? this.sounds,
    countsDown: countsDown ?? this.countsDown,
    goesOn: goesOn ?? this.goesOn,
  );

  String encode() => jsonEncode({
    'layout': layout.name,
    'rest': restSeconds,
    'auto': startsRest,
    'vibrate': vibrates,
    'sound': sounds,
    'countdown': countsDown,
    'go_on': goesOn,
  });

  @override
  bool operator ==(Object other) =>
      other is TimerSettings && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}

final ValueNotifier<TimerSettings> timerSettings = ValueNotifier<TimerSettings>(
  const TimerSettings(),
);

/// Tells the running timer to end, as the data it belongs to goes away.
final ValueNotifier<int> timerStops = ValueNotifier<int>(0);

/// Also takes the timer out of the stored drafts.
String? withoutTimers(String? drafts) {
  Object? json;
  try {
    json = jsonDecode(drafts ?? 'null');
  } on FormatException {
    return drafts;
  }
  if (json is! Map) {
    return drafts;
  }
  for (final draft in json.values.whereType<Map>()) {
    draft.remove('timer');
  }
  return jsonEncode(json);
}

/// Such as `1:30`.
String formatTimer(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

DateTime? _time(Object? value) => value is int
    ? DateTime.fromMillisecondsSinceEpoch(value)
    : null;

/// The one timer of a training, by wall-clock times so that it holds while the
/// app sleeps or is closed. [row] and [set] tell which set it belongs to.
sealed class SetTimer {
  SetTimer({required this.row, required this.set});

  final String row;
  int set;

  Map<String, dynamic> toJson();

  static SetTimer? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final row = json['row'];
    final set = json['set'];
    if (row is! String || set is! int) {
      return null;
    }
    int number(String name) {
      final value = json[name];
      return value is int ? value : 0;
    }

    return switch (json['kind']) {
      'rest' => RestTimer(
        row: row,
        set: set,
        endsAt: _time(json['ends_at']),
        total: Duration(milliseconds: number('total')),
        isOver: json['over'] == true,
      ),
      'hold' => HoldTimer(
        row: row,
        set: set,
        startsAt: _time(json['starts_at']),
        before: Duration(milliseconds: number('before')),
        side: number('side'),
        leftSeconds: json['left'] is int ? number('left') : null,
        hasSignalled: json['signalled'] == true,
      ),
      'move' => MoveTimer(
        row: row,
        set: set,
        startsAt: _time(json['starts_at']),
        before: Duration(milliseconds: number('before')),
        side: number('side'),
      ),
      _ => null,
    };
  }
}

/// A timer that counts what is done, and can be paused.
sealed class ClockedTimer extends SetTimer {
  ClockedTimer({
    required super.row,
    required super.set,
    this.startsAt,
    this.before = Duration.zero,
    this.side = 0,
  });

  /// From when it counts, which is ahead during a count down. Null while paused.
  DateTime? startsAt;

  /// Counted before the last pause.
  Duration before;

  /// 0 for the only or the left side, 1 for the right one.
  int side;

  bool get isPaused => startsAt == null;

  /// What is left of a count down.
  Duration lead(DateTime now) {
    final start = startsAt;
    return start == null || !start.isAfter(now)
        ? Duration.zero
        : start.difference(now);
  }

  Duration elapsed(DateTime now) {
    final start = startsAt;
    return start == null || start.isAfter(now)
        ? before
        : before + now.difference(start);
  }
}

/// A move of a warm-up or cool-down: [row] is the part, and [set] the place of
/// the move in it.
final class MoveTimer extends ClockedTimer {
  MoveTimer({
    required super.row,
    required super.set,
    super.startsAt,
    super.before,
    super.side,
  });

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'move',
    'row': row,
    'set': set,
    'starts_at': startsAt?.millisecondsSinceEpoch,
    'before': before.inMilliseconds,
    'side': side,
  };
}

/// The rest after the set [set].
final class RestTimer extends SetTimer {
  RestTimer({
    required super.row,
    required super.set,
    required this.total,
    this.endsAt,
    this.isOver = false,
  });

  /// Null while it waits to be started, and once it is over.
  DateTime? endsAt;
  Duration total;
  bool isOver;

  bool get isWaiting => endsAt == null && !isOver;

  Duration left(DateTime now) {
    final end = endsAt;
    if (end == null) {
      return isOver ? Duration.zero : total;
    }
    final left = end.difference(now);
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'rest',
    'row': row,
    'set': set,
    'ends_at': endsAt?.millisecondsSinceEpoch,
    'total': total.inMilliseconds,
    'over': isOver,
  };
}

/// The time of a set that is held, such as a plank.
final class HoldTimer extends ClockedTimer {
  HoldTimer({
    required super.row,
    required super.set,
    super.startsAt,
    super.before,
    super.side,
    this.leftSeconds,
    this.hasSignalled = false,
  });

  /// The time of the left side, once it is done.
  int? leftSeconds;

  /// Whether the target was told already.
  bool hasSignalled;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'hold',
    'row': row,
    'set': set,
    'starts_at': startsAt?.millisecondsSinceEpoch,
    'before': before.inMilliseconds,
    'side': side,
    'left': leftSeconds,
    'signalled': hasSignalled,
  };
}
