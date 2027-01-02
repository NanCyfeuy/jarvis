import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../shared/widgets/app_ui.dart';
import 'rest_choice.dart';
import 'workout_labels.dart';
import 'workout_timer.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// Adds an exercise, or changes [exercise]. Closes with the stored one.
class ExerciseFormScreen extends StatefulWidget {
  const ExerciseFormScreen({
    super.key,
    required this.controller,
    this.exercise,
  });

  final WorkoutsController controller;
  final Exercise? exercise;

  @override
  State<ExerciseFormScreen> createState() => _ExerciseFormScreenState();
}

class _ExerciseFormScreenState extends State<ExerciseFormScreen> {
  static const _usualSeconds = WorkoutTarget(sets: 3, min: 30, max: 60);

  late final TextEditingController _name = TextEditingController(
    text: widget.exercise?.name,
  );
  late final TextEditingController _technique = TextEditingController(
    text: widget.exercise?.note,
  );
  late final Set<Muscle> _muscles = {...?widget.exercise?.muscles};
  late ExerciseUnit _unit = widget.exercise?.unit ?? ExerciseUnit.reps;
  late bool _perSide = widget.exercise?.perSide ?? false;
  late WorkoutTarget _target = widget.exercise?.target ?? WorkoutTarget.usual;
  late int? _rest = widget.exercise?.restSeconds;
  late ExerciseLoad _load = widget.exercise?.load ?? ExerciseLoad.body;
  bool _targetIsChosen = false;
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    _technique.dispose();
    super.dispose();
  }

  void _setUnit(ExerciseUnit unit) => setState(() {
    _unit = unit;
    if (widget.exercise == null && !_targetIsChosen) {
      _target = unit == ExerciseUnit.reps ? WorkoutTarget.usual : _usualSeconds;
    }
  });

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(
        () => _problem = tr(
          'Give the exercise a name.',
          'Isi nama gerakannya.',
        ),
      );
      return;
    }
    final technique = _technique.text.trim();
    final stored = await widget.controller.saveExercise({
      'name': name,
      'muscles': [
        for (final muscle in Muscle.values)
          if (_muscles.contains(muscle)) muscle.stored,
      ],
      'unit': _unit.name,
      'per_side': _perSide,
      'target': _target.toJson(),
      'note': technique.isEmpty ? null : technique,
      'rest_seconds': _rest,
      'load': _load.name,
    }, id: widget.exercise?.id);
    if (!mounted) {
      return;
    }
    if (stored != null) {
      Navigator.of(context).pop(stored);
    } else {
      setState(() => _problem = widget.controller.writeError);
    }
  }

  Future<void> _remove(Exercise exercise) async {
    final confirmed = await confirmLoss(
      context,
      title: tr('Delete this exercise?', 'Hapus gerakan ini?'),
      text: tr(
        '“${exercise.name}” leaves all your workouts. What you did before '
            'stays in the history.',
        '“${exercise.name}” hilang dari semua latihan Anda. Hasil yang sudah '
            'dicatat tetap ada di riwayat.',
      ),
      action: tr('Delete', 'Hapus'),
    );
    if (!confirmed) {
      return;
    }
    final isRemoved = await widget.controller.removeExercise(exercise.id);
    if (!mounted) {
      return;
    }
    if (isRemoved) {
      // The page of the exercise has nothing left to show.
      Navigator.of(context)
        ..pop()
        ..pop();
    } else {
      setState(() => _problem = widget.controller.writeError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final problem = _problem;
    return SubPage(
      title: exercise == null
          ? tr('New exercise', 'Gerakan baru')
          : tr('Edit exercise', 'Ubah gerakan'),
      actions: [
        if (exercise != null)
          IconButton(
            key: const Key('exercise_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(exercise),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => MainButton(
          key: const Key('exercise_save'),
          label: tr('Save', 'Simpan'),
          isBusy: widget.controller.isSaving,
          onPressed: _save,
        ),
      ),
      children: [
        AppCard(
          title: tr('Name', 'Nama'),
          children: [
            CardField(
              key: const Key('exercise_name'),
              controller: _name,
              autofocus: exercise == null,
              maxLength: 100,
              fontSize: 18,
              hint: 'Push-up',
            ),
          ],
        ),
        SegmentBar(
          segments: [
            (
              key: const Key('exercise_unit_reps'),
              label: unitName(ExerciseUnit.reps),
            ),
            (
              key: const Key('exercise_unit_seconds'),
              label: unitName(ExerciseUnit.seconds),
            ),
          ],
          selected: _unit.index,
          onSelect: (index) => _setUnit(ExerciseUnit.values[index]),
        ),
        AppCard(
          title: 'Target',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TargetFields(
                target: _target,
                unit: _unit,
                onChanged: (target) => setState(() {
                  _target = target;
                  _targetIsChosen = true;
                }),
              ),
            ),
            AppRow(
              minHeight: 64,
              title: tr('Count per side', 'Hitung per sisi'),
              subtitle: tr(
                'For each leg or arm',
                'Untuk tiap kaki atau lengan',
              ),
              onTap: () => setState(() => _perSide = !_perSide),
              keepsTrailing: true,
              trailing: Switch(
                key: const Key('exercise_per_side'),
                value: _perSide,
                onChanged: (isOn) => setState(() => _perSide = isOn),
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Load', 'Beban'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final load in ExerciseLoad.values)
                    ChoicePill(
                      key: Key('exercise_load_${load.name}'),
                      label: loadName(load),
                      isSelected: _load == load,
                      onTap: () => setState(() => _load = load),
                    ),
                ],
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Rest', 'Istirahat'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: RestChoice(
                value: _rest,
                usual: timerSettings.value.restSeconds,
                onChanged: (seconds) => setState(() => _rest = seconds),
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Trains', 'Melatih'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final muscle in Muscle.values)
                    ChoicePill(
                      key: Key('exercise_muscle_${muscle.stored}'),
                      label: muscleName(muscle),
                      isSelected: _muscles.contains(muscle),
                      onTap: () => setState(
                        () => _muscles.contains(muscle)
                            ? _muscles.remove(muscle)
                            : _muscles.add(muscle),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        AppCard(
          title: tr('Technique', 'Teknik'),
          children: [
            CardField(
              key: const Key('exercise_technique'),
              controller: _technique,
              maxLength: 1000,
              maxLines: null,
              hint: tr(
                'What to watch during the exercise',
                'Hal yang perlu dijaga saat melakukannya',
              ),
            ),
          ],
        ),
        if (problem != null)
          ProblemText(problem, key: const Key('exercise_problem')),
      ],
    );
  }
}
