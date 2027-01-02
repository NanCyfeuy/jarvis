import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'exercise_detail_screen.dart';
import 'session_summary_screen.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';
import 'workouts_view.dart';

/// What was done in one training.
class SessionDetailScreen extends StatelessWidget {
  const SessionDetailScreen({
    super.key,
    required this.controller,
    required this.sessionId,
  });

  final WorkoutsController controller;
  final String sessionId;

  Future<void> _remove(BuildContext context, WorkoutSession session) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await confirmLoss(
      context,
      title: tr('Delete this training?', 'Hapus catatan latihan ini?'),
      text: tr(
        'What you did on ${formatLongDay(session.day)} is deleted.',
        'Hasil latihan ${formatLongDay(session.day)} akan terhapus.',
      ),
      action: tr('Delete', 'Hapus'),
    );
    if (!confirmed) {
      return;
    }
    if (await controller.removeSession(session.id)) {
      navigator.pop();
    } else {
      messenger.showSnackBar(
        SnackBar(content: Text(controller.writeError ?? '')),
      );
    }
  }

  String _result(WorkoutEntry entry) => formatSets(
    entry.setResults,
    unit: entry.unit,
    perSide: entry.perSide,
    load: loadOfEntry(entry, controller.exerciseById(entry.exerciseId)),
  );

  bool _isLong(WorkoutEntry entry) {
    final text = _result(entry);
    return text.contains(',') || text.contains('kg');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final session = controller.sessions
          .where((session) => session.id == sessionId)
          .firstOrNull;
      if (session == null) {
        return SubPage(
          title: tr('Training', 'Latihan'),
          children: [
            EmptyText(
              tr(
                'This training no longer exists.',
                'Catatan latihan ini sudah tidak ada.',
              ),
            ),
          ],
        );
      }
      final workout = controller.workoutById(session.workoutId);
      final note = session.note;
      return ListPage(
        title: session.workoutName,
        actions: [
          IconButton(
            key: const Key('session_summary'),
            tooltip: tr('Summary', 'Ringkasan'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SessionSummaryScreen(
                  controller: controller,
                  session: session,
                ),
              ),
            ),
            icon: const Icon(LucideIcons.chartColumn, size: 22),
          ),
          if (workout != null)
            IconButton(
              key: const Key('session_edit'),
              tooltip: tr('Edit', 'Ubah'),
              onPressed: () => openWorkoutSession(
                context,
                controller,
                workout,
                day: session.day,
              ),
              icon: const Icon(LucideIcons.pencil, size: 22),
            ),
          IconButton(
            key: const Key('session_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(context, session),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
          const SizedBox(width: 4),
        ],
        children: [
          Fact(
            formatLongDay(session.day),
            formatSessionResult(session),
            isLead: true,
          ),
          if (session.partsDone.contains(WorkoutPart.warmUp))
            const _DonePart(WorkoutPart.warmUp),
          AppCard(
            isPlain: true,
            title: tr('Exercises', 'Gerakan'),
            children: [
              for (final entry in session.entries)
                AppRow(
                  title: entry.name,
                  // Sets that differ take a line of their own.
                  subtitle: _isLong(entry)
                      ? [_result(entry), ?entry.note].join('\n')
                      : entry.note,
                  trailing: _isLong(entry)
                      ? null
                      : Text(
                          _result(entry),
                          textAlign: TextAlign.end,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                  onTap: controller.exerciseById(entry.exerciseId) == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => ExerciseDetailScreen(
                              controller: controller,
                              exerciseId: entry.exerciseId!,
                            ),
                          ),
                        ),
                ),
            ],
          ),
          if (session.partsDone.contains(WorkoutPart.coolDown))
            const _DonePart(WorkoutPart.coolDown),
          if (note != null)
            AppCard(title: tr('Note', 'Catatan'), children: [EmptyText(note)]),
        ],
      );
    },
  );
}

/// A warm-up or cool-down that was done.
class _DonePart extends StatelessWidget {
  const _DonePart(this.part);

  final WorkoutPart part;

  @override
  Widget build(BuildContext context) => AppCard(
    isPlain: true,
    children: [
      AppRow(
        key: Key('done_${part.stored}'),
        title: part.label,
        keepsTrailing: true,
        trailing: Icon(
          LucideIcons.check,
          size: 20,
          semanticLabel: tr('done', 'selesai'),
          color: context.jarvis.brandAccent,
        ),
      ),
    ],
  );
}
