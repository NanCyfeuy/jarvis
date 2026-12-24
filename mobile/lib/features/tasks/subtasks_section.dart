import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Subtasks of one task. Every change here is saved at once.
class SubtasksSection extends StatefulWidget {
  const SubtasksSection({
    super.key,
    required this.controller,
    required this.parentId,
  });

  final TasksController controller;
  final String parentId;

  @override
  State<SubtasksSection> createState() => _SubtasksSectionState();
}

class _SubtasksSectionState extends State<SubtasksSection> {
  final TextEditingController _newTitle = TextEditingController();
  final Set<String> _busyIds = <String>{};
  List<TaskItem>? _subtasks;
  String? _loadError;
  String? _writeError;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newTitle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final subtasks = await widget.controller.fetchSubtasks(widget.parentId);
      if (mounted) {
        setState(() => _subtasks = subtasks);
      }
    } on ApiException catch (e) {
      _showLoadError(e.message);
    } catch (e) {
      _showLoadError(e.toString());
    }
  }

  void _showLoadError(String message) {
    if (mounted) {
      setState(() => _loadError = message);
    }
  }

  Future<void> _toggle(TaskItem subtask) async {
    if (!_busyIds.add(subtask.id)) {
      return;
    }
    setState(() => _writeError = null);
    final updated = await widget.controller.toggleTaskDone(subtask);
    _busyIds.remove(subtask.id);
    if (!mounted) {
      return;
    }
    setState(() {
      if (updated == null) {
        _writeError =
            widget.controller.errorMessage ?? 'Unable to update subtask';
        return;
      }
      _subtasks = [
        for (final item in _subtasks!) item.id == updated.id ? updated : item,
      ];
    });
  }

  Future<void> _add() async {
    final title = _newTitle.text.trim();
    if (_adding || title.isEmpty) {
      return;
    }
    _adding = true;
    setState(() => _writeError = null);
    final created = await widget.controller.createTask(
      title: title,
      parentTaskId: widget.parentId,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _adding = false;
      if (created == null) {
        _writeError = widget.controller.errorMessage ?? 'Unable to add subtask';
        return;
      }
      _subtasks = [..._subtasks!, created];
      _newTitle.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final errorStyle = textTheme.bodySmall?.copyWith(
      color: tokens.semanticDanger,
    );
    final subtasks = _subtasks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetSectionLabel('Subtasks · saved as you go'),
        if (_loadError != null) ...[
          Text('Could not load subtasks. $_loadError', style: errorStyle),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('subtasks_retry_button'),
            onPressed: _load,
            child: const Text('Retry'),
          ),
        ] else if (subtasks == null)
          Center(
            child: CircularProgressIndicator(
              color: tokens.brandAccent,
              semanticsLabel: 'Loading subtasks',
            ),
          )
        else ...[
          for (final subtask in subtasks)
            CheckboxListTile(
              key: Key('subtask_checkbox_${subtask.id}'),
              value: subtask.isDone,
              onChanged: _busyIds.contains(subtask.id)
                  ? null
                  : (_) => _toggle(subtask),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: Text(
                subtask.title,
                style: textTheme.bodyMedium?.copyWith(
                  color: subtask.isDone ? tokens.textMuted : tokens.textPrimary,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('subtask_new_field'),
                  controller: _newTitle,
                  readOnly: _adding,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [LengthLimitingTextInputFormatter(255)],
                  decoration: const InputDecoration(labelText: 'New subtask'),
                  onSubmitted: (_) => _add(),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('subtask_add_button'),
                tooltip: 'Add subtask',
                onPressed: _adding ? null : _add,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ],
        if (_writeError != null) ...[
          const SizedBox(height: 8),
          Semantics(
            liveRegion: true,
            child: Text(_writeError!, style: errorStyle),
          ),
        ],
      ],
    );
  }
}
