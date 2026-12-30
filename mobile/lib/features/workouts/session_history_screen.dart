import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'workouts_controller.dart';
import 'workouts_view.dart';

/// Every training, by month.
class SessionHistoryScreen extends StatelessWidget {
  const SessionHistoryScreen({super.key, required this.controller});

  final WorkoutsController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final months = <DateTime, List<WorkoutSession>>{};
      for (final session in controller.sessions) {
        final month = DateTime(session.day.year, session.day.month);
        months.putIfAbsent(month, () => []).add(session);
      }
      return ListPage(
        title: tr('Trainings', 'Riwayat latihan'),
        children: [
          for (final MapEntry(key: month, value: sessions) in months.entries)
            AppCard(
              isPlain: true,
              title: '${monthName(month.month)} ${month.year}',
              children: [
                for (final session in sessions)
                  SessionRow(controller: controller, session: session),
              ],
            ),
          if (controller.hasOlderSessions)
            Center(
              child: TextButton(
                key: const Key('sessions_older'),
                onPressed: controller.isLoading
                    ? null
                    : controller.loadOlderSessions,
                child: Text(tr('Show older', 'Tampilkan yang lebih lama')),
              ),
            ),
        ],
      );
    },
  );
}
