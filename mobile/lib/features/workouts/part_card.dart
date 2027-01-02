import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import 'warm_up_lists.dart';

/// The warm-up or cool-down in a running training: a tick, and the start of its
/// moves.
class PartCard extends StatelessWidget {
  const PartCard({
    super.key,
    required this.part,
    required this.moves,
    required this.isDone,
    required this.isSkipped,
    required this.isRunning,
    required this.isOffered,
    required this.onTick,
    required this.onStart,
    required this.onSkip,
  });

  final WorkoutPart part;
  final List<WorkoutMove> moves;
  final bool isDone;
  final bool isSkipped;
  final bool isRunning;

  /// All sets are done, and this is what is left.
  final bool isOffered;
  final VoidCallback onTick;
  final VoidCallback onStart;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final name = part.stored;
    final state = isRunning
        ? tr('Running', 'Berjalan')
        : isSkipped
        ? tr('Skipped', 'Dilewati')
        : isOffered
        ? tr('All sets done', 'Semua set selesai')
        : null;
    return Container(
      key: Key('part_$name'),
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isOffered ? tokens.brandAccent : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Semantics(
                label: '${part.label}, ${tr('done', 'selesai')}',
                child: Checkbox(
                  key: Key('part_tick_$name'),
                  value: isDone,
                  onChanged: (_) => onTick(),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(part.label, style: textTheme.titleMedium),
                    Text(
                      [formatMoves(moves), ?state].join(' · '),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!isDone && !isRunning)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                if (!isSkipped)
                  TextButton(
                    key: Key('part_skip_$name'),
                    onPressed: onSkip,
                    child: Text(tr('Skip', 'Lewati')),
                  ),
                FilledButton.tonalIcon(
                  key: Key('part_start_$name'),
                  onPressed: onStart,
                  icon: const Icon(LucideIcons.play, size: 18),
                  label: Text(tr('Start', 'Mulai')),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
