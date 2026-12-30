import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import 'activity_controllers.dart';

/// What was spent up to each day of a month, over the line of the month before.
/// Touching a day reads it.
class SpendingChart extends StatefulWidget {
  const SpendingChart({super.key, required this.pace});

  final SpendingPace pace;

  @override
  State<SpendingChart> createState() => _SpendingChartState();
}

class _SpendingChartState extends State<SpendingChart> {
  /// Of the days that are shown, from 0.
  int? _selected;

  SpendingPace get _pace => widget.pace;

  @override
  void didUpdateWidget(covariant SpendingChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pace.month != _pace.month ||
        (_selected ?? 0) >= _pace.totals.length) {
      _selected = null;
    }
  }

  void _select(int? day) {
    if (day != _selected) {
      if (day != null) {
        HapticFeedback.selectionClick();
      }
      setState(() => _selected = day);
    }
  }

  int _dayAt(double x, double width) => (x / width * (_pace.length - 1))
      .round()
      .clamp(0, _pace.totals.length - 1);

  String _money(double amount) => formatMoney(amount, _pace.currency);

  String _describe(int day) {
    final date = formatShortDay(
      DateTime(_pace.month.year, _pace.month.month, day + 1),
    );
    final spent = _money(_pace.days[day]);
    final total = _money(_pace.totals[day]);
    return tr(
      '$date · $spent that day · $total in all',
      '$date · $spent hari itu · total $total',
    );
  }

  String get _comparison {
    final before = _pace.before;
    final day = _pace.totals.length - 1;
    final now = _pace.totals[day];
    final then = before.isEmpty
        ? 0.0
        : before[_pace.isOver
              ? before.length - 1
              : math.min(day, before.length - 1)];
    if (then == 0) {
      final average = _money((now / (day + 1)).roundToDouble());
      return tr('$average a day on average', 'Rata-rata $average per hari');
    }
    final name = monthName(_pace.monthBefore.month);
    final (en, id) = _pace.isOver
        ? ('in $name', name)
        : ('at this point in $name', '$name per tanggal ini');
    final difference = _money((now - then).abs());
    return now == then
        ? tr('As much as $en', 'Sama dengan $id')
        : now < then
        ? tr('$difference less than $en', '$difference lebih hemat dari $id')
        : tr('$difference more than $en', '$difference lebih banyak dari $id');
  }

  Widget _legend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 3,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final selected = _selected;
    final last = _pace.totals.length - 1;
    final hasBefore = _pace.before.any((total) => total > 0);
    final beforeColor = Color.lerp(tokens.bgCanvas, tokens.borderStrong, 0.8)!;
    final read = selected ?? last;
    return Semantics(
      container: true,
      label: tr(
        'Spending by day. $_comparison',
        'Pengeluaran per hari. $_comparison',
      ),
      value: _describe(read),
      increasedValue: _describe(math.min(read + 1, last)),
      decreasedValue: _describe(math.max(read - 1, 0)),
      onIncrease: () => _select(math.min(read + 1, last)),
      onDecrease: () => _select(math.max(read - 1, 0)),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              selected == null ? _comparison : _describe(selected),
              key: const Key('summary_chart_details'),
              style: textTheme.bodyMedium?.copyWith(
                color: selected == null ? tokens.textSecondary : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  // The same day again leads back to the comparison.
                  onTapUp: (details) {
                    final day = _dayAt(details.localPosition.dx, width);
                    _select(day == _selected ? null : day);
                  },
                  onHorizontalDragStart: (details) =>
                      _select(_dayAt(details.localPosition.dx, width)),
                  onHorizontalDragUpdate: (details) =>
                      _select(_dayAt(details.localPosition.dx, width)),
                  child: CustomPaint(
                    key: const Key('summary_chart'),
                    size: Size(width, 132),
                    painter: _PacePainter(
                      pace: _pace,
                      selected: selected,
                      color: tokens.brandAccent,
                      beforeColor: beforeColor,
                      line: tokens.borderSubtle,
                      marker: tokens.borderStrong,
                      ground: tokens.bgCanvas,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 4),
            Stack(
              children: [
                for (final day in {1, 8, 15, 22, _pace.length})
                  Align(
                    alignment: Alignment(
                      (day - 1) / (_pace.length - 1) * 2 - 1,
                      0,
                    ),
                    child: Text('$day', style: textTheme.labelSmall),
                  ),
              ],
            ),
            if (hasBefore) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 16,
                children: [
                  _legend(monthName(_pace.month.month), tokens.brandAccent),
                  _legend(monthName(_pace.monthBefore.month), beforeColor),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PacePainter extends CustomPainter {
  const _PacePainter({
    required this.pace,
    required this.selected,
    required this.color,
    required this.beforeColor,
    required this.line,
    required this.marker,
    required this.ground,
  });

  final SpendingPace pace;
  final int? selected;
  final Color color;
  final Color beforeColor;
  final Color line;
  final Color marker;
  final Color ground;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 8.0;
    final floor = size.height - 1;
    final peak = [
      ...pace.totals,
      ...pace.before,
    ].fold<double>(1, (peak, total) => math.max(peak, total));
    Offset at(List<double> totals, int day) => Offset(
      size.width * day / (pace.length - 1),
      floor - (floor - top) * totals[day] / peak,
    );
    Path path(List<double> totals) {
      final path = Path();
      for (var day = 0; day < math.min(totals.length, pace.length); day++) {
        final point = at(totals, day);
        day == 0
            ? path.moveTo(point.dx, point.dy)
            : path.lineTo(point.dx, point.dy);
      }
      return path;
    }

    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawLine(
      Offset(0, floor),
      Offset(size.width, floor),
      stroke(line, 1),
    );
    if (pace.before.any((total) => total > 0)) {
      canvas.drawPath(path(pace.before), stroke(beforeColor, 2));
    }

    final last = pace.totals.length - 1;
    final area = path(pace.totals)
      ..lineTo(at(pace.totals, last).dx, floor)
      ..lineTo(0, floor)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(path(pace.totals), stroke(color, 2.5));

    void dot(Offset center, Color color) {
      canvas
        ..drawCircle(center, 6.5, Paint()..color = ground)
        ..drawCircle(center, 4.5, Paint()..color = color);
    }

    final selected = this.selected;
    if (selected != null) {
      final x = at(pace.totals, selected).dx;
      canvas.drawLine(Offset(x, 0), Offset(x, floor), stroke(marker, 1));
      if (selected < pace.before.length && pace.before[selected] > 0) {
        dot(at(pace.before, selected), beforeColor);
      }
    }
    dot(at(pace.totals, selected ?? last), color);
  }

  @override
  bool shouldRepaint(_PacePainter old) =>
      old.pace != pace ||
      old.selected != selected ||
      old.color != color ||
      old.ground != ground;
}
