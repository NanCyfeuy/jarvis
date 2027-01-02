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
  // A touch on the circle takes the tick back, but only to the first status.
  if (status != 'done' || task.status == 'todo') {
    return;
  }
  showUndoBar(
    messenger,
    tr('Done: ', 'Selesai: ') + task.title,
    onUndo: () => controller.updateTask(task.id, {'status': task.status}),
  );
}

/// The circle of a task. Touching it moves the task to the next status.
class TaskCircle extends StatelessWidget {
  const TaskCircle({super.key, required this.controller, required this.task});

  final TasksController controller;
  final TaskItem task;

  @override
  Widget build(BuildContext context) => CircleButton(
    key: Key('task_status_${task.id}'),
    fill: taskStatusFill(task.status),
    label: '${task.title}, ${taskStatusLabel(task.status)}',
    steps: controller.stepsOf(task.id),
    onPressed: controller.busyTaskIds.contains(task.id)
        ? null
        : () => changeTaskStatus(
            context,
            controller,
            task,
            nextTaskStatus(task.status),
          ),
  );
}

/// The circle that ticks a to-do and takes the tick back.
class TodoCircle extends StatelessWidget {
  const TodoCircle({super.key, required this.controller, required this.task});

  final TasksController controller;
  final TaskItem task;

  @override
  Widget build(BuildContext context) => CircleButton(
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
      // A row never moves from the look of another task to its own.
      key: ValueKey(('task', task.id)),
      minHeight: 60,
      padding: const EdgeInsets.fromLTRB(3, 5, 16, 5),
      leadingGap: 1,
      leading: TaskCircle(controller: controller, task: task),
      title: task.title,
      isFinished: task.isDone,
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
      trailing: due == null
          ? null
          : Text(
              formatDue(due),
              style: textTheme.bodySmall?.copyWith(
                color: isHot ? tokens.semanticDanger : null,
                fontWeight: isHot ? FontWeight.w600 : null,
              ),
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
    this.padding = const EdgeInsets.fromLTRB(3, 0, 16, 0),
  });

  final TasksController controller;
  final TaskItem task;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final reminder = controller.nextReminderOf(task.id);
    return AppRow(
      key: ValueKey(('todo', task.id)),
      minHeight: 48,
      padding: padding,
      leadingGap: 1,
      leading: TodoCircle(controller: controller, task: task),
      title: task.title,
      isFinished: task.isDone,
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
