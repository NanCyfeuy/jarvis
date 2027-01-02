import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../habits/progress_ring.dart';

/// Text with a number that rolls to its next value.
class RollingText extends StatelessWidget {
  const RollingText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final isFull = motionOf(context) == MotionLevel.full;
    return AnimatedSwitcher(
      duration: fadeDuration(context, 200),
      transitionBuilder: (child, animation) {
        final faded = FadeTransition(opacity: animation, child: child);
        return isFull
            ? SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.5),
                  end: Offset.zero,
                ).animate(animation),
                child: faded,
              )
            : faded;
      },
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [...previous, ?current],
      ),
      child: Text(text, key: ValueKey(text), style: style),
    );
  }
}

/// How much of what is due today is done, and what comes next.
class DayRing extends StatelessWidget {
  const DayRing({
    super.key,
    required this.done,
    required this.total,
    required this.next,
    required this.fillsFromZero,
  });

  final int done;
  final int total;
  final String? next;
  final bool fillsFromZero;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final next = this.next;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Row(
          children: [
            ProgressRing(
              share: done / total,
              width: 5,
              fillsFromZero: fillsFromZero,
              child: const SizedBox.shrink(),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RollingText(
                    tr(
                      '$done of $total done today',
                      '$done dari $total selesai hari ini',
                    ),
                    style: textTheme.titleSmall,
                  ),
                  if (next != null)
                    Text(
                      next,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What was spent on each of the last seven days, today last and stronger.
class SpendingSection extends StatelessWidget {
  const SpendingSection({
    super.key,
    required this.days,
    required this.currency,
    required this.fillsFromZero,
    required this.onTap,
  });

  static const _barHeight = 36.0;

  /// Seven days, the oldest first.
  final List<({DateTime day, double amount})> days;
  final String currency;
  final bool fillsFromZero;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: amountsHidden,
    builder: (context, isHidden, _) {
      final tokens = context.jarvis;
      final textTheme = Theme.of(context).textTheme;
      final total = days.fold(0.0, (sum, item) => sum + item.amount);
      final most = days.fold(
        0.0,
        (most, item) => item.amount > most ? item.amount : most,
      );
      final sum = shownMoney(total, currency);
      final spoken = [
        tr('Spending in 7 days', 'Pengeluaran 7 hari'),
        if (isHidden)
          tr('amounts are hidden', 'jumlah disembunyikan')
        else ...[
          sum,
          for (final (index, item) in days.indexed)
            '${index == days.length - 1 ? tr('Today', 'Hari ini') : weekdayName(item.day.weekday)} '
                '${formatMoney(item.amount, currency)}',
        ],
      ].join(', ');
      return Semantics(
        label: spoken,
        button: true,
        onTap: onTap,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(JarvisRadii.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                // Very large text moves the sum to its own line.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      tr('Spending', 'Pengeluaran'),
                      style: textTheme.titleSmall,
                    ),
                    Text(
                      tr('7 days: $sum', '7 hari: $sum'),
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (index, item) in days.indexed)
                    Expanded(
                      child: _Bar(
                        height: item.amount <= 0
                            ? 0
                            : (item.amount / most * _barHeight).clamp(
                                2,
                                _barHeight,
                              ),
                        day: weekdayShort(item.day.weekday),
                        isToday: index == days.length - 1,
                        fillsFromZero: fillsFromZero,
                        color: index == days.length - 1
                            ? tokens.brandAccent
                            : Color.lerp(
                                tokens.bgCanvas,
                                tokens.brandAccent,
                                0.42,
                              )!,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.height,
    required this.day,
    required this.isToday,
    required this.fillsFromZero,
    required this.color,
  });

  final double height;
  final String day;
  final bool isToday;
  final bool fillsFromZero;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TweenAnimationBuilder<double>(
        tween: Tween(begin: fillsFromZero ? 0 : height, end: height),
        duration: moveDuration(context, 300),
        curve: Curves.easeOutCubic,
        builder: (context, height, _) => Container(
          width: 20,
          height: height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
      const SizedBox(height: 2),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          day,
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: 1.4),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 12,
            color: isToday ? context.jarvis.textPrimary : null,
            fontWeight: isToday ? FontWeight.w600 : null,
          ),
        ),
      ),
    ],
  );
}

/// A card that slides in when it is first shown, if [plays] says so.
class Arrive extends StatefulWidget {
  const Arrive({
    super.key,
    required this.index,
    required this.plays,
    required this.child,
  });

  /// Later cards start a little later.
  final int index;
  final bool plays;
  final Widget child;

  @override
  State<Arrive> createState() => _ArriveState();
}

class _ArriveState extends State<Arrive> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  late Animation<double> _shown = _controller;
  bool _isDecided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isDecided) {
      return;
    }
    _isDecided = true;
    if (!widget.plays || motionOf(context) != MotionLevel.full) {
      return;
    }
    final delay = 20 * widget.index.clamp(0, 5);
    _controller.duration = Duration(milliseconds: 200 + delay);
    _shown = CurvedAnimation(
      parent: _controller,
      curve: Interval(delay / (200 + delay), 1, curve: Curves.easeOut),
    );
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) => Transform.translate(
      offset: Offset(0, 8 * (1 - _shown.value)),
      child: child,
    ),
    child: FadeTransition(opacity: _shown, child: widget.child),
  );
}

/// A list of the start page, of which a finished line slides away instead of
/// vanishing. The card is gone once it has no line left.
class LeavingCard extends StatefulWidget {
  const LeavingCard({
    super.key,
    required this.title,
    this.trailing,
    required this.lines,
    required this.finished,
    required this.wrap,
  });

  final String title;
  final Widget? trailing;
  final List<({String id, Widget child})> lines;

  /// What a line that left shows while it goes, if it left because it is done.
  final Widget? Function(String id) finished;

  /// Around the card, while there is one.
  final Widget Function(Widget card) wrap;

  @override
  State<LeavingCard> createState() => _LeavingCardState();
}

class _LeavingCardState extends State<LeavingCard>
    with TickerProviderStateMixin {
  /// The lines that are on their way out, and where they stood.
  final Map<String, ({int at, Widget child, AnimationController controller})>
  _leaving = {};

  @override
  void didUpdateWidget(covariant LeavingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final line in widget.lines) line.id};
    for (final id in _leaving.keys.where(ids.contains).toList()) {
      _leaving.remove(id)!.controller.dispose();
    }
    final duration = fadeDuration(context, 300);
    for (final (at, line) in oldWidget.lines.indexed) {
      if (ids.contains(line.id) || duration == Duration.zero) {
        continue;
      }
      final child = widget.finished(line.id);
      if (child == null) {
        continue;
      }
      final controller = AnimationController(vsync: this, duration: duration);
      _leaving[line.id] = (at: at, child: child, controller: controller);
      controller.forward().whenComplete(() {
        if (mounted && _leaving[line.id]?.controller == controller) {
          setState(() => _leaving.remove(line.id)!.controller.dispose());
        }
      });
    }
  }

  @override
  void dispose() {
    for (final line in _leaving.values) {
      line.controller.dispose();
    }
    super.dispose();
  }

  Widget _line(String id, Widget child, AnimationController? controller) {
    // The first half lets the tick be seen.
    final gone = controller == null
        ? kAlwaysDismissedAnimation
        : CurvedAnimation(
            parent: controller,
            curve: const Interval(0.5, 1, curve: Curves.easeIn),
          );
    final left = ReverseAnimation(gone);
    final moves = motionOf(context) == MotionLevel.full;
    return SizeTransition(
      key: ValueKey(id),
      sizeFactor: moves ? left : kAlwaysCompleteAnimation,
      child: SlideTransition(
        position: Tween(
          begin: Offset.zero,
          end: Offset(moves ? 0.3 : 0, 0),
        ).animate(gone),
        child: FadeTransition(
          opacity: left,
          child: IgnorePointer(
            ignoring: controller != null,
            child: ExcludeSemantics(
              excluding: controller != null,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final line in widget.lines) _line(line.id, line.child, null),
    ];
    final leaving = _leaving.entries.toList()
      ..sort((a, b) => a.value.at.compareTo(b.value.at));
    for (final MapEntry(key: id, value: line) in leaving) {
      lines.insert(
        line.at.clamp(0, lines.length),
        _line(id, line.child, line.controller),
      );
    }
    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    return widget.wrap(
      PageItem(
        child: AppCard(
          isPlain: true,
          title: widget.title,
          trailing: widget.trailing,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: lines,
            ),
          ],
        ),
      ),
    );
  }
}
