import 'package:flutter/material.dart';

import 'task_form_sheet.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Chooses the priority and project filters that combine with the pills.
class TaskFilterSheet extends StatefulWidget {
  const TaskFilterSheet({super.key, required this.controller});

  final TasksController controller;

  @override
  State<TaskFilterSheet> createState() => _TaskFilterSheetState();
}

class _TaskFilterSheetState extends State<TaskFilterSheet> {
  late String? _priority = widget.controller.priorityFilter;
  late String? _project = widget.controller.projectFilter;

  @override
  Widget build(BuildContext context) {
    // A selected tag stays listed after its last task is gone, to deselect it.
    final tags = <String>{...widget.controller.projectTags, ?_project};

    return TasksSheetBody(
      children: [
        Text('Filter Tasks', style: Theme.of(context).textTheme.titleMedium),
        const SheetSectionLabel('Priority'),
        Wrap(
          spacing: 8,
          children: [
            for (final priority in kTaskPriorities)
              FilterChip(
                key: Key('tasks_filter_priority_$priority'),
                label: Text(priority.toUpperCase()),
                selected: _priority == priority,
                onSelected: (selected) =>
                    setState(() => _priority = selected ? priority : null),
              ),
          ],
        ),
        if (tags.isNotEmpty) ...[
          const SheetSectionLabel('Project'),
          Wrap(
            spacing: 8,
            children: [
              for (final tag in tags)
                FilterChip(
                  key: Key('tasks_filter_project_$tag'),
                  label: Text(tag, overflow: TextOverflow.ellipsis),
                  selected: _project == tag,
                  onSelected: (selected) =>
                      setState(() => _project = selected ? tag : null),
                ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          key: const Key('tasks_filter_apply'),
          onPressed: () {
            widget.controller.setPropertyFilters(
              priority: _priority,
              projectTag: _project,
            );
            closeSheet(context);
          },
          child: const Text('Apply'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('tasks_filter_clear'),
          onPressed: () {
            widget.controller.setPropertyFilters();
            closeSheet(context);
          },
          child: const Text('Clear filters'),
        ),
      ],
    );
  }
}
