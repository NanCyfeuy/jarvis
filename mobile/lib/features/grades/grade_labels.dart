import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/theme.dart';

/// Such as `3.49`, or `3,49` in Indonesian.
String formatAverage(double average) =>
    average.toStringAsFixed(2).replaceAll('.', tr('.', ','));

/// Such as `85` or `90,5`: without decimals that say nothing.
String formatScore(double score) {
  final text = score.toStringAsFixed(2);
  return text.replaceFirst(RegExp(r'\.?0+$'), '').replaceAll('.', tr('.', ','));
}

/// Reads a number with a dot or a comma. Null for anything else.
double? parseScore(String input) {
  final text = input.trim();
  return RegExp(r'^\d{1,4}([.,]\d{1,2})?$').hasMatch(text)
      ? double.parse(text.replaceAll(',', '.'))
      : null;
}

String creditCount(int credits) =>
    tr(credits == 1 ? '1 credit' : '$credits credits', '$credits SKS');

JarvisHue letterHue(String letter) => switch (letter) {
  'A' => JarvisHue.green,
  'B+' || 'B' => JarvisHue.blue,
  'C+' || 'C' => JarvisHue.orange,
  _ => JarvisHue.red,
};

String termName(GradeTerm term) =>
    term.name ??
    (term.number == null
        ? tr('Without a semester', 'Tanpa semester')
        : 'Semester ${term.number}');

/// What the target asks of the coming credits.
String targetText(GradeTarget target) {
  final credits = creditCount(target.credits);
  final needed = formatAverage(target.needed ?? 0);
  return switch (target.state) {
    GradeTargetState.possible =>
      target.followsOpenCourses
          ? tr(
              'Needs an average of at least $needed in the $credits that '
                  'have no grade yet',
              'Perlu rata-rata minimal $needed di $credits yang belum ada '
                  'nilainya',
            )
          : tr(
              'Needs an average of at least $needed in the next $credits',
              'Perlu rata-rata minimal $needed di $credits berikutnya',
            ),
    GradeTargetState.unreachable => tr(
      'Not reachable in $credits: that needs $needed, and the highest is '
          '${formatAverage(highestAverage)}',
      'Tidak bisa tercapai dalam $credits: perlu $needed, padahal paling '
          'tinggi ${formatAverage(highestAverage)}',
    ),
    GradeTargetState.safe => tr(
      'Safe already, whatever the next $credits bring',
      'Sudah aman, apa pun nilai $credits berikutnya',
    ),
    GradeTargetState.reached => tr('Reached', 'Sudah tercapai'),
    GradeTargetState.noCredits => tr(
      'Enter the next credits to see the average they need',
      'Isi SKS berikutnya untuk melihat rata-rata yang dibutuhkan',
    ),
  };
}

String limitsText(Map<String, double> limits) => [
  for (final MapEntry(:key, :value) in limits.entries)
    '$key ${formatScore(value)}',
].join(', ');
