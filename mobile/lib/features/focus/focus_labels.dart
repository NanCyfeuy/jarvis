import '../../core/l10n.dart';
import '../../core/models/focus_models.dart';

/// Such as `6 h 15 m`, or `6 j 15 m` in Indonesian.
String formatMinutes(int minutes) {
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return [
    if (hours > 0) tr('$hours h', '$hours j'),
    if (rest > 0 || hours == 0) '$rest m',
  ].join(' ');
}

/// Such as `15:30`, or `15.30` in Indonesian. A started second counts whole, so
/// that nothing is left only at the end.
String formatCountdown(Duration left) {
  final seconds = (left.inMilliseconds / 1000).ceil();
  return formatClock(seconds ~/ 60, seconds % 60);
}

String periodName(FocusPeriod period) => switch (period) {
  FocusPeriod.week => tr('Week', 'Minggu'),
  FocusPeriod.month => tr('Month', 'Bulan'),
  FocusPeriod.semester => tr('Semester', 'Semester'),
};
