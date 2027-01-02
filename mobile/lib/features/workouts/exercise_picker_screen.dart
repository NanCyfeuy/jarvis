import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'exercise_form_screen.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// Chooses the exercises of a workout. Closes with their ids: [chosen] in its
/// order, then the new ones.
class ExercisePickerScreen extends StatefulWidget {
  const ExercisePickerScreen({
    super.key,
    required this.controller,
    required this.chosen,
    this.swapFor,
    this.taken,
  });

  final WorkoutsController controller;
  final List<String> chosen;

  /// Set to choose one exercise in the place of this one: those of [taken] are
  /// left out, those for the same muscles come first, and a touch closes.
  final Exercise? swapFor;
  final Set<String>? taken;

  @override
  State<ExercisePickerScreen> createState() => _ExercisePickerScreenState();
}

class _ExercisePickerScreenState extends State<ExercisePickerScreen> {
  // Keeps the order in which they were chosen.
  late final Set<String> _chosen = {...widget.chosen};

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );

  bool get _isSwap => widget.taken != null;

  List<Exercise> get _offered {
    final all = widget.controller.exercises;
    if (!_isSwap) {
      return all;
    }
    final muscles = {...?widget.swapFor?.muscles};
    final left = all.where((exercise) => !widget.taken!.contains(exercise.id));
    return [
      ...left.where((exercise) => exercise.muscles.any(muscles.contains)),
      ...left.where((exercise) => !exercise.muscles.any(muscles.contains)),
    ];
  }

  Future<void> _create() async {
    final created = await Navigator.of(context).push(
      MaterialPageRoute<Exercise>(
        builder: (_) => ExerciseFormScreen(controller: widget.controller),
      ),
    );
    if (created != null && mounted) {
      if (_isSwap) {
        Navigator.of(context).pop([created.id]);
      } else {
        setState(() => _chosen.add(created.id));
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      return ListPage(
        title: _isSwap
            ? tr('Swap for today', 'Ganti untuk hari ini')
            : tr('Choose exercises', 'Pilih gerakan'),
        button: _isSwap ? null : MainButton(
          key: const Key('picker_done'),
          label: tr(
            'Use ${formatExerciseCount(_chosen.length)}',
            'Pakai ${formatExerciseCount(_chosen.length)}',
          ),
          onPressed: () => Navigator.of(context).pop(_chosen.toList()),
        ),
        children: [
          AppCard(
            isPlain: true,
            children: [
              for (final exercise in _offered)
                Semantics(
                  button: true,
                  checked: _chosen.contains(exercise.id),
                  child: AppRow(
                    key: Key('picker_${exercise.id}'),
                    minHeight: 60,
                    leading: _isSwap ? null : CircleMark(
                      _chosen.contains(exercise.id)
                          ? CircleFill.full
                          : CircleFill.empty,
                    ),
                    title: exercise.name,
                    subtitle: exercise.muscles.map(muscleName).join(', '),
                    onTap: () => _isSwap
                        ? Navigator.of(context).pop([exercise.id])
                        : _toggle(exercise.id),
                  ),
                ),
              AddRow(
                key: const Key('picker_create'),
                label: tr('New exercise', 'Gerakan baru'),
                onTap: _create,
              ),
            ],
          ),
        ],
      );
    },
  );
}
