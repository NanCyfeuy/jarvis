import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'load_widgets.dart';
import 'workout_labels.dart';
import 'workouts_controller.dart';

/// What a stored training came to: how long, how much, the records and the
/// difference to the time before.
class SessionSummaryScreen extends StatelessWidget {
  const SessionSummaryScreen({
    super.key,
    required this.controller,
    required this.session,
  });

  final WorkoutsController controller;
  final WorkoutSession session;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final seconds = session.durationSeconds;
    final records = session.entries
        .where((entry) => entry.recordSet != null)
        .length;
    return ListPage(
      title: tr('Summary', 'Ringkasan'),
      button: MainButton(
        key: const Key('summary_done'),
        label: tr('Done', 'Selesai'),
        onPressed: () => Navigator.of(context).pop(),
      ),
      children: [
        Fact(
          session.workoutName,
          formatLongDay(session.day),
          isLead: true,
        ),
        Wrap(
          spacing: 28,
          runSpacing: 12,
          children: [
            if (seconds != null)
              _Number(
                key: const Key('summary_duration'),
                formatDuration(seconds),
                tr('Duration', 'Durasi'),
              ),
            _Number('${session.sets}', tr('Sets done', 'Set selesai')),
            if (records > 0)
              _Number(
                key: const Key('summary_records'),
                '$records',
                tr(records == 1 ? 'Record' : 'Records', 'Rekor'),
              ),
          ],
        ),
        AppCard(
          isPlain: true,
          title: tr('Exercises', 'Gerakan'),
          children: [
            for (final entry in session.entries) _buildEntry(textTheme, entry),
          ],
        ),
        if (session.partsDone.isNotEmpty)
          AppCard(
            isPlain: true,
            children: [
              for (final part in WorkoutPart.values)
                if (session.partsDone.contains(part))
                  AppRow(title: part.label, subtitle: tr('Done', 'Selesai')),
            ],
          ),
      ],
    );
  }

  Widget _buildEntry(TextTheme textTheme, WorkoutEntry entry) {
    final load = loadOfEntry(
      entry,
      controller.exerciseById(entry.exerciseId),
    );
    final change = formatChange(entry, load);
    final record = entry.recordSet;
    final set = record == null ? null : entry.setResults.elementAtOrNull(record);
    return AppRow(
      title: entry.name,
      subtitleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            formatSets(
              entry.setResults,
              unit: entry.unit,
              perSide: entry.perSide,
              load: load,
            ),
            style: textTheme.bodySmall,
          ),
          if (set != null)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const RecordMark(),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${tr('Record', 'Rekor')} '
                    '${formatSet(set, unit: entry.unit, load: load)}',
                    style: textTheme.bodySmall,
                  ),
                ),
              ],
            ),
        ],
      ),
      trailing: change == null
          ? null
          : Text(change, style: textTheme.titleSmall),
    );
  }
}

class _Number extends StatelessWidget {
  const _Number(this.value, this.label, {super.key});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: textTheme.headlineSmall),
        Text(label, style: textTheme.bodySmall),
      ],
    );
  }
}
