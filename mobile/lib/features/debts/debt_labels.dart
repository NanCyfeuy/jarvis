import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/debt_models.dart';
import '../../core/theme.dart';

/// `yesterday`, `12 days ago` or, further back, the day.
String daysAgo(DateTime today, DateTime day) {
  final days = daysBetween(day, today);
  return switch (days) {
    0 => tr('today', 'hari ini'),
    1 => tr('yesterday', 'kemarin'),
    > 1 && < 31 => tr('$days days ago', '$days hari lalu'),
    _ => formatShortDay(day, now: today),
  };
}

/// What stands below the name: what the debt is about, and the day that counts.
String describeDebt(DebtItem debt, DateTime today) {
  final promised = debt.promisedOn;
  return [
    if (debt.note.isNotEmpty) debt.note,
    if (promised == null || debt.isSettled)
      daysAgo(today, debt.occurredOn)
    else if (promised.isBefore(today))
      tr(
        'promised for ${formatShortDay(promised, now: today)}',
        'janjinya ${formatShortDay(promised, now: today)}',
      )
    else if (promised == today)
      tr('promised for today', 'janji hari ini')
    else
      tr(
        'promised for ${formatShortDay(promised, now: today)}',
        'janji ${formatShortDay(promised, now: today)}',
      ),
  ].join(' · ');
}

String peopleCount(int count) =>
    tr('$count ${count == 1 ? 'person' : 'people'}', '$count orang');

const _hues = [
  JarvisHue.violet,
  JarvisHue.cyan,
  JarvisHue.orange,
  JarvisHue.blue,
  JarvisHue.green,
];

/// The first letter of a name, always in the same colour.
class PersonMark extends StatelessWidget {
  const PersonMark(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    final hue =
        _hues[name.toLowerCase().runes.fold(0, (sum, rune) => sum + rune) %
            _hues.length];
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: 20,
        backgroundColor: context.jarvis.bgSurfaceRaised,
        foregroundColor: hue.foreground(context),
        child: MediaQuery.withNoTextScaling(
          child: Text(
            name.trim().isEmpty
                ? '?'
                : name.trim().characters.first.toUpperCase(),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: hue.foreground(context)),
          ),
        ),
      ),
    );
  }
}
