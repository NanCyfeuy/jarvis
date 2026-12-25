import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../finance/recurring_screen.dart' show formatRecurrence;

String formatLocalDateTime(DateTime dt) {
  final local = dt.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hh:$mm';
}

/// Like [formatLocalDateTime], with the near days spelled out.
String formatRelativeDateTime(DateTime dt) {
  final local = dt.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final targetDay = DateTime(local.year, local.month, local.day);
  final diffDays = targetDay.difference(today).inDays;
  final time = formatLocalDateTime(local).substring(11);
  return switch (diffDays) {
    0 => 'Today $time',
    1 => 'Tomorrow $time',
    -1 => 'Yesterday $time',
    _ => formatLocalDateTime(local),
  };
}

/// Label of a reminder rule, e.g. `Weekly` or `Every 3 days`.
String formatRepeat(String rule) {
  final repeat = ReminderItem.parseRepeat(rule);
  return repeat == null
      ? rule
      : formatRecurrence(repeat.frequency, repeat.interval);
}

/// Date picker followed by time picker; null when either one is cancelled.
Future<DateTime?> pickLocalDateTime(
  BuildContext context, {
  required DateTime? current,
  required Duration pastRange,
}) async {
  final now = DateTime.now();
  final firstDate = now.subtract(pastRange);
  final lastDate = now.add(const Duration(days: 365 * 5));
  // An hour from now can be tomorrow, so date and time come from one value.
  final wanted = current?.toLocal() ?? now.add(const Duration(hours: 1));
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

Future<void> showTasksSheet(BuildContext context, Widget child) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.jarvis.bgSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(JarvisRadii.card),
      ),
    ),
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
        JarvisSpacing.topBarHorizontal,
        20,
        JarvisSpacing.topBarHorizontal,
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
