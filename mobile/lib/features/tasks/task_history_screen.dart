import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import 'reminder_row.dart';
import 'task_row.dart';
import 'tasks_controller.dart';

/// Finished to-dos, or reminders that are over.
class TaskHistoryScreen extends StatelessWidget {
  const TaskHistoryScreen({
    super.key,
    required this.controller,
    required this.showsReminders,
  });

  final TasksController controller;
  final bool showsReminders;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final rows = showsReminders
          ? [
              for (final reminder in controller.pastReminders)
                ReminderRow(controller: controller, reminder: reminder),
            ]
          : [
              for (final todo in controller.finishedTodos)
                TodoRow(controller: controller, task: todo),
            ];
      return SubPage(
        title: showsReminders
            ? tr('Past reminders', 'Pengingat yang lewat')
            : tr('Finished to-dos', 'To-do selesai'),
        children: [
          if (rows.isEmpty)
            EmptyText(tr('Nothing here yet.', 'Belum ada apa-apa di sini.'))
          else
            AppCard(children: rows),
        ],
      );
    },
  );
}
