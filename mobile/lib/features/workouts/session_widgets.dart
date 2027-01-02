import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../habits/progress_ring.dart';
import 'load_widgets.dart';

enum SetState { open, next, done, running }

/// One round mark for each set.
class SetMarks extends StatelessWidget {
  const SetMarks({
    super.key,
    required this.rowKey,
    required this.name,
    required this.count,
    required this.isTimed,
    required this.stateOf,
    required this.onTap,
    required this.onMark,
    required this.numberOf,
    required this.onEdit,
    required this.isRecord,
  });

  /// What stands under a mark, such as `10 × 40 kg`.
  final String Function(int set) numberOf;

  /// Changes the numbers of a set.
  final void Function(int set) onEdit;
  final bool Function(int set) isRecord;

  final String rowKey;
  final String name;
  final int count;

  /// Whether an open set starts a timer.
  final bool isTimed;
  final SetState Function(int set) stateOf;
  final void Function(int set) onTap;

  /// Marks a timed set without the timer.
  final void Function(int set) onMark;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    children: [
      for (var set = 0; set < count; set++)
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [_buildMark(context, set), _buildNumber(context, set)],
        ),
    ],
  );

  Widget _buildNumber(BuildContext context, int set) => Semantics(
    key: Key('num_${rowKey}_$set'),
    container: true,
    button: true,
    label:
        '${tr('Change', 'Ubah')} $name, set ${set + 1}: ${numberOf(set)}',
    onTap: () => onEdit(set),
    excludeSemantics: true,
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onEdit(set),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: 60,
          minHeight: JarvisSpacing.minTouchTarget,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              numberOf(set),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.jarvis.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _buildMark(BuildContext context, int set) {
    final tokens = context.jarvis;
    final state = stateOf(set);
    final isDone = state == SetState.done;
    final canMark = isTimed && !isDone;
    final color = switch (state) {
      SetState.open => tokens.borderStrong,
      SetState.next || SetState.done => tokens.brandAccent,
      SetState.running => JarvisHue.orange.foreground(context),
    };
    return Semantics(
      key: Key('set_${rowKey}_$set'),
      container: true,
      button: true,
      checked: isDone,
      label: [
        '$name, set ${set + 1}',
        if (isRecord(set)) tr('record', 'rekor'),
      ].join(', '),
      onTap: () => onTap(set),
      customSemanticsActions: canMark
          ? {
              CustomSemanticsAction(
                label: tr('Mark without timer', 'Tandai tanpa timer'),
              ): () =>
                  onMark(set),
            }
          : null,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => onTap(set),
        onLongPress: canMark ? () => onMark(set) : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedContainer(
                  duration: fadeDuration(context, 200),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDone ? color : null,
                    border: Border.all(color: color, width: 1.8),
                  ),
                  child: isDone
                      ? Icon(
                          LucideIcons.check,
                          size: 20,
                          color: tokens.brandOnAccent,
                        )
                      : isTimed
                      ? Icon(
                          LucideIcons.play,
                          size: 15,
                          color: state == SetState.open
                              ? tokens.textSecondary
                              : color,
                        )
                      : null,
                    ),
                    if (isRecord(set))
                      const Positioned(
                        right: -9,
                        top: -4,
                        child: RecordMark(),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text('Set ${set + 1}', style: _small(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

TextStyle? _small(BuildContext context) => Theme.of(context)
    .textTheme
    .bodySmall
    ?.copyWith(color: context.jarvis.textSecondary);

/// How many sets of an exercise are done.
class SetDots extends StatelessWidget {
  const SetDots({super.key, required this.count, required this.done});

  final int count;
  final Set<int> done;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      label: tr(
        '${done.length} of $count sets',
        '${done.length} dari $count set',
      ),
      child: Wrap(
        spacing: 5,
        runSpacing: 5,
        children: [
          for (var set = 0; set < count; set++)
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done.contains(set) ? tokens.brandAccent : null,
                border: Border.all(
                  color: done.contains(set)
                      ? tokens.brandAccent
                      : tokens.borderStrong,
                  width: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef TimerAction = ({
  Key key,
  String label,
  bool isMain,
  VoidCallback onTap,
});

/// Where the timer stands.
enum TimerPlace {
  /// A card above the button of the page.
  bottom,

  /// Inside the card of its exercise.
  inside,

  /// A large ring in the middle of the page.
  full,
}

/// The rest or hold that runs.
class TimerCard extends StatelessWidget {
  const TimerCard({
    super.key,
    required this.place,
    required this.title,
    required this.time,
    required this.detail,
    required this.share,
    required this.actions,
    this.color,
  });

  final TimerPlace place;
  final String title;
  final String time;
  final String detail;

  /// Of the ring, from 0 to 1.
  final double share;
  final List<TimerAction> actions;

  /// Of the ring. Null for the main colour.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isFull = place == TimerPlace.full;
    final words = [
      Text(
        title,
        textAlign: isFull ? TextAlign.center : null,
        style: textTheme.titleSmall,
      ),
      Text(
        time,
        key: const Key('timer_time'),
        style: textTheme.headlineMedium?.copyWith(
          fontSize: isFull ? 58 : 30,
          height: 1.1,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      if (detail.isNotEmpty)
        Text(
          detail,
          textAlign: isFull ? TextAlign.center : null,
          style: _small(context),
        ),
    ];
    Widget ring(double size, double width, Widget child) => ProgressRing(
      share: share,
      size: size,
      width: width,
      color: color,
      track: tokens.borderStrong.withValues(alpha: 0.3),
      child: child,
    );
    final top = isFull
        ? ring(
            230,
            3,
            Center(
              child: SizedBox(
                width: 190,
                height: 170,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 200),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: words,
                    ),
                  ),
                ),
              ),
            ),
          )
        : Row(
            children: [
              ring(62, 5, const SizedBox.shrink()),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: words,
                ),
              ),
            ],
          );
    final isBottom = place == TimerPlace.bottom;
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        top,
        const SizedBox(height: 12),
        Row(
          children: [
            for (final (index, action) in actions.indexed) ...[
              if (index > 0) const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  key: action.key,
                  onPressed: action.onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: action.isMain
                        ? tokens.brandAccentContainer
                        : isBottom
                        ? tokens.bgSurface
                        : tokens.bgSurfaceRaised,
                    foregroundColor: action.isMain
                        ? tokens.brandOnAccentContainer
                        : tokens.textPrimary,
                    minimumSize: const Size(0, 46),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(action.label),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
    if (!isBottom) {
      return body;
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(20),
      ),
      child: body,
    );
  }
}

/// The line of an exercise that is not open.
class ExerciseLine extends StatelessWidget {
  const ExerciseLine({
    super.key,
    required this.name,
    required this.count,
    required this.done,
    required this.onTap,
  });

  final String name;
  final int count;
  final Set<int> done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final isAll = done.length >= count;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                name,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: isAll ? tokens.textSecondary : null,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.min(140, MediaQuery.sizeOf(context).width / 3),
              ),
              child: SetDots(count: count, done: done),
            ),
          ],
        ),
      ),
    );
  }
}
