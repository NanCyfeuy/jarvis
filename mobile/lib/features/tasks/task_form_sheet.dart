import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import 'subtasks_section.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

const List<String> kTaskPriorities = <String>[
  'low',
  'medium',
  'high',
  'urgent',
];

const Map<String, String> _statusLabels = <String, String>{
  'todo': 'To do',
  'in_progress': 'In progress',
  'done': 'Done',
  'archived': 'Archived',
};

/// Creates a task, or edits [task] when one is given.
class TaskFormSheet extends StatefulWidget {
  const TaskFormSheet({
    super.key,
    required this.controller,
    this.task,
    this.onSaved,
  });

  final TasksController controller;
  final TaskItem? task;

  /// Called with every saved version, also when the form was closed meanwhile.
  final ValueChanged<TaskItem>? onSaved;

  @override
  State<TaskFormSheet> createState() => _TaskFormSheetState();
}

class _TaskFormSheetState extends State<TaskFormSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.task?.title ?? '',
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.task?.description ?? '',
  );
  late final TextEditingController _project = TextEditingController(
    text: widget.task?.projectTag ?? '',
  );
  late String _priority = widget.task?.priority ?? 'medium';
  late String _status = widget.task?.status ?? 'todo';
  late DateTime? _dueAt = widget.task?.dueAt;
  String? _titleError;
  String? _saveError;
  bool _submitting = false;

  bool get _editing => widget.task != null;
  String get _keyPrefix => _editing ? 'edit_task' : 'create_task';

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _project.dispose();
    super.dispose();
  }

  Future<void> _pickDueDateTime() async {
    final picked = await pickLocalDateTime(
      context,
      current: _dueAt,
      pastRange: const Duration(days: 365),
    );
    if (picked != null && mounted) {
      setState(() => _dueAt = picked);
    }
  }

  /// The fields that differ from [task]; cleared ones are null.
  Map<String, dynamic> _changes(TaskItem task) {
    final changes = <String, dynamic>{};

    void text(String key, TextEditingController field, String? original) {
      if (field.text == (original ?? '')) {
        return;
      }
      final trimmed = field.text.trim();
      final value = trimmed.isEmpty ? null : trimmed;
      if (value != original) {
        changes[key] = value;
      }
    }

    text('title', _title, task.title);
    text('description', _description, task.description);
    text('project_tag', _project, task.projectTag);
    if (_priority != task.priority) {
      changes['priority'] = _priority;
    }
    if (_status != task.status) {
      changes['status'] = _status;
    }
    if (_dueAt != task.dueAt) {
      changes['due_at'] = _dueAt?.toUtc().toIso8601String();
    }
    return changes;
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'Title is required');
      return;
    }

    final task = widget.task;
    Map<String, dynamic>? changes;
    if (task != null) {
      changes = _changes(task);
      if (changes.isEmpty) {
        closeSheet(context);
        return;
      }
    }

    _submitting = true;
    setState(() => _saveError = null);
    final onSaved = widget.onSaved;
    final saved = task == null
        ? await widget.controller.createTask(
            title: title,
            description: _description.text,
            priority: _priority,
            dueAt: _dueAt?.toUtc(),
            projectTag: _project.text,
          )
        : await widget.controller.updateTask(task.id, changes!);
    if (saved != null) {
      onSaved?.call(saved);
    }
    if (!mounted) {
      return;
    }
    if (saved != null) {
      closeSheet(context);
      return;
    }
    setState(() {
      _submitting = false;
      _saveError =
          widget.controller.errorMessage ??
          (task == null ? 'Unable to create task' : 'Unable to save task');
    });
  }

  Widget _choices({
    required String group,
    required Map<String, String> options,
    required String selected,
    required ValueChanged<String> onSelected,
  }) {
    return Wrap(
      spacing: 8,
      children: [
        for (final option in options.entries)
          ChoiceChip(
            key: Key('${_keyPrefix}_${group}_${option.key}'),
            label: Text(option.value),
            selected: selected == option.key,
            onSelected: _submitting
                ? null
                : (_) => setState(() => onSelected(option.key)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final task = widget.task;

    return TasksSheetBody(
      children: [
        Text(_editing ? 'Edit Task' : 'New Task', style: textTheme.titleMedium),
        const SizedBox(height: 14),
        TextField(
          key: Key('${_keyPrefix}_title_field'),
          controller: _title,
          textInputAction: TextInputAction.next,
          inputFormatters: [LengthLimitingTextInputFormatter(255)],
          decoration: InputDecoration(
            labelText: 'Title',
            hintText: 'What needs to be done?',
            errorText: _titleError,
          ),
          onChanged: (_) {
            if (_titleError != null) {
              setState(() => _titleError = null);
            }
          },
        ),
        const SizedBox(height: 12),
        TextField(
          key: Key('${_keyPrefix}_description_field'),
          controller: _description,
          minLines: 2,
          maxLines: 5,
          keyboardType: TextInputType.multiline,
          decoration: const InputDecoration(
            labelText: 'Description',
            hintText: 'Optional notes',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: Key('${_keyPrefix}_project_field'),
          controller: _project,
          textInputAction: TextInputAction.done,
          inputFormatters: [LengthLimitingTextInputFormatter(100)],
          decoration: const InputDecoration(
            labelText: 'Project Tag',
            hintText: 'Optional (e.g. jarvis, ops)',
          ),
        ),
        const SheetSectionLabel('Priority'),
        _choices(
          group: 'priority',
          options: {for (final p in kTaskPriorities) p: p.toUpperCase()},
          selected: _priority,
          onSelected: (value) => _priority = value,
        ),
        if (_editing) ...[
          const SheetSectionLabel('Status'),
          _choices(
            group: 'status',
            options: _statusLabels,
            selected: _status,
            onSelected: (value) => _status = value,
          ),
        ],
        const SheetSectionLabel('Due Date (Optional)'),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: Key('${_keyPrefix}_pick_due_button'),
                onPressed: _submitting ? null : _pickDueDateTime,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                  alignment: Alignment.centerLeft,
                ),
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(
                  _dueAt == null
                      ? 'Select date & time'
                      : formatLocalDateTime(_dueAt!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
            ),
            if (_dueAt != null) ...[
              const SizedBox(width: 8),
              IconButton(
                key: Key('${_keyPrefix}_clear_due_button'),
                tooltip: 'Clear due date',
                icon: const Icon(Icons.close, size: 18),
                onPressed: _submitting
                    ? null
                    : () => setState(() => _dueAt = null),
              ),
            ],
          ],
        ),
        if (_saveError != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _saveError!,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.semanticDanger,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          key: Key('${_keyPrefix}_submit_button'),
          onPressed: _submitting ? null : _submit,
          child: Text(
            _editing
                ? (_submitting ? 'Saving...' : 'Save')
                : (_submitting ? 'Creating...' : 'Create Task'),
          ),
        ),
        // A subtask cannot have subtasks of its own.
        if (task != null && task.parentTaskId == null)
          SubtasksSection(controller: widget.controller, parentId: task.id),
      ],
    );
  }
}
