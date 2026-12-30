import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// The days of the week as circles to choose from.
class WeekdayPicker extends StatelessWidget {
  const WeekdayPicker({
    super.key,
    required this.keyPrefix,
    required this.selected,
    required this.onTap,
  });

  /// The key of a day is this and its number.
  final String keyPrefix;

  /// From [DateTime.monday] to [DateTime.sunday].
  final Set<int> selected;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    child: Row(
      children: [
        for (var weekday = 1; weekday <= 7; weekday++)
          Expanded(child: _buildDay(context, weekday)),
      ],
    ),
  );

  Widget _buildDay(BuildContext context, int weekday) {
    final tokens = context.jarvis;
    final isOn = selected.contains(weekday);
    return Semantics(
      label: weekdayName(weekday),
      button: true,
      selected: isOn,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('${keyPrefix}_$weekday'),
        radius: 24,
        onTap: () => onTap(weekday),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOn ? tokens.brandAccent : tokens.bgSurfaceRaised,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  weekdayShort(weekday),
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: isOn ? tokens.brandOnAccent : tokens.textPrimary,
                  ),
                  // One size for all of them, also with very large text.
                  textScaler: MediaQuery.textScalerOf(
                    context,
                  ).clamp(maxScaleFactor: 1.2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
