import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../habits/progress_ring.dart';
import 'today_motion.dart';

/// Text whose changed digits roll to their next value, each in a line of its
/// own height. The words around them stay where they are.
class RollingText extends StatefulWidget {
  const RollingText(
    this.text, {
    super.key,
    this.style,
    this.fromZero = false,
  });

  final String text;
  final TextStyle? style;

  /// Whether the first number rolls up from zero when it is first shown.
  final bool fromZero;

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText>
    with SingleTickerProviderStateMixin {
  static final _number = RegExp(r'\d+');

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
    value: 1,
  );
  late String _before = widget.text;
  bool _isDecided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isDecided) {
      return;
    }
    _isDecided = true;
    if (widget.fromZero) {
      _roll(widget.text.replaceFirst(_number, '0'));
    }
  }

  @override
  void didUpdateWidget(covariant RollingText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _roll(oldWidget.text);
    }
  }

  void _roll(String before) {
    _before = before;
    if (before != widget.text && motionOf(context) == MotionLevel.full) {
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style
        .merge(widget.style)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => _controller.isCompleted || _controller.value == 1
          ? Text(widget.text, style: style)
          : Text.rich(
              TextSpan(children: _spans(style)),
              style: style,
              semanticsLabel: widget.text,
            ),
    );
  }

  List<InlineSpan> _spans(TextStyle style) {
    final text = widget.text;
    final before = [for (final match in _number.allMatches(_before)) match[0]!];
    final shown = Curves.ease.transform(_controller.value);
    final spans = <InlineSpan>[];
    var end = 0;
    for (final (index, match) in _number.allMatches(text).indexed) {
      spans.add(TextSpan(text: text.substring(end, match.start)));
      end = match.end;
      final now = match[0]!;
      final old = index < before.length ? before[index] : now;
      final isUp = int.parse(now) > int.parse(old);
      // Digits are matched from the right, as places of a number are.
      for (var at = 0; at < now.length; at++) {
        final from = old.length - now.length + at;
        final digit = from < 0 ? '' : old[from];
        spans.add(
          digit == now[at]
              ? TextSpan(text: digit)
              : WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: _Digit(
                    from: digit,
                    to: now[at],
                    shown: shown,
                    isUp: isUp,
                    style: style,
                  ),
                ),
        );
      }
    }
    return spans..add(TextSpan(text: text.substring(end)));
  }
}

/// One digit on its way to the next.
class _Digit extends StatelessWidget {
  const _Digit({
    required this.from,
    required this.to,
    required this.shown,
    required this.isUp,
    required this.style,
  });

  final String from;
  final String to;
  final double shown;
  final bool isUp;
  final TextStyle style;

  Widget _at(String digit, double offset) => FractionalTranslation(
    translation: Offset(0, offset),
    child: Opacity(
      opacity: digit.isEmpty ? 0 : 1,
      // The span already grows with the text.
      child: Text(
        digit.isEmpty ? '0' : digit,
        style: style,
        textScaler: TextScaler.noScaling,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final way = isUp ? 1.0 : -1.0;
    return ClipRect(
      child: Stack(
        children: [_at(from, -way * shown), _at(to, way * (1 - shown))],
      ),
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
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: context.jarvis.bgSurface,
          borderRadius: BorderRadius.circular(JarvisRadii.card),
        ),
        child: Row(
          children: [
            ProgressRing(
              share: done / total,
              width: 5,
              fillsFromZero: fillsFromZero,
              duration: moveDuration(context, fillsFromZero ? 600 : 350),
              curve: Curves.ease,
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
                    fromZero: fillsFromZero,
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

/// What was spent on each of the last seven days, today last. A touch on a day
/// tells what was spent on it.
class SpendingSection extends StatefulWidget {
  const SpendingSection({
    super.key,
    required this.days,
    required this.currency,
    required this.fillsFromZero,
    required this.onTap,
    this.header,
  });

  /// Replaces the heading of the list, given the sum of the week.
  final Widget Function(String sum)? header;

  /// Seven days, the oldest first.
  final List<({DateTime day, double amount})> days;
  final String currency;
  final bool fillsFromZero;

  /// A touch on the heading.
  final VoidCallback? onTap;

  @override
  State<SpendingSection> createState() => _SpendingSectionState();
}

class _SpendingSectionState extends State<SpendingSection> {
  static const _barHeight = 35.0;

  /// Null stands for today, also after midnight.
  DateTime? _chosen;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: amountsHidden,
    builder: (context, isHidden, _) {
      final tokens = context.jarvis;
      final textTheme = Theme.of(context).textTheme;
      final days = widget.days;
      final currency = widget.currency;
      final total = days.fold(0.0, (sum, item) => sum + item.amount);
      final most = days.fold(
        0.0,
        (most, item) => item.amount > most ? item.amount : most,
      );
      final sum = shownMoney(total, currency);
      var chosen = days.indexWhere((item) => item.day == _chosen);
      if (chosen < 0) {
        chosen = days.length - 1;
      }
      String nameOf(int index) => index == days.length - 1
          ? tr('Today', 'Hari ini')
          : weekdayName(days[index].day.weekday);
      final rest = Color.lerp(tokens.bgCanvas, tokens.brandAccent, 0.42)!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: [
              tr('Spending in 7 days', 'Pengeluaran 7 hari'),
              isHidden ? tr('amounts are hidden', 'jumlah disembunyikan') : sum,
            ].join(', '),
            button: true,
            onTap: widget.onTap,
            excludeSemantics: true,
            child: InkWell(
              key: const Key('spending_header'),
              onTap: widget.onTap,
              child:
                  widget.header?.call(sum) ??
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 36),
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
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (index, item) in days.indexed)
                Expanded(
                  child: Semantics(
                    label: [
                      nameOf(index),
                      if (!isHidden) formatMoney(item.amount, currency),
                    ].join(' '),
                    button: true,
                    selected: index == chosen,
                    onTap: () => setState(() => _chosen = item.day),
                    excludeSemantics: true,
                    child: InkWell(
                      key: Key('spending_day_$index'),
                      onTap: () => setState(() => _chosen = item.day),
                      borderRadius: BorderRadius.circular(JarvisRadii.badge),
                      child: _Bar(
                        index: index,
                        height: item.amount <= 0
                            ? 0
                            : (item.amount / most * _barHeight).clamp(
                                2,
                                _barHeight,
                              ),
                        day: weekdayShort(item.day.weekday),
                        isChosen: index == chosen,
                        fillsFromZero: widget.fillsFromZero,
                        color: index == chosen ? tokens.brandAccent : rest,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${nameOf(chosen)} ${shownMoney(days[chosen].amount, currency)}',
            key: const Key('spending_note'),
            style: textTheme.bodySmall?.copyWith(fontSize: 12),
          ),
        ],
      );
    },
  );
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.index,
    required this.height,
    required this.day,
    required this.isChosen,
    required this.fillsFromZero,
    required this.color,
  });

  final int index;
  final double height;
  final String day;
  final bool isChosen;
  final bool fillsFromZero;
  final Color color;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 54),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        LayoutBuilder(
          builder: (context, box) => Entering(
            plays: fillsFromZero,
            delay: 120 + 25 * index,
            duration: 300,
            builder: (context, shown, _) => Container(
              width: math.min(20, box.maxWidth * 0.6),
              height: height * shown,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
              ),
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
              color: isChosen ? context.jarvis.textPrimary : null,
              fontWeight: isChosen ? FontWeight.w600 : null,
            ),
          ),
        ),
      ],
    ),
  );
}

/// A block of the page that rises into place when the page opens, if [plays]
/// says so.
class Arrive extends StatelessWidget {
  const Arrive({
    super.key,
    required this.index,
    required this.plays,
    required this.child,
  });

  /// Later blocks start a little later.
  final int index;
  final bool plays;
  final Widget child;

  @override
  Widget build(BuildContext context) => Entering(
    plays: plays,
    delay: 40 * index.clamp(0, 12),
    duration: 220,
    curve: Curves.easeOut,
    builder: (context, shown, child) => Transform.translate(
      offset: Offset(0, 8 * (1 - shown)),
      child: Opacity(opacity: shown, child: child),
    ),
    child: child,
  );
}

/// A thin bar in a tile that grows to [part] when the page opens.
class TileMeter extends StatelessWidget {
  const TileMeter({
    super.key,
    required this.part,
    required this.color,
    required this.plays,
  });

  final double part;
  final Color color;
  final bool plays;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: ColoredBox(
        color: context.jarvis.bgSurfaceRaised,
        child: Entering(
          plays: plays,
          delay: 200,
          duration: 300,
          builder: (context, shown, _) => FractionallySizedBox(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: part.clamp(0.0, 1.0) * shown,
            child: ColoredBox(
              color: color,
              child: const SizedBox(height: 4),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The seven days of a habit up to today, filled where it was done.
class WeekDots extends StatelessWidget {
  const WeekDots({
    super.key,
    required this.done,
    required this.color,
    required this.plays,
  });

  /// The oldest first.
  final List<bool> done;
  final Color color;
  final bool plays;

  @override
  Widget build(BuildContext context) {
    final empty = context.jarvis.bgSurfaceRaised;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 3,
      children: [
        for (final (index, isDone) in done.indexed)
          Entering(
            plays: plays && isDone,
            delay: 200 + 40 * index,
            duration: 250,
            builder: (context, shown, _) => Transform.scale(
              scale: 0.4 + 0.6 * shown,
              child: AnimatedContainer(
                duration: fadeDuration(context, 200),
                curve: Curves.ease,
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDone ? Color.lerp(empty, color, shown) : empty,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
