import 'package:flutter/material.dart';

/// The days of a month in weeks from Monday to Sunday.
class MonthGrid extends StatelessWidget {
  const MonthGrid({super.key, required this.month, required this.cellOf});

  /// Any day of the month.
  final DateTime month;
  final Widget Function(DateTime day) cellOf;

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final style = Theme.of(context).textTheme.labelSmall;
    // Empty cells before the 1st.
    final leading = DateTime(month.year, month.month).weekday - DateTime.monday;
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = ((leading + length) / 7).ceil() * 7;
    return Column(
      children: [
        Row(
          children: [
            // narrowWeekdays starts on Sunday.
            for (var i = 1; i <= 7; i++)
              Expanded(
                child: Text(
                  localizations.narrowWeekdays[i % 7],
                  textAlign: TextAlign.center,
                  style: style,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var week = 0; week < cells; week += 7)
          Row(
            children: [
              for (var i = week; i < week + 7; i++)
                Expanded(
                  child: i < leading || i >= leading + length
                      ? const SizedBox.shrink()
                      : cellOf(
                          DateTime(month.year, month.month, i - leading + 1),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}
