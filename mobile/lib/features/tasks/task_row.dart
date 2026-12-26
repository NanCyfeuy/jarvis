import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'task_labels.dart';
import 'tasks_controller.dart';

/// Changes the status of a task and offers to take that back.
Future<void> changeTaskStatus(
  BuildContext context,
  TasksController controller,
  TaskItem task,
  String status,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final updated = await controller.updateTask(task.id, {'status': status});
  if (updated == null) {
    final message = controller.errorMessage;
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    return;
  }
  if (status != 'done') {
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(tr('Done: ', 'Selesai: ') + task.title),
        action: SnackBarAction(
          label: tr('Undo', 'Urungkan'),
          onPressed: () =>
              controller.updateTask(task.id, {'status': task.status}),
        ),
      ),
    );
}

/// A task with its course, note, deadline and status. Touching the circle moves
/// it to the next status.
class TaskRow extends StatelessWidget {
  const TaskRow({
    super.key,
    required this.controller,
    required this.task,
    this.showsNote = true,
    this.onTap,
  });

  final TasksController controller;
  final TaskItem task;
  final bool showsNote;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final course = task.projectTag?.trim() ?? '';
    final due = task.dueAt;
    final isHot = isDueSoon(task);
    final steps = controller.stepsOf(task.id);
    final note = !showsNote
        ? ''
        : steps.total > 0
        ? tr(
            '${steps.done} of ${steps.total} steps',
            '${steps.done} dari ${steps.total} langkah',
          )
        : (task.description ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    return AppRow(
      minHeight: 60,
      padding: const EdgeInsets.fromLTRB(3, 5, 16, 5),
      leadingGap: 6,
      leading: CircleButton(
        key: Key('task_status_${task.id}'),
        fill: taskStatusFill(task.status),
        label: '${task.title}, ${taskStatusLabel(task.status)}',
        onPressed: controller.busyTaskIds.contains(task.id)
            ? null
            : () => changeTaskStatus(
                context,
                controller,
                task,
                nextTaskStatus(task.status),
              ),
      ),
      title: task.title,
      titleStyle: task.isDone
          ? TextStyle(
              color: tokens.textSecondary,
              decoration: TextDecoration.lineThrough,
            )
          : null,
      subtitleWidget: course.isEmpty && note.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                children: [
                  if (course.isNotEmpty)
                    Flexible(child: HueTag(course, courseHue(course))),
                  if (course.isNotEmpty && note.isNotEmpty)
                    const SizedBox(width: 8),
                  if (note.isNotEmpty)
                    Flexible(
                      flex: 2,
                      child: Text(
                        note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
      trailing: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (due != null)
            Text(
              formatDue(due),
              style: textTheme.bodySmall?.copyWith(
                color: isHot ? tokens.semanticDanger : null,
                fontWeight: isHot ? FontWeight.w500 : null,
              ),
            ),
          Text(
            taskStatusLabel(task.status),
            style: textTheme.bodySmall?.copyWith(fontSize: 13),
          ),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// A to-do: a circle, its text, and the time of its reminder.
class TodoRow extends StatelessWidget {
  const TodoRow({
    super.key,
    required this.controller,
    required this.task,
    this.onTap,
  });

  final TasksController controller;
  final TaskItem task;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reminder = controller.nextReminderOf(task.id);
    return AppRow(
      minHeight: 48,
      padding: const EdgeInsets.fromLTRB(3, 0, 16, 0),
      leadingGap: 6,
      leading: CircleButton(
        key: Key('todo_check_${task.id}'),
        fill: task.isDone ? CircleFill.full : CircleFill.empty,
        label: task.title,
        onPressed: controller.busyTaskIds.contains(task.id)
            ? null
            : () => changeTaskStatus(
                context,
                controller,
                task,
                task.isDone ? 'todo' : 'done',
              ),
      ),
      title: task.title,
      titleStyle: task.isDone
          ? TextStyle(
              color: context.jarvis.textSecondary,
              decoration: TextDecoration.lineThrough,
            )
          : null,
      trailing: reminder == null || task.isDone
          ? null
          : MutedText(
              daysBetween(DateTime.now(), reminder.toLocal()) == 0
                  ? formatTime(reminder)
                  : formatDay(reminder.toLocal()),
            ),
      onTap: onTap,
    );
  }
}
