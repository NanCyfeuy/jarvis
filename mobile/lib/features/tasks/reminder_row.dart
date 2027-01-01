import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'reminder_form_sheet.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Finishes a reminder. When it repeats, tells when it rings next.
Future<void> closeReminder(
  BuildContext context,
  TasksController controller,
  ReminderItem reminder, {
  bool isSkipped = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final updated = await (isSkipped
      ? controller.dismissReminder(reminder)
      : controller.completeReminder(reminder));
  if (updated == null) {
    final message = controller.errorMessage;
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    return;
  }
  if (updated.status == 'scheduled' && updated.isRepeating) {
    final done = isSkipped
        ? tr('Skipped', 'Dilewati')
        : tr('Completed', 'Selesai');
    final next = tr('Next', 'Berikutnya');
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$done. $next: ${formatRelativeDateTime(updated.nextTime)}',
        ),
      ),
    );
  }
}

class ReminderRow extends StatelessWidget {
  const ReminderRow({
    super.key,
    required this.controller,
    required this.reminder,
    this.showsDay = true,
  });

  final TasksController controller;
  final ReminderItem reminder;

  /// Whether the time comes with its day, unless that is today.
  final bool showsDay;

  String _describe() {
    final task = reminder.taskId == null
        ? null
        : controller.taskById(reminder.taskId!);
    final due = task?.dueAt;
    final rule = reminder.recurrenceRule;
    return [
      if (task != null) task.kind == 'task' ? tr('Task', 'Tugas') : 'To-do',
      if (reminder.noteId != null) tr('Note', 'Catatan'),
      if (reminder.debtId != null) tr('Debt', 'Utang'),
      if (reminder.recurringId != null) tr('Subscription', 'Langganan'),
      if (reminder.eventId != null) tr('Activity', 'Kegiatan'),
      if (due != null) '${tr('due', 'tenggat')} ${formatDay(due.toLocal())}',
      if (rule != null && reminder.isRepeating)
        formatRepeat(rule)
      else if (task == null &&
          reminder.noteId == null &&
          reminder.debtId == null &&
          reminder.recurringId == null &&
          reminder.eventId == null)
        tr('Once', 'Sekali'),
      if (reminder.isMissed)
        '${tr('due since', 'berbunyi')} '
            '${formatRelativeDateTime(reminder.remindAt)}',
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final isNote = reminder.noteId != null;
    final isDebt = reminder.debtId != null;
    final isSubscription = reminder.recurringId != null;
    final isEvent = reminder.eventId != null;
    final isLinked =
        isNote ||
        isDebt ||
        isSubscription ||
        isEvent ||
        reminder.taskId != null;
    final next = reminder.nextTime;
    final isToday = daysBetween(DateTime.now(), next.toLocal()) == 0;
    final hasRung =
        reminder.status == 'scheduled' &&
        !reminder.remindAt.isAfter(DateTime.now());
    return AppRow(
      key: Key('reminder_${reminder.id}'),
      minHeight: 60,
      padding: EdgeInsets.fromLTRB(16, 6, hasRung ? 4 : 16, 6),
      leading: IconBubble(
        reminder.isRepeating
            ? LucideIcons.repeat
            : isNote
            ? LucideIcons.notebookPen
            : isDebt
            ? LucideIcons.handCoins
            : isSubscription
            ? LucideIcons.calendarSync
            : isEvent
            ? LucideIcons.calendarDays
            : isLinked
            ? LucideIcons.listChecks
            : LucideIcons.bell,
        reminder.isRepeating
            ? JarvisHue.green
            : isLinked
            ? JarvisHue.violet
            : JarvisHue.blue,
      ),
      title: reminder.title,
      subtitle: _describe(),
      trailing: hasRung
          ? TextButton(
              key: Key('reminder_complete_${reminder.id}'),
              onPressed: controller.busyReminderIds.contains(reminder.id)
                  ? null
                  : () => closeReminder(context, controller, reminder),
              child: Text(tr('Done', 'Selesai')),
            )
          : MutedText(
              isToday || !showsDay
                  ? formatTime(next)
                  : formatRelativeDateTime(next),
            ),
      onTap: () => showTasksSheet(
        context,
        ReminderFormSheet(controller: controller, reminder: reminder),
      ),
    );
  }
}
