import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'exercise_form_screen.dart';
import 'workout_labels.dart';
import 'workouts_controller.dart';

/// The result with the largest amount, then the most sets, reached first.
/// Results in another unit than [unit] cannot be compared.
ExerciseResult? bestResult(
  Iterable<ExerciseResult> newestFirst,
  ExerciseUnit unit,
) {
  ExerciseResult? best;
  for (final result in newestFirst) {
    if (result.unit != unit) {
      continue;
    }
    if (best == null ||
        result.amount > best.amount ||
        (result.amount == best.amount && result.sets >= best.sets)) {
      best = result;
    }
  }
  return best;
}

/// The target of an exercise, how to do it, and the progress over time.
class ExerciseDetailScreen extends StatefulWidget {
  const ExerciseDetailScreen({
    super.key,
    required this.controller,
    required this.exerciseId,
  });

  final WorkoutsController controller;
  final String exerciseId;

  @override
  State<ExerciseDetailScreen> createState() => _ExerciseDetailScreenState();
}

class _ExerciseDetailScreenState extends State<ExerciseDetailScreen> {
  static const _shownAtFirst = 10;

  List<ExerciseResult>? _results;
  String? _error;
  bool _showsAll = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await widget.controller.fetchResults(widget.exerciseId);
      if (mounted) {
        setState(() {
          _results = results;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiException ? error.message : '$error',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final exercise = widget.controller.exerciseById(widget.exerciseId);
      if (exercise == null) {
        return SubPage(
          title: tr('Exercise', 'Gerakan'),
          children: [
            EmptyText(
              tr(
                'This exercise no longer exists.',
                'Gerakan ini sudah tidak ada.',
              ),
            ),
          ],
        );
      }
      final results = _results;
      final error = _error;
      final technique = exercise.note;
      return SubPage(
        title: exercise.name,
        actions: [
          IconButton(
            key: const Key('exercise_edit'),
            tooltip: tr('Edit', 'Ubah'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ExerciseFormScreen(
                  controller: widget.controller,
                  exercise: exercise,
                ),
              ),
            ),
            icon: const Icon(LucideIcons.pencil, size: 22),
          ),
          const SizedBox(width: 4),
        ],
        children: [
          AppCard(
            children: [
              ValueRow(
                icon: LucideIcons.target,
                label: 'Target',
                value: formatTarget(
                  exercise.target,
                  unit: exercise.unit,
                  perSide: exercise.perSide,
                ),
              ),
              if (exercise.muscles.isNotEmpty)
                AppRow(
                  minHeight: 52,
                  leading: const Icon(LucideIcons.bicepsFlexed, size: 22),
                  title: tr('Trains', 'Melatih'),
                  subtitle: exercise.muscles.map(muscleName).join(', '),
                ),
            ],
          ),
          if (technique != null)
            AppCard(
              title: tr('Technique', 'Teknik'),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    technique,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              onAction: _load,
            )
          else if (results == null)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            ..._buildProgress(context, exercise, results),
        ],
      );
    },
  );

  List<Widget> _buildProgress(
    BuildContext context,
    Exercise exercise,
    List<ExerciseResult> results,
  ) {
    final best = bestResult(results, exercise.unit);
    if (best == null) {
      return [
        AppCard(
          title: tr('Progress', 'Kemajuan'),
          children: [
            EmptyText(
              tr(
                'Your results appear here after the first training.',
                'Hasil Anda muncul di sini setelah latihan pertama.',
              ),
            ),
          ],
        ),
      ];
    }
    final alike = results
        .where((result) => result.unit == exercise.unit)
        .toList(growable: false);
    final shown = _showsAll ? alike : alike.take(_shownAtFirst).toList();
    return [
      AppCard(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Number(tr('Best', 'Terbaik'), best),
                _Number(tr('Latest', 'Terbaru'), alike.first),
              ],
            ),
          ),
        ],
      ),
      AppCard(
        key: const Key('exercise_progress'),
        title: unitName(exercise.unit, perSide: exercise.perSide),
        trailing: MutedText(tr('Newest first', 'Terbaru dulu')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              children: [
                for (final result in shown)
                  _ResultBar(
                    result: result,
                    share: result.amount / best.amount,
                    today: widget.controller.today,
                  ),
              ],
            ),
          ),
          if (shown.length < alike.length)
            Center(
              child: TextButton(
                key: const Key('exercise_all_results'),
                onPressed: () => setState(() => _showsAll = true),
                child: Text(
                  tr(
                    'Show all ${alike.length}',
                    'Tampilkan semua (${alike.length})',
                  ),
                ),
              ),
            ),
        ],
      ),
    ];
  }
}

class _Number extends StatelessWidget {
  const _Number(this.label, this.result);

  final String label;
  final ExerciseResult result;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              '${result.sets} × '
              '${formatAmount(result.amount, unit: result.unit, perSide: false)}',
              style: textTheme.titleLarge?.copyWith(fontSize: 22),
            ),
          ),
          Text(label, style: textTheme.bodySmall?.copyWith(fontSize: 13)),
          Text(
            formatShortDay(result.day),
            style: textTheme.bodySmall?.copyWith(fontSize: 13),
          ),
        ],
      ),
    );
  }
}

/// One result: its day, a bar as long as its amount, and the numbers.
class _ResultBar extends StatelessWidget {
  const _ResultBar({
    required this.result,
    required this.share,
    required this.today,
  });

  final ExerciseResult result;

  /// Of the largest amount.
  final double share;
  final DateTime today;

  static const double _dayWidth = 52;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final day = formatShortDay(result.day, now: today);
    final value =
        '${result.sets} × '
        '${formatAmount(result.amount, unit: result.unit, perSide: false)}';
    final scale = MediaQuery.textScalerOf(context);
    final digits = textTheme.bodyMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final note = result.note;
    // Very large text leaves no room for the bar next to it.
    final isLarge = scale.scale(10) > 15;
    final dayText = Text(day, style: textTheme.bodySmall);
    final valueText = Text(value, textAlign: TextAlign.end, style: digits);
    final bar = Align(
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: share.clamp(0.02, 1),
        child: Container(
          height: 12,
          decoration: BoxDecoration(
            color: context.jarvis.brandAccent,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
    return Semantics(
      label: '$day, $value${note == null ? '' : ', $note'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isLarge) ...[
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [dayText, valueText],
                ),
              ),
              const SizedBox(height: 2),
              bar,
            ] else
              Row(
                children: [
                  SizedBox(width: scale.scale(_dayWidth), child: dayText),
                  const SizedBox(width: 8),
                  Expanded(child: bar),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(minWidth: scale.scale(48)),
                    child: valueText,
                  ),
                ],
              ),
            if (note != null)
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: isLarge ? 0 : scale.scale(_dayWidth) + 8,
                ),
                child: Text(note, style: textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }
}
