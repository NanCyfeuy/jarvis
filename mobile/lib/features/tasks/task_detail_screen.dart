import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'task_form_screen.dart';
import 'task_labels.dart';
import 'task_row.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Everything about one task, with its steps.
class TaskDetailScreen extends StatefulWidget {
  const TaskDetailScreen({
    super.key,
    required this.controller,
    required this.task,
  });

  final TasksController controller;

  /// Shown until the controller has a newer version.
  final TaskItem task;

  @override
  State<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends State<TaskDetailScreen> {
  final TextEditingController _newStep = TextEditingController();
  bool _isAdding = false;

  TasksController get _controller => widget.controller;

  @override
  void dispose() {
    _newStep.dispose();
    super.dispose();
  }

  Future<void> _openForm(TaskItem task) async {
    final navigator = Navigator.of(context);
    final isGone = await navigator.push(
      MaterialPageRoute<bool>(
        builder: (_) => TaskFormScreen(controller: _controller, task: task),
      ),
    );
    if (isGone == true && task.id == widget.task.id && mounted) {
      navigator.pop();
    }
  }

  void _showProblem() {
    final message = _controller.errorMessage;
    if (mounted && message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _addStep() async {
    final title = _newStep.text.trim();
    if (_isAdding || title.isEmpty) {
      return;
    }
    _isAdding = true;
    final step = await _controller.createTask(
      title: title,
      parentTaskId: widget.task.id,
    );
    _isAdding = false;
    if (!mounted) {
      return;
    }
    if (step == null) {
      _showProblem();
    } else {
      _newStep.clear();
    }
  }

  Future<void> _toggleStep(TaskItem step) async {
    final updated = await _controller.updateTask(step.id, {
      'status': step.isDone ? 'todo' : 'done',
    });
    if (updated == null) {
      _showProblem();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final task = _controller.taskById(widget.task.id) ?? widget.task;
      final note = task.description?.trim() ?? '';
      return SubPage(
        title: tr('Task', 'Tugas'),
        actions: [
          IconButton(
            key: const Key('task_edit'),
            tooltip: tr('Edit', 'Ubah'),
            onPressed: () => _openForm(task),
            icon: const Icon(LucideIcons.pencil, size: 22),
          ),
          const SizedBox(width: 4),
        ],
        children: [
          _buildTitle(context, task),
          SegmentBar(
            segments: [
              for (final status in taskStatuses)
                (key: Key('task_set_$status'), label: taskStatusLabel(status)),
            ],
            selected: taskStatuses.indexOf(task.status),
            onSelect: _controller.busyTaskIds.contains(task.id)
                ? null
                : (index) {
                    if (taskStatuses[index] != task.status) {
                      changeTaskStatus(
                        context,
                        _controller,
                        task,
                        taskStatuses[index],
                      );
                    }
                  },
          ),
          _buildFacts(context, task),
          if (note.isNotEmpty)
            AppCard(
              title: tr('Note', 'Catatan'),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: SelectableText(
                    note,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ],
            ),
          _buildSteps(context, task),
        ],
      );
    },
  );

  /// A task with steps has its circle beside the title.
  Widget _buildTitle(BuildContext context, TaskItem task) {
    final title = Semantics(
      header: true,
      child: Text(
        task.title,
        textScaler: MediaQuery.textScalerOf(
          context,
        ).clamp(maxScaleFactor: 1.4),
        style: Theme.of(
          context,
        ).textTheme.headlineSmall?.copyWith(fontSize: 24),
      ),
    );
    final steps = _controller.stepsOf(task.id);
    if (steps.total == 0) {
      return title;
    }
    return Row(
      children: [
        CircleButton(
          key: const Key('task_detail_status'),
          fill: taskStatusFill(task.status),
          label: '${task.title}, ${taskStatusLabel(task.status)}',
          steps: steps,
          size: 28,
          onPressed: _controller.busyTaskIds.contains(task.id)
              ? null
              : () => changeTaskStatus(
                  context,
                  _controller,
                  task,
                  nextTaskStatus(task.status),
                ),
        ),
        const SizedBox(width: 4),
        Expanded(child: title),
      ],
    );
  }

  Widget _buildFacts(BuildContext context, TaskItem task) {
    final course = task.projectTag?.trim() ?? '';
    final given = task.givenOn;
    final due = task.dueAt;
    final reminder = _controller.nextReminderOf(task.id);
    return AppCard(
      children: [
        ValueRow(
          icon: LucideIcons.graduationCap,
          label: tr('Course', 'Mata kuliah'),
          value: '–',
          valueWidget: course.isEmpty
              ? null
              : HueTag(course, courseHue(course)),
        ),
        ValueRow(
          icon: LucideIcons.calendarPlus,
          label: tr('Given', 'Diberikan'),
          value: given == null ? '–' : formatDay(given),
        ),
        ValueRow(
          icon: LucideIcons.calendarDays,
          label: tr('Deadline', 'Tenggat'),
          value: due == null ? '–' : formatRelativeDateTime(due),
          valueColor: isDueSoon(task) ? context.jarvis.semanticDanger : null,
        ),
        ValueRow(
          icon: LucideIcons.flag,
          label: tr('Priority', 'Prioritas'),
          value: taskPriorityLabel(task.priority),
        ),
        ValueRow(
          icon: LucideIcons.bell,
          label: tr('Reminder', 'Pengingat'),
          value: reminder == null ? '–' : formatRelativeDateTime(reminder),
        ),
      ],
    );
  }

  Widget _buildSteps(BuildContext context, TaskItem task) {
    final steps = _controller.stepListOf(task.id);
    final done = steps.where((step) => step.isDone).length;
    return AppCard(
      title: tr('Steps', 'Langkah'),
      trailing: steps.isEmpty
          ? null
          : MutedText(
              tr(
                '$done of ${steps.length} done',
                '$done dari ${steps.length} selesai',
              ),
            ),
      children: [
        for (final step in steps)
          AppRow(
            key: Key('step_${step.id}'),
            minHeight: 48,
            padding: const EdgeInsets.fromLTRB(3, 0, 16, 0),
            leadingGap: 1,
            leading: CircleButton(
              key: Key('step_check_${step.id}'),
              fill: step.isDone ? CircleFill.full : CircleFill.empty,
              label: step.title,
              onPressed: _controller.busyTaskIds.contains(step.id)
                  ? null
                  : () => _toggleStep(step),
            ),
            title: step.title,
            subtitle: switch (step.dueAt) {
              final due? => formatDay(due.toLocal()),
              null => null,
            },
            isFinished: step.isDone,
            onTap: () => _openForm(step),
          ),
        AddField(
          fieldKey: const Key('step_new_field'),
          buttonKey: const Key('step_add'),
          controller: _newStep,
          hint: tr('Add a step', 'Tambah langkah'),
          onAdd: _addStep,
        ),
      ],
    );
  }
}
