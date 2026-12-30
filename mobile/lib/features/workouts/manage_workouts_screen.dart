import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import '../habits/habit_labels.dart';
import 'example_plan_screen.dart';
import 'exercise_detail_screen.dart';
import 'exercise_form_screen.dart';
import 'workout_form_screen.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// All workouts in their order, and all exercises.
class ManageWorkoutsScreen extends StatelessWidget {
  const ManageWorkoutsScreen({super.key, required this.controller});

  final WorkoutsController controller;

  void _open(BuildContext context, Widget page) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _move(BuildContext context, int from, int to) async {
    final messenger = ScaffoldMessenger.of(context);
    if (from != to && !await controller.moveWorkout(from, to)) {
      messenger.showSnackBar(
        SnackBar(content: Text(controller.writeError ?? '')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final workouts = controller.workouts;
      return SubPage(
        title: tr('Manage workouts', 'Atur latihan'),
        children: [
          AppCard(
            title: tr('Workouts', 'Latihan'),
            children: [
              if (workouts.isNotEmpty)
                ReorderableRows(
                  count: workouts.length,
                  onMove: (from, to) => _move(context, from, to),
                  rowBuilder: (index, handle) {
                    final workout = workouts[index];
                    return AppRow(
                      key: Key('manage_workout_${workout.id}'),
                      minHeight: 60,
                      padding: const EdgeInsets.fromLTRB(16, 6, 5, 6),
                      title: workout.name,
                      subtitle: [
                        if (workout.weekdays.isNotEmpty)
                          formatWeekdays(workout.weekdays),
                        formatExerciseCount(workout.exercises.length),
                      ].join(' · '),
                      onTap: () => _open(
                        context,
                        WorkoutFormScreen(
                          controller: controller,
                          workout: workout,
                        ),
                      ),
                      trailing: handle,
                      keepsTrailing: true,
                    );
                  },
                )
              else
                AppRow(
                  key: const Key('manage_example'),
                  minHeight: 52,
                  leading: const Icon(LucideIcons.listChecks, size: 22),
                  title: tr('See an example plan', 'Lihat contoh rencana'),
                  onTap: () => _open(
                    context,
                    ExamplePlanScreen(controller: controller),
                  ),
                ),
              AddRow(
                key: const Key('manage_add_workout'),
                label: tr('New workout', 'Latihan baru'),
                onTap: () =>
                    _open(context, WorkoutFormScreen(controller: controller)),
              ),
            ],
          ),
          AppCard(
            title: tr('Exercises', 'Gerakan'),
            children: [
              for (final exercise in controller.exercises)
                AppRow(
                  key: Key('manage_exercise_${exercise.id}'),
                  title: exercise.name,
                  subtitle: [
                    if (exercise.muscles.isNotEmpty)
                      exercise.muscles.map(muscleName).join(', '),
                    if (exercise.perSide) tr('per side', 'per sisi'),
                  ].join(' · '),
                  trailing: MutedText(
                    formatTarget(
                      exercise.target,
                      unit: exercise.unit,
                      perSide: false,
                    ),
                  ),
                  onTap: () => _open(
                    context,
                    ExerciseDetailScreen(
                      controller: controller,
                      exerciseId: exercise.id,
                    ),
                  ),
                ),
              AddRow(
                key: const Key('manage_add_exercise'),
                label: tr('New exercise', 'Gerakan baru'),
                onTap: () =>
                    _open(context, ExerciseFormScreen(controller: controller)),
              ),
            ],
          ),
          EmptyText(
            tr(
              'Your workouts are not sent to the AI, so $assistantName cannot see '
                  'them in the chat.',
              'Data olahraga Anda tidak dikirim ke AI, jadi $assistantName tidak bisa '
                  'melihatnya di chat.',
            ),
          ),
        ],
      );
    },
  );
}
