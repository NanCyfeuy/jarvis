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
  });

  final WorkoutsController controller;
  final List<String> chosen;

  @override
  State<ExercisePickerScreen> createState() => _ExercisePickerScreenState();
}

class _ExercisePickerScreenState extends State<ExercisePickerScreen> {
  // Keeps the order in which they were chosen.
  late final Set<String> _chosen = {...widget.chosen};

  void _toggle(String id) => setState(
    () => _chosen.contains(id) ? _chosen.remove(id) : _chosen.add(id),
  );

  Future<void> _create() async {
    final created = await Navigator.of(context).push(
      MaterialPageRoute<Exercise>(
        builder: (_) => ExerciseFormScreen(controller: widget.controller),
      ),
    );
    if (created != null && mounted) {
      setState(() => _chosen.add(created.id));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      return ListPage(
        title: tr('Choose exercises', 'Pilih gerakan'),
        button: MainButton(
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
              for (final exercise in widget.controller.exercises)
                Semantics(
                  button: true,
                  checked: _chosen.contains(exercise.id),
                  child: AppRow(
                    key: Key('picker_${exercise.id}'),
                    minHeight: 60,
                    leading: CircleMark(
                      _chosen.contains(exercise.id)
                          ? CircleFill.full
                          : CircleFill.empty,
                    ),
                    title: exercise.name,
                    subtitle: exercise.muscles.map(muscleName).join(', '),
                    onTap: () => _toggle(exercise.id),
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
