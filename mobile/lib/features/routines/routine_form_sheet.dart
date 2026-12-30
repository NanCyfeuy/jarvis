import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../home/home_controller.dart';
import '../tasks/tasks_format.dart';
import 'routine_history_sheet.dart';
import 'routine_labels.dart';

/// Creates a routine, or edits [routine] when one is given.
class RoutineFormSheet extends StatefulWidget {
  const RoutineFormSheet({super.key, required this.controller, this.routine});

  final HomeController controller;
  final RoutineItem? routine;

  @override
  State<RoutineFormSheet> createState() => _RoutineFormSheetState();
}

class _RoutineFormSheetState extends State<RoutineFormSheet> {
  static final RegExp _scheduleTimePattern = RegExp(
    r'^([01]\d|2[0-3]):[0-5]\d$',
  );

  static List<(String, String, String)> get _titleFields =>
      <(String, String, String)>[
        ('propose_task', 'task_title_field', tr('Task title', 'Judul tugas')),
        ('propose_reminder', 'reminder_title_field', tr('Reminder title', 'Judul pengingat')),
      ];

  late final TextEditingController _nameController;
  late final TextEditingController _timeController;
  final Map<String, TextEditingController> _titleControllers =
      <String, TextEditingController>{};
  late final Set<String> _selectedSteps;
  late final Set<int> _days;
  late String _triggerType;
  // Where to scroll to when a field is refused.
  final GlobalKey _nameKey = GlobalKey();
  final GlobalKey _stepsKey = GlobalKey();
  final GlobalKey _timeKey = GlobalKey();
  final GlobalKey _daysKey = GlobalKey();
  String? _nameError;
  String? _stepsError;
  String? _timeError;
  String? _daysError;
  String? _saveError;
  bool _routineGone = false;
  bool _submitting = false;

  bool get _isEditing => widget.routine != null;

  String get _prefix => _isEditing ? 'edit_routine_' : 'create_routine_';

  List<RoutineStepItem> get _originalSteps =>
      widget.routine?.steps ?? const <RoutineStepItem>[];

  @override
  void initState() {
    super.initState();
    final routine = widget.routine;
    _nameController = TextEditingController(text: routine?.name ?? '');
    _timeController = TextEditingController(
      text: routine?.scheduleTime ?? '08:00',
    );
    _triggerType = routine?.triggerType ?? 'manual';
    _days = effectiveRoutineDays(routine?.scheduleDays);
    _selectedSteps = routine == null
        ? <String>{'summarize_tasks'}
        : routine.steps.map((step) => step.stepType).toSet();
    for (final (stepType, _, _) in _titleFields) {
      _titleControllers[stepType] = TextEditingController(
        text: _storedTitle(stepType),
      );
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _timeController.dispose();
    for (final controller in _titleControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  int _countOf(String stepType) =>
      _originalSteps.where((step) => step.stepType == stepType).length;

  String _storedTitle(String stepType) {
    for (final step in _originalSteps) {
      if (step.stepType == stepType) {
        return step.config['title']?.toString() ?? '';
      }
    }
    return '';
  }

  /// The title typed for [stepType] when it differs from the stored one. Null
  /// when unchanged, or when several steps share the type and none is shown.
  String? _changedTitle(String stepType) {
    final controller = _titleControllers[stepType];
    if (controller == null || _countOf(stepType) > 1) {
      return null;
    }
    final typed = controller.text.trim();
    return typed == _storedTitle(stepType).trim() ? null : typed;
  }

  Map<String, dynamic> _withTitle(Map<String, dynamic> config, String? title) {
    final result = Map<String, dynamic>.of(config);
    if (title == null) {
      return result;
    }
    if (title.isEmpty) {
      result.remove('title');
    } else {
      result['title'] = title;
    }
    return result;
  }

  /// Kept steps stay in place with their settings; new ones go to the end.
  (List<RoutineStepItem>, bool) _buildSteps() {
    final known = routineStepOptions.map((option) => option.$1).toSet();
    final steps = <RoutineStepItem>[];
    var changed = false;
    for (final step in _originalSteps) {
      final type = step.stepType;
      if (known.contains(type) && !_selectedSteps.contains(type)) {
        changed = true;
        continue;
      }
      final title = _changedTitle(type);
      changed = changed || title != null;
      steps.add(
        RoutineStepItem(stepType: type, config: _withTitle(step.config, title)),
      );
    }
    for (final (type, _) in routineStepOptions) {
      if (_selectedSteps.contains(type) && _countOf(type) == 0) {
        changed = true;
        steps.add(
          RoutineStepItem(
            stepType: type,
            config: _withTitle(<String, dynamic>{}, _changedTitle(type)),
          ),
        );
      }
    }
    return (steps, changed);
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final name = _nameController.text.trim();
    final time = _timeController.text.trim();
    final isScheduled = _triggerType == 'schedule';
    final (steps, stepsChanged) = _buildSteps();

    setState(() {
      _nameError = name.isEmpty ? tr('Routine name is required.', 'Nama rutinitas wajib diisi.') : null;
      _stepsError = steps.isEmpty ? tr('Select at least one step.', 'Pilih minimal satu langkah.') : null;
      _timeError = isScheduled && !_scheduleTimePattern.hasMatch(time)
          ? tr('Enter time as HH:MM (00:00–23:59).', 'Isi jam sebagai JJ:MM (00:00–23:59).')
          : null;
      _daysError = isScheduled && _days.isEmpty
          ? tr('Select at least one day.', 'Pilih minimal satu hari.')
          : null;
      _saveError = null;
    });
    if (_nameError != null ||
        _stepsError != null ||
        _timeError != null ||
        _daysError != null) {
      _revealFirstError();
      return;
    }

    final days = _days.toList()..sort();
    final routine = widget.routine;
    final changes = <String, dynamic>{};
    if (routine != null) {
      final initialDays = effectiveRoutineDays(routine.scheduleDays);
      final daysChanged =
          initialDays.length != _days.length || !initialDays.containsAll(_days);
      if (name != routine.name) {
        changes['name'] = name;
      }
      if (_triggerType != routine.triggerType) {
        changes['trigger_type'] = _triggerType;
      }
      if (isScheduled && time != routine.scheduleTime) {
        changes['schedule_time'] = time;
      }
      if (isScheduled && daysChanged) {
        changes['schedule_days'] = days;
      }
      if (stepsChanged) {
        changes['steps'] = steps.map((step) => step.toJson()).toList();
      }
      if (changes.isEmpty) {
        closeSheet(context);
        return;
      }
    }

    setState(() => _submitting = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (routine == null) {
        final started = await widget.controller.createCustomRoutine(
          name: name,
          steps: steps,
          triggerType: _triggerType,
          scheduleTime: isScheduled ? time : null,
          scheduleDays: isScheduled ? days : null,
        );
        if (!started) {
          _showFailure(tr('Another routine is still being saved.', 'Rutinitas lain masih disimpan.'), messenger);
          return;
        }
      } else {
        await widget.controller.updateRoutine(routine.id, changes);
      }
      if (mounted) {
        closeSheet(context);
      }
    } on ApiException catch (e) {
      final gone = routine != null && e.statusCode == 404;
      _showFailure(
        gone ? tr('This routine no longer exists.', 'Rutinitas ini sudah tidak ada.') : e.message,
        messenger,
        routineGone: gone,
      );
    } catch (e) {
      _showFailure(e.toString(), messenger);
    }
  }

  void _revealFirstError() {
    final key = _nameError != null
        ? _nameKey
        : _stepsError != null
        ? _stepsKey
        : _timeError != null
        ? _timeKey
        : _daysKey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (mounted && target != null) {
        Scrollable.ensureVisible(target, alignment: 0.5);
      }
    });
  }

  /// Reports inside the sheet, or as a snack bar once it has been dismissed.
  void _showFailure(
    String message,
    ScaffoldMessengerState? messenger, {
    bool routineGone = false,
  }) {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      setState(() {
        _saveError = message;
        _routineGone = routineGone;
        _submitting = false;
      });
    } else if (messenger != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget _errorText(String message, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        message,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.semanticDanger),
      ),
    );
  }

  Widget _buildFooter() {
    final tokens = context.jarvis;
    final error = _saveError;
    // A long message scrolls, so that the button still fits above a keyboard.
    final visibleHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.min(96, visibleHeight * 0.2),
            ),
            child: SingleChildScrollView(child: _errorText(error)),
          ),
        const SizedBox(height: 14),
        FilledButton(
          key: Key('${_prefix}submit_btn'),
          onPressed: _submitting || _routineGone ? null : _submit,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.brandAccent,
            foregroundColor: tokens.brandOnAccent,
            minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
          ),
          child: _submitting
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: tokens.brandOnAccent,
                  ),
                )
              : Text(_isEditing ? tr('Save Changes', 'Simpan perubahan') : tr('Create Routine', 'Buat rutinitas')),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final routine = widget.routine;
    final isScheduled = _triggerType == 'schedule';

    return TasksSheetBody(
      footer: _buildFooter(),
      children: [
        Text(
          _isEditing ? tr('Edit Routine', 'Ubah rutinitas') : tr('New Routine', 'Rutinitas baru'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (routine != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: Key('${_prefix}history_btn'),
              onPressed: _submitting
                  ? null
                  : () => showTasksSheet(
                      context,
                      RoutineHistorySheet(
                        controller: widget.controller,
                        routineId: routine.id,
                      ),
                    ),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
              ),
              icon: const Icon(LucideIcons.history, size: 18),
              label: Text(tr('Run history', 'Riwayat')),
            ),
          ),
        const SizedBox(height: 12),
        KeyedSubtree(
          key: _nameKey,
          child: TextField(
            key: Key('${_prefix}name_field'),
            controller: _nameController,
            inputFormatters: [LengthLimitingTextInputFormatter(120)],
            decoration: InputDecoration(
              labelText: tr('Routine Name', 'Nama rutinitas'),
              hintText: tr('e.g. Friday Pulse', 'mis. Rangkuman Jumat'),
              errorText: _nameError,
              errorMaxLines: 3,
            ),
            onChanged: (_) {
              if (_nameError != null) {
                setState(() => _nameError = null);
              }
            },
          ),
        ),
        SheetSectionLabel(tr('Steps', 'Langkah')),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (stepType, label) in routineStepOptions)
              FilterChip(
                key: Key('${_prefix}step_$stepType'),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
                selected: _selectedSteps.contains(stepType),
                onSelected: _submitting
                    ? null
                    : (selected) => setState(() {
                        if (selected) {
                          _selectedSteps.add(stepType);
                          _stepsError = null;
                        } else {
                          _selectedSteps.remove(stepType);
                        }
                      }),
              ),
          ],
        ),
        if (_stepsError != null) _errorText(_stepsError!, key: _stepsKey),
        for (final (stepType, fieldKey, label) in _titleFields)
          if (_selectedSteps.contains(stepType) && _countOf(stepType) <= 1)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(
                key: Key('$_prefix$fieldKey'),
                controller: _titleControllers[stepType],
                inputFormatters: [LengthLimitingTextInputFormatter(255)],
                enabled: !_submitting,
                decoration: InputDecoration(
                  labelText: label,
                  hintText: tr('Default title', 'Judul bawaan'),
                ),
              ),
            ),
        SheetSectionLabel(tr('Trigger', 'Dijalankan')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (value, key, label) in [
              ('manual', 'trigger_manual', tr('Manual', 'Manual')),
              ('schedule', 'trigger_schedule', tr('Scheduled', 'Terjadwal')),
            ])
              ChoiceChip(
                key: Key('$_prefix$key'),
                label: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
                selected: _triggerType == value,
                onSelected: _submitting
                    ? null
                    : (_) => setState(() {
                        _triggerType = value;
                        _timeError = null;
                        _daysError = null;
                      }),
              ),
          ],
        ),
        if (isScheduled) ...[
          const SizedBox(height: 10),
          KeyedSubtree(
            key: _timeKey,
            child: TextField(
              key: Key('${_prefix}schedule_time_field'),
              controller: _timeController,
              decoration: InputDecoration(
                labelText: tr('Schedule Time (HH:MM)', 'Jam (JJ:MM)'),
                hintText: tr('24-hour clock', 'Format 24 jam'),
                errorText: _timeError,
                errorMaxLines: 3,
              ),
              onChanged: (_) {
                if (_timeError != null) {
                  setState(() => _timeError = null);
                }
              },
            ),
          ),
          SheetSectionLabel(tr('Days', 'Hari')),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var day = 0; day < routineDayNames.length; day++)
                FilterChip(
                  key: Key('${_prefix}day_$day'),
                  label: Text(routineDayNames[day]),
                  selected: _days.contains(day),
                  onSelected: _submitting
                      ? null
                      : (selected) => setState(() {
                          if (selected) {
                            _days.add(day);
                            _daysError = null;
                          } else {
                            _days.remove(day);
                          }
                        }),
                ),
            ],
          ),
          if (_daysError != null) _errorText(_daysError!, key: _daysKey),
        ],
      ],
    );
  }
}
