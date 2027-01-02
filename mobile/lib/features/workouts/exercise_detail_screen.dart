import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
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
      return ListPage(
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
          _buildTarget(context, exercise),
          if (technique != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    tr('Technique', 'Teknik'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const SizedBox(height: 4),
                Text(technique, style: Theme.of(context).textTheme.bodyLarge),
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

  Widget _buildTarget(BuildContext context, Exercise exercise) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Target', style: textTheme.bodySmall),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            formatTarget(
              exercise.target,
              unit: exercise.unit,
              perSide: exercise.perSide,
            ),
            style: textTheme.displaySmall,
          ),
        ),
        if (exercise.muscles.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(tr('Trains', 'Melatih'), style: textTheme.bodySmall),
          Text(
            exercise.muscles.map(muscleName).join(', '),
            style: textTheme.bodyLarge,
          ),
        ],
      ],
    );
  }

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
    final record = exercise.best;
    final load = exercise.load;
    // A loaded exercise is drawn by its load, every other by its amount.
    int measure(ExerciseResult result) => load == ExerciseLoad.weight
        ? result.setResults.fold(0, (top, set) => math.max(top, set.loadG ?? 0))
        : result.amount;
    final top = alike.map(measure).fold(1, math.max);
    final marked = record == null
        ? best
        : alike.where((result) => result.day == record.day).firstOrNull;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              tr('Progress', 'Kemajuan'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: record == null
                    ? _number(tr('Best', 'Terbaik'), best, load)
                    : Fact(
                        record.loadG == null || load == ExerciseLoad.body
                            ? '${record.amount} '
                                  '${exercise.unit == ExerciseUnit.seconds ? tr('sec', 'detik') : tr('reps', 'repetisi')}'
                            : formatSet(
                                SetResult(record.amount, record.loadG),
                                unit: exercise.unit,
                                load: load,
                              ),
                        tr('Best', 'Terbaik'),
                        detail: formatShortDay(record.day),
                      ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _number(tr('Latest', 'Terbaru'), alike.first, load),
              ),
            ],
          ),
        ],
      ),
      AppCard(
        isPlain: true,
        key: const Key('exercise_progress'),
        title: load == ExerciseLoad.weight
            ? 'kg'
            : unitName(exercise.unit, perSide: exercise.perSide),
        trailing: MutedText(tr('Newest first', 'Terbaru dulu')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Column(
              children: [
                for (final result in shown)
                  _ResultBar(
                    result: result,
                    share: measure(result) / top,
                    load: load,
                    isBest: identical(result, marked),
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

String _value(ExerciseResult result, ExerciseLoad load) => formatSets(
  result.setResults,
  unit: result.unit,
  perSide: false,
  load: load,
);

Widget _number(String label, ExerciseResult result, ExerciseLoad load) => Fact(
  _value(result, load),
  label,
  detail: formatShortDay(result.day),
);

/// One result: its day, a bar as long as its amount, and the numbers.
class _ResultBar extends StatelessWidget {
  const _ResultBar({
    required this.result,
    required this.share,
    required this.load,
    required this.isBest,
    required this.today,
  });

  final ExerciseResult result;

  /// Of the largest amount or load.
  final double share;
  final ExerciseLoad load;
  final bool isBest;
  final DateTime today;

  static const double _dayWidth = 52;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final day = formatShortDay(result.day, now: today);
    final value = _value(result, load);
    final scale = MediaQuery.textScalerOf(context);
    final digits = textTheme.bodyMedium?.copyWith(
      fontWeight: isBest ? FontWeight.w600 : null,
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
          height: 10,
          decoration: BoxDecoration(
            color: isBest
                ? tokens.brandAccent
                : Color.lerp(tokens.bgCanvas, tokens.brandAccent, 0.45),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
    return Semantics(
      label: '$day, $value${note == null ? '' : ', $note'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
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
                    constraints: BoxConstraints(
                      minWidth: scale.scale(48),
                      maxWidth: MediaQuery.sizeOf(context).width * 0.42,
                    ),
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
