import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/weekday_picker.dart';
import '../habits/habit_labels.dart';
import 'exercise_picker_screen.dart';
import 'moves_card.dart';
import 'warm_up_lists.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// Adds a workout, or changes [workout].
class WorkoutFormScreen extends StatefulWidget {
  const WorkoutFormScreen({super.key, required this.controller, this.workout});

  final WorkoutsController controller;
  final Workout? workout;

  @override
  State<WorkoutFormScreen> createState() => _WorkoutFormScreenState();
}

class _WorkoutFormScreenState extends State<WorkoutFormScreen> {
  static const _firstRemindTime = '17:00';

  late final TextEditingController _name = TextEditingController(
    text: widget.workout?.name,
  );
  late final Set<int> _weekdays = {...?widget.workout?.weekdays};
  late String? _remindTime = widget.workout?.remindTime;
  late List<PlannedExercise> _exercises = [...?widget.workout?.exercises];
  late List<WorkoutMove> _warmUp = [...?widget.workout?.warmUp];
  late List<WorkoutMove> _coolDown = [...?widget.workout?.coolDown];
  String? _problem;

  WorkoutsController get _controller => widget.controller;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final [hour, minute] = (_remindTime ?? _firstRemindTime)
        .split(':')
        .map(int.parse)
        .toList();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: hour, minute: minute),
    );
    if (picked != null && mounted) {
      String two(int number) => '$number'.padLeft(2, '0');
      setState(
        () => _remindTime = '${two(picked.hour)}:${two(picked.minute)}',
      );
    }
  }

  Future<void> _pickExercises() async {
    final ids = await Navigator.of(context).push(
      MaterialPageRoute<List<String>>(
        builder: (_) => ExercisePickerScreen(
          controller: _controller,
          chosen: [for (final item in _exercises) item.exerciseId],
        ),
      ),
    );
    if (ids == null || !mounted) {
      return;
    }
    final targets = {
      for (final item in _exercises) item.exerciseId: item.target,
    };
    setState(
      () => _exercises = [
        for (final id in ids) (exerciseId: id, target: targets[id]),
      ],
    );
  }

  /// Ready lists for the muscles of the chosen exercises.
  void _fillParts() {
    final ready = readyMoves([
      for (final item in _exercises)
        ...?_controller.exerciseById(item.exerciseId)?.muscles,
    ]);
    setState(() {
      _warmUp = ready.warmUp;
      _coolDown = ready.coolDown;
    });
  }

  Future<void> _changeTarget(int index, Exercise exercise) async {
    final item = _exercises[index];
    final choice = await showModalBottomSheet<({WorkoutTarget? target})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _TargetSheet(exercise: exercise, own: item.target),
    );
    if (choice != null && mounted) {
      setState(
        () => _exercises[index] = (
          exerciseId: item.exerciseId,
          target: choice.target,
        ),
      );
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(
        () => _problem = tr('Give the workout a name.', 'Isi nama latihannya.'),
      );
      return;
    }
    final isStored = await _controller.saveWorkout({
      'name': name,
      'weekdays': _weekdays.toList()..sort(),
      'remind_time': _remindTime,
      'exercises': [
        for (final item in _exercises)
          // One that was deleted in the meantime is left out.
          if (_controller.exerciseById(item.exerciseId) != null)
            {
              'exercise_id': item.exerciseId,
              'target': item.target?.toJson(),
            },
      ],
      'warm_up': [for (final move in _warmUp) move.toJson()],
      'cool_down': [for (final move in _coolDown) move.toJson()],
    }, id: widget.workout?.id);
    _finish(isStored);
  }

  Future<void> _remove(Workout workout) async {
    final confirmed = await confirmLoss(
      context,
      title: tr('Delete this workout?', 'Hapus latihan ini?'),
      text: tr(
        'The exercises of “${workout.name}” and what you did before stay.',
        'Gerakan di “${workout.name}” dan hasil yang sudah dicatat tetap ada.',
      ),
      action: tr('Delete', 'Hapus'),
    );
    if (confirmed) {
      _finish(await _controller.removeWorkout(workout.id));
    }
  }

  void _finish(bool succeeded) {
    if (!mounted) {
      return;
    }
    if (succeeded) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _controller.writeError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final workout = widget.workout;
    final time = _remindTime;
    final problem = _problem;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => SubPage(
        title: workout == null
            ? tr('New workout', 'Latihan baru')
            : tr('Edit workout', 'Ubah latihan'),
        actions: [
          if (workout != null)
            IconButton(
              key: const Key('workout_delete'),
              tooltip: tr('Delete', 'Hapus'),
              onPressed: () => _remove(workout),
              icon: const Icon(LucideIcons.trash2, size: 22),
            ),
          const SizedBox(width: 4),
        ],
        button: MainButton(
          key: const Key('workout_save'),
          label: tr('Save', 'Simpan'),
          isBusy: _controller.isSaving,
          onPressed: _save,
        ),
        children: [
          AppCard(
            title: tr('Name', 'Nama'),
            children: [
              CardField(
                key: const Key('workout_name'),
                controller: _name,
                autofocus: workout == null,
                maxLength: 60,
                fontSize: 18,
                hint: tr('Upper body', 'Badan atas'),
              ),
            ],
          ),
          AppCard(
            title: tr('Days', 'Hari'),
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  WeekdayPicker(
                    keyPrefix: 'workout_weekday',
                    selected: _weekdays,
                    onTap: (weekday) => setState(
                      () => _weekdays.contains(weekday)
                          ? _weekdays.remove(weekday)
                          : _weekdays.add(weekday),
                    ),
                  ),
                  if (_weekdays.isEmpty)
                    EmptyText(
                      tr(
                        'Without a fixed day you start it when you want.',
                        'Tanpa hari tetap, Anda memulainya kapan saja.',
                      ),
                    ),
                ],
              ),
              AppRow(
                key: const Key('workout_remind_time'),
                minHeight: 64,
                leading: const Icon(LucideIcons.bell, size: 22),
                title: tr('Reminder', 'Pengingat'),
                subtitle: time == null
                    ? tr('Off', 'Mati')
                    : _weekdays.isEmpty
                    ? tr(
                        'Rings once you choose a day',
                        'Berbunyi setelah Anda memilih hari',
                      )
                    : tr('At ', 'Pukul ') + formatRemindTime(time),
                onTap: _pickTime,
                keepsTrailing: true,
                trailing: Switch(
                  key: const Key('workout_remind_switch'),
                  value: time != null,
                  onChanged: (isOn) => isOn
                      ? _pickTime()
                      : setState(() => _remindTime = null),
                ),
              ),
            ],
          ),
          AppCard(
            title: tr('Exercises', 'Gerakan'),
            children: [
              if (_exercises.isNotEmpty)
                ReorderableRows(
                  count: _exercises.length,
                  onMove: (from, to) => setState(
                    () => _exercises.insert(to, _exercises.removeAt(from)),
                  ),
                  rowBuilder: _buildExercise,
                ),
              AddRow(
                key: const Key('workout_add_exercises'),
                label: tr('Add or remove exercises', 'Tambah atau kurangi gerakan'),
                onTap: _pickExercises,
              ),
            ],
          ),
          if (_warmUp.isEmpty && _coolDown.isEmpty)
            OutlinedButton(
              key: const Key('workout_fill_parts'),
              onPressed: _fillParts,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              child: Text(
                tr(
                  'Add warm-up and cool-down',
                  'Tambah pemanasan dan pendinginan',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          MovesCard(
            part: WorkoutPart.warmUp,
            moves: _warmUp,
            onChanged: (moves) => setState(() => _warmUp = moves),
          ),
          MovesCard(
            part: WorkoutPart.coolDown,
            moves: _coolDown,
            onChanged: (moves) => setState(() => _coolDown = moves),
          ),
          if (problem != null)
            ProblemText(problem, key: const Key('workout_problem')),
        ],
      ),
    );
  }

  Widget _buildExercise(int index, Widget handle) {
    final item = _exercises[index];
    final exercise = _controller.exerciseById(item.exerciseId);
    return AppRow(
      key: Key('workout_exercise_${item.exerciseId}'),
      minHeight: 60,
      padding: const EdgeInsets.fromLTRB(16, 6, 5, 6),
      title: exercise?.name ?? tr('Deleted exercise', 'Gerakan terhapus'),
      subtitle: exercise == null
          ? null
          : [
              formatTarget(
                item.target ?? exercise.target,
                unit: exercise.unit,
                perSide: exercise.perSide,
              ),
              if (item.target != null)
                tr('only in this workout', 'khusus latihan ini'),
            ].join(' · '),
      onTap: exercise == null ? null : () => _changeTarget(index, exercise),
      trailing: handle,
      keepsTrailing: true,
    );
  }
}

/// Gives an exercise another target in one workout.
class _TargetSheet extends StatefulWidget {
  const _TargetSheet({required this.exercise, required this.own});

  final Exercise exercise;
  final WorkoutTarget? own;

  @override
  State<_TargetSheet> createState() => _TargetSheetState();
}

class _TargetSheetState extends State<_TargetSheet> {
  late WorkoutTarget _target = widget.own ?? widget.exercise.target;

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final textTheme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(exercise.name, style: textTheme.titleLarge),
          Text(
            tr('Target in this workout', 'Target di latihan ini'),
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TargetFields(
            target: _target,
            unit: exercise.unit,
            onChanged: (target) => setState(() => _target = target),
          ),
          const SizedBox(height: 16),
          MainButton(
            key: const Key('target_use'),
            label: tr('Use this target', 'Pakai target ini'),
            onPressed: () => Navigator.of(context).pop((target: _target)),
          ),
          TextButton(
            key: const Key('target_reset'),
            onPressed: () => Navigator.of(context).pop((target: null)),
            child: Text(
              tr(
                'Use the usual one: ${_usual(exercise)}',
                'Pakai yang biasa: ${_usual(exercise)}',
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  static String _usual(Exercise exercise) => formatTarget(
    exercise.target,
    unit: exercise.unit,
    perSide: exercise.perSide,
  );
}
