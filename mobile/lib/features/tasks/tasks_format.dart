import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';

String formatLocalDateTime(DateTime dt) {
  final local = dt.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hh:$mm';
}

/// Such as `Today 16:30` or `Mon 28 Dec 09:00`.
String formatRelativeDateTime(DateTime dt) =>
    '${formatDay(dt.toLocal())} ${formatTime(dt)}';

/// Label of a reminder rule, e.g. `Every week` or `Every 3 days`.
String formatRepeat(String rule) {
  final repeat = ReminderItem.parseRepeat(rule);
  if (repeat == null) {
    return rule;
  }
  final (:frequency, :interval) = repeat;
  final unit = switch (frequency) {
    'daily' => tr('day', 'hari'),
    'weekly' => tr('week', 'minggu'),
    _ => tr('month', 'bulan'),
  };
  return interval == 1
      ? tr('Every $unit', 'Setiap $unit')
      : tr('Every $interval ${unit}s', 'Setiap $interval $unit');
}

/// Date picker followed by time picker; null when either one is cancelled. They
/// start at [current], else at [proposed], else an hour from now.
Future<DateTime?> pickLocalDateTime(
  BuildContext context, {
  required DateTime? current,
  required Duration pastRange,
  DateTime? proposed,
}) async {
  final now = DateTime.now();
  final firstDate = now.subtract(pastRange);
  final lastDate = now.add(const Duration(days: 365 * 5));
  // An hour from now can be tomorrow, so date and time come from one value.
  final wanted =
      current?.toLocal() ?? proposed ?? now.add(const Duration(hours: 1));
  final initialDate = wanted.isBefore(firstDate)
      ? firstDate
      : (wanted.isAfter(lastDate) ? lastDate : wanted);

  final date = await showDatePicker(
    context: context,
    initialDate: initialDate,
    firstDate: firstDate,
    lastDate: lastDate,
  );
  if (date == null || !context.mounted) {
    return null;
  }
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(wanted),
  );
  if (time == null) {
    return null;
  }
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// A short screen, such as a phone on its side, has no room for the handle.
bool _hasHandle(BuildContext context) =>
    MediaQuery.sizeOf(context).height >= 480;

Future<void> showTasksSheet(BuildContext context, Widget child) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: _hasHandle(context),
    builder: (_) => child,
  );
}

/// Closes a sheet after a request, unless the user already dismissed it.
void closeSheet(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent ?? false) {
    Navigator.of(context).pop();
  }
}

class TasksSheetBody extends StatelessWidget {
  const TasksSheetBody({super.key, required this.children, this.footer});

  final List<Widget> children;

  /// Stays below the scrolling [children], so it is always in reach.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final footer = this.footer;
    final body = SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        _hasHandle(context) ? 0 : 16,
        16,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: footer == null
          ? body
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Flexible(child: body), footer],
            ),
    );
  }
}

class SheetSectionLabel extends StatelessWidget {
  const SheetSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 8),
      child: Text(
        text,
        style: Theme.of(
          context,
        ).textTheme.labelMedium?.copyWith(color: context.jarvis.textSecondary),
      ),
    );
  }
}
