import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'example_plan.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// Shows a ready plan and adds it with one tap.
class ExamplePlanScreen extends StatefulWidget {
  const ExamplePlanScreen({super.key, required this.controller});

  final WorkoutsController controller;

  @override
  State<ExamplePlanScreen> createState() => _ExamplePlanScreenState();
}

class _ExamplePlanScreenState extends State<ExamplePlanScreen> {
  String? _problem;

  Future<void> _add() async {
    final isAdded = await widget.controller.addPlan(examplePlanRequest());
    if (!mounted) {
      return;
    }
    if (isAdded) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = widget.controller.writeError);
    }
  }

  @override
  Widget build(BuildContext context) {
    final exercises = exampleExercises();
    final problem = _problem;
    return ListPage(
      title: tr('Example plan', 'Contoh rencana'),
      button: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => MainButton(
          key: const Key('example_add'),
          label: tr('Use this plan', 'Pakai rencana ini'),
          isBusy: widget.controller.isSaving,
          onPressed: _add,
        ),
      ),
      children: [
        Text(
          tr(
            'Five days with exercises you can do at home. You can change '
                'everything afterwards.',
            'Lima hari dengan gerakan yang bisa dilakukan di rumah. Semuanya '
                'bisa Anda ubah nanti.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final workout in exampleWorkouts())
          AppCard(
            isPlain: true,
            title: '${weekdayName(workout.weekday)}: ${workout.name}',
            children: [
              for (final MapEntry(:key, :value) in workout.exercises.entries)
                if (exercises[key] case final exercise?)
                  AppRow(
                    minHeight: 48,
                    title: exercise.name,
                    trailing: MutedText(
                      formatTarget(
                        value ?? exercise.target,
                        unit: exercise.unit,
                        perSide: exercise.perSide,
                      ),
                    ),
                  ),
            ],
          ),
        if (problem != null)
          ProblemText(problem, key: const Key('example_problem')),
      ],
    );
  }
}
