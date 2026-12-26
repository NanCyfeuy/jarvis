import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'confirm_delete_dialog.dart';
import 'task_labels.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

/// Writes down a task or a to-do, or edits [task] when one is given.
class TaskFormScreen extends StatefulWidget {
  const TaskFormScreen({
    super.key,
    required this.controller,
    this.task,
    this.onSaved,
  });

  final TasksController controller;
  final TaskItem? task;

  /// Called with every saved version, also when the page was closed meanwhile.
  final ValueChanged<TaskItem>? onSaved;

  @override
  State<TaskFormScreen> createState() => _TaskFormScreenState();
}

class _TaskFormScreenState extends State<TaskFormScreen> {
  late final TaskItem? _task = widget.task;
  late final TextEditingController _title = TextEditingController(
    text: _task?.title,
  );
  late final TextEditingController _note = TextEditingController(
    text: _task?.description,
  );
  final TextEditingController _newStep = TextEditingController();
  final List<String> _steps = [];

  late String _kind = _task?.kind ?? 'task';
  late String? _course = _task?.projectTag;
  late DateTime? _givenOn = _task == null
      ? dayOf(DateTime.now())
      : _task.givenOn;
  late DateTime? _dueAt = _task?.dueAt;
  late String _priority = _task?.priority ?? 'medium';
  late final ReminderItem? _reminder = _task == null
      ? null
      : widget.controller.reminderOf(_task.id);
  late DateTime? _remindAt = _reminder?.nextTime;
  String? _problem;
  bool _isSaving = false;

  TasksController get _controller => widget.controller;
  bool get _isStep => _task?.parentTaskId != null;
  bool get _isTodo => _kind != 'task';

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _newStep.dispose();
    super.dispose();
  }

  Future<void> _pickCourse() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _CourseSheet(courses: _controller.courses, selected: _course),
    );
    if (picked != null && mounted) {
      setState(() => _course = picked);
    }
  }

  /// Lets the user choose one of [options], given as value and label.
  Future<String?> _pickOption(
    Map<String, String> options,
    String selected,
  ) => showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final MapEntry(key: value, value: label) in options.entries)
              AppRow(
                key: Key('option_$value'),
                title: label,
                trailing: value == selected
                    ? Icon(
                        LucideIcons.check,
                        size: 20,
                        color: context.jarvis.brandAccent,
                      )
                    : null,
                keepsTrailing: true,
                onTap: () => Navigator.of(context).pop(value),
              ),
          ],
        ),
      ),
    ),
  );

  Future<void> _pickPriority() async {
    final picked = await _pickOption({
      for (final priority in taskPriorities.reversed)
        priority: taskPriorityLabel(priority),
    }, _priority);
    if (picked != null && mounted) {
      setState(() => _priority = picked);
    }
  }

  Future<void> _pickWhen() async {
    final picked = await _pickOption({
      'todo': tr('Today', 'Hari ini'),
      'someday': tr('Someday', 'Lain kali'),
    }, _kind);
    if (picked != null && mounted) {
      setState(() => _kind = picked);
    }
  }

  Future<void> _pickGiven() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _givenOn ?? now,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null && mounted) {
      setState(() => _givenOn = picked);
    }
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final picked = await pickLocalDateTime(
      context,
      current: _dueAt,
      proposed: DateTime(now.year, now.month, now.day, 23, 59),
      pastRange: const Duration(days: 365),
    );
    if (picked != null && mounted) {
      setState(() => _dueAt = picked);
    }
  }

  Future<void> _pickReminder() async {
    final picked = await pickLocalDateTime(
      context,
      current: _remindAt,
      pastRange: Duration.zero,
    );
    if (picked != null && mounted) {
      setState(() {
        _remindAt = picked;
        _problem = null;
      });
    }
  }

  void _addStep() {
    final title = _newStep.text.trim();
    if (title.isNotEmpty) {
      setState(() => _steps.add(title));
      _newStep.clear();
    }
  }

  String? get _noteText {
    final text = _note.text.trim();
    return text.isEmpty ? null : text;
  }

  /// The fields that differ from [task]; emptied ones are null.
  Map<String, dynamic> _changes(TaskItem task) {
    final given = _givenOn;
    return {
      if (_title.text.trim() != task.title) 'title': _title.text.trim(),
      if (_note.text != (task.description ?? '') &&
          _noteText != task.description)
        'description': _noteText,
      if (_kind != task.kind) 'kind': _kind,
      if (_course != task.projectTag) 'project_tag': _course,
      if (_priority != task.priority) 'priority': _priority,
      if (_dueAt != task.dueAt) 'due_at': _dueAt?.toUtc().toIso8601String(),
      if (given != task.givenOn)
        'given_on': given == null ? null : dateOnly(given),
    };
  }

  /// Whether the reminder is as the user set it.
  Future<bool> _saveReminder(TaskItem saved) async {
    final reminder = _reminder;
    final time = _remindAt;
    if (reminder == null) {
      return time == null ||
          await _controller.createReminder(
                title: saved.title,
                remindAt: time,
                taskId: saved.id,
              ) !=
              null;
    }
    if (time == null) {
      return _controller.deleteReminder(reminder.id);
    }
    final changes = {
      if (saved.title != reminder.title && reminder.title == _task?.title)
        'title': saved.title,
      if (time != reminder.nextTime)
        'remind_at': time.toUtc().toIso8601String(),
    };
    return changes.isEmpty ||
        await _controller.updateReminder(reminder.id, changes) != null;
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final title = _title.text.trim();
    final time = _remindAt;
    final isNewTime = time != null && time != _reminder?.nextTime;
    final problem = title.isEmpty
        ? tr('Write a title', 'Tulis judulnya')
        : isNewTime && !time.isAfter(DateTime.now())
        ? tr(
            'Choose a time in the future for the reminder',
            'Pilih waktu pengingat yang akan datang',
          )
        : null;
    setState(() {
      _problem = problem;
      _isSaving = problem == null;
    });
    if (problem != null) {
      return;
    }
    // A step that is typed but not added yet belongs to the task too.
    _addStep();
    final messenger = ScaffoldMessenger.of(context);
    final onSaved = widget.onSaved;
    final task = _task;
    final changes = task == null ? null : _changes(task);
    final saved = task == null
        ? await _controller.createTask(
            title: title,
            kind: _kind,
            description: _note.text,
            priority: _isTodo ? 'medium' : _priority,
            dueAt: _isTodo ? null : _dueAt,
            projectTag: _isTodo ? null : _course,
            givenOn: _isTodo ? null : _givenOn,
          )
        : changes!.isEmpty
        ? task
        : await _controller.updateTask(task.id, changes);
    if (saved == null) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _problem =
              _controller.errorMessage ??
              tr('Saving failed', 'Gagal menyimpan');
        });
      }
      return;
    }
    onSaved?.call(saved);
    var isComplete = true;
    if (!_isTodo) {
      for (final step in _steps) {
        isComplete &=
            await _controller.createTask(title: step, parentTaskId: saved.id) !=
            null;
      }
    }
    isComplete &= await _saveReminder(saved);
    if (!isComplete) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Saved, but not everything: ',
              'Tersimpan, tetapi belum semuanya: ',
            ) +
                (_controller.errorMessage ?? ''),
          ),
        ),
      );
    }
    if (mounted) {
      closeSheet(context);
    }
  }

  Future<void> _remove(TaskItem task) async {
    final isSure = await confirmDelete(
      context,
      kind: _isStep
          ? tr('step', 'langkah')
          : _isTodo
          ? 'to-do'
          : tr('task', 'tugas'),
      name: task.title,
    );
    if (!isSure || !mounted) {
      return;
    }
    final reminder = _reminder;
    final isGone = await _controller.deleteTask(task.id);
    if (isGone && reminder != null) {
      await _controller.deleteReminder(reminder.id);
    }
    if (!mounted) {
      return;
    }
    if (isGone) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _problem = _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = _task;
    final problem = _problem;
    return SubPage(
      title: task == null
          ? tr('Write down', 'Catat baru')
          : _isStep
          ? tr('Edit step', 'Ubah langkah')
          : _isTodo
          ? tr('Edit to-do', 'Ubah to-do')
          : tr('Edit task', 'Ubah tugas'),
      actions: [
        if (task != null)
          IconButton(
            key: const Key('task_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: _isSaving ? null : () => _remove(task),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: MainButton(
        key: const Key('task_save'),
        label: tr('Save', 'Simpan'),
        isBusy: _isSaving,
        onPressed: _save,
      ),
      children: [
        if (!_isStep)
          SegmentBar(
            segments: [
              (key: const Key('task_kind_task'), label: tr('Task', 'Tugas')),
              (key: const Key('task_kind_todo'), label: 'To-do'),
            ],
            selected: _isTodo ? 1 : 0,
            onSelect: (index) => setState(
              () => _kind = index == 0
                  ? 'task'
                  : _isTodo
                  ? _kind
                  : 'todo',
            ),
          ),
        AppCard(
          title: tr('Title', 'Judul'),
          children: [
            CardField(
              key: const Key('task_title'),
              controller: _title,
              autofocus: task == null,
              maxLength: 255,
              maxLines: null,
              fontSize: 18,
              hint: _isTodo
                  ? tr('Buy milk', 'Beli susu')
                  : tr('Lab report', 'Laporan praktikum'),
            ),
          ],
        ),
        if (problem != null)
          Semantics(
            liveRegion: true,
            child: Text(
              problem,
              key: const Key('task_problem'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.jarvis.semanticDanger,
              ),
            ),
          ),
        if (!_isStep) _buildValues(),
        if (task == null && !_isTodo) _buildSteps(),
        if (!_isTodo || (task?.description ?? '').isNotEmpty)
          AppCard(
            title: tr('Note', 'Catatan'),
            children: [
              CardField(
                key: const Key('task_note'),
                controller: _note,
                maxLines: null,
                hint: tr('What to remember', 'Hal yang perlu diingat'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildValues() {
    final course = _course?.trim() ?? '';
    final given = _givenOn;
    final due = _dueAt;
    final time = _remindAt;
    final none = tr('None', 'Belum ada');
    return AppCard(
      children: [
        if (_isTodo)
          ValueRow(
            key: const Key('todo_when'),
            icon: LucideIcons.calendarDays,
            label: tr('When', 'Kapan'),
            value: _kind == 'someday'
                ? tr('Someday', 'Lain kali')
                : tr('Today', 'Hari ini'),
            onTap: _pickWhen,
          )
        else ...[
          ValueRow(
            key: const Key('task_course'),
            icon: LucideIcons.graduationCap,
            label: tr('Course', 'Mata kuliah'),
            value: none,
            valueWidget: course.isEmpty
                ? null
                : HueTag(course, courseHue(course)),
            onTap: _pickCourse,
            onClear: course.isEmpty
                ? null
                : () => setState(() => _course = null),
          ),
          ValueRow(
            key: const Key('task_given'),
            icon: LucideIcons.calendarPlus,
            label: tr('Given', 'Diberikan'),
            value: given == null ? none : formatDay(given),
            onTap: _pickGiven,
          ),
          ValueRow(
            key: const Key('task_due'),
            icon: LucideIcons.calendarDays,
            label: tr('Deadline', 'Tenggat'),
            value: due == null ? none : formatRelativeDateTime(due),
            onTap: _pickDue,
            onClear: due == null ? null : () => setState(() => _dueAt = null),
          ),
          ValueRow(
            key: const Key('task_priority'),
            icon: LucideIcons.flag,
            label: tr('Priority', 'Prioritas'),
            value: taskPriorityLabel(_priority),
            onTap: _pickPriority,
          ),
        ],
        ValueRow(
          key: const Key('task_reminder'),
          icon: LucideIcons.bell,
          label: tr('Reminder', 'Pengingat'),
          value: time == null ? none : formatRelativeDateTime(time),
          onTap: _pickReminder,
          onClear: time == null ? null : () => setState(() => _remindAt = null),
        ),
      ],
    );
  }

  Widget _buildSteps() => AppCard(
    title: tr('Steps', 'Langkah'),
    children: [
      for (final (index, step) in _steps.indexed)
        AppRow(
          minHeight: 48,
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
          title: step,
          keepsTrailing: true,
          trailing: IconButton(
            tooltip: '${tr('Remove', 'Hapus')} $step',
            onPressed: () => setState(() => _steps.removeAt(index)),
            icon: const Icon(LucideIcons.x, size: 18),
          ),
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

/// Chooses one of the courses in use, or writes a new one.
class _CourseSheet extends StatefulWidget {
  const _CourseSheet({required this.courses, required this.selected});

  final List<String> courses;
  final String? selected;

  @override
  State<_CourseSheet> createState() => _CourseSheetState();
}

class _CourseSheetState extends State<_CourseSheet> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _useNew() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      return;
    }
    // The same name in other letters is the same course.
    final known = widget.courses.where(
      (course) => course.toLowerCase() == name.toLowerCase(),
    );
    Navigator.of(context).pop(known.firstOrNull ?? name);
  }

  @override
  Widget build(BuildContext context) => TasksSheetBody(
    children: [
      Text(
        tr('Course', 'Mata kuliah'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final course in widget.courses)
            ChoicePill(
              key: Key('course_$course'),
              label: course,
              isSelected: course == widget.selected,
              onTap: () => Navigator.of(context).pop(course),
            ),
        ],
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('course_new'),
        controller: _name,
        maxLength: 100,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          counterText: '',
          labelText: tr('Other course', 'Mata kuliah lain'),
          suffixIcon: IconButton(
            key: const Key('course_use'),
            tooltip: tr('Use', 'Pakai'),
            onPressed: _useNew,
            icon: const Icon(LucideIcons.check),
          ),
        ),
        onSubmitted: (_) => _useNew(),
      ),
    ],
  );
}
