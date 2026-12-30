import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/health_models.dart';

const minKg = 20.0;
const maxKg = 500.0;

/// `6 h 40 m`.
String formatLength(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  final hour = tr('h', 'j');
  return [
    if (hours > 0) '$hours $hour',
    if (rest > 0 || hours == 0) '$rest m',
  ].join(' ');
}

String formatGlasses(int count) =>
    tr('$count ${count == 1 ? 'glass' : 'glasses'}', '$count gelas');

/// `64.2`, or `64,2` in Indonesian.
String formatKg(double kg) {
  final text = kg
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return text.replaceFirst('.', tr('.', ','));
}

/// Null when it is not a weight.
double? parseKg(String text) {
  final kg = double.tryParse(text.trim().replaceFirst(',', '.'));
  return kg == null || kg < minKg || kg > maxKg ? null : kg;
}

/// Where the weight went since about a month ago, without a word of judgment.
String describeChange(WeightEntry change, DateTime today) {
  final day = formatShortDay(change.day, now: today);
  final kg = formatKg(change.kg.abs());
  return change.kg == 0
      ? tr('The same as on $day', 'Sama dengan $day')
      : change.kg < 0
      ? tr('Down $kg kg since $day', 'Turun $kg kg sejak $day')
      : tr('Up $kg kg since $day', 'Naik $kg kg sejak $day');
}

TimeOfDay parseClock(String text) {
  final parts = text.split(':').map(int.tryParse).toList();
  return TimeOfDay(hour: parts.first ?? 0, minute: parts.last ?? 0);
}

/// As the server stores it.
String clockText(TimeOfDay time) =>
    '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';

String shownClock(String text) {
  final time = parseClock(text);
  return formatClock(time.hour, time.minute);
}

/// Minutes from one time to the next [end], over midnight when needed.
int minutesBetween(TimeOfDay start, TimeOfDay end) =>
    (end.hour * 60 + end.minute - start.hour * 60 - start.minute) % (24 * 60);
