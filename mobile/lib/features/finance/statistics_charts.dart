import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import 'calendar_view.dart';
import 'finance_ui.dart';

const _tabular = [FontFeature.tabularFigures()];

/// Largest categories with their own slice; the rest share one.
const _slices = 6;

/// Shares of the categories, which are listed in full below it. Touching a
/// slice reads it.
class CategoryDonut extends StatefulWidget {
  const CategoryDonut({
    super.key,
    required this.categories,
    required this.total,
    required this.currency,
    required this.title,
  });

  /// Ordered by total, largest first.
  final List<StatsCategory> categories;
  final double total;
  final String currency;

  /// `Expense` or `Income`.
  final String title;

  static const double _size = 212;
  static const double _ring = 22;

  @override
  State<CategoryDonut> createState() => _CategoryDonutState();
}

class _CategoryDonutState extends State<CategoryDonut> {
  int? _selected;

  @override
  void didUpdateWidget(covariant CategoryDonut oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.categories != widget.categories) {
      _selected = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final CategoryDonut(:categories, :total, :currency, :title) = widget;
    final rest = categories
        .skip(_slices)
        .fold<double>(0, (sum, c) => sum + c.total);
    final slices = [
      for (final c in categories.take(_slices))
        (name: c.name, total: c.total, color: apiInk(context, c.color)),
      if (rest > 0)
        (
          name: tr('Other categories', 'Kategori lain'),
          total: rest,
          color: tokens.borderStrong,
        ),
    ];
    String share(double amount) =>
        '${total <= 0 ? 0 : (amount / total * 100).round()}%';
    final description = [
      tr(
        '$title ${shownMoney(total, currency)} by category',
        '$title ${shownMoney(total, currency)} per kategori',
      ),
      for (final slice in slices) '${slice.name} ${share(slice.total)}',
    ].join(', ');
    final selected = _selected == null || _selected! >= slices.length
        ? null
        : slices[_selected!];
    return Semantics(
      label: description,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: SizedBox.square(
              dimension: CategoryDonut._size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    duration: moveDuration(context, 200),
                    PieChartData(
                      startDegreeOffset: -90,
                      sectionsSpace: slices.length > 1 ? 3 : 0,
                      centerSpaceRadius:
                          CategoryDonut._size / 2 - CategoryDonut._ring,
                      pieTouchData: PieTouchData(
                        touchCallback: (event, response) {
                          if (event is! FlTapUpEvent) {
                            return;
                          }
                          final index =
                              response?.touchedSection?.touchedSectionIndex ??
                              -1;
                          setState(
                            () => _selected = index < 0 || index == _selected
                                ? null
                                : index,
                          );
                        },
                      ),
                      sections: [
                        for (final (index, slice) in slices.indexed)
                          PieChartSectionData(
                            value: slice.total,
                            color: selected == null || index == _selected
                                ? slice.color
                                : slice.color.withValues(alpha: 0.3),
                            radius: CategoryDonut._ring,
                            cornerRadius: slices.length > 1 ? 4 : 0,
                            showTitle: false,
                          ),
                      ],
                    ),
                  ),
                  IgnorePointer(
                    child: SizedBox(
                      width: CategoryDonut._size - 2 * CategoryDonut._ring - 32,
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: 1.3,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              selected?.name ?? title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall,
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                selected == null
                                    ? shownMoney(total, currency)
                                    : share(selected.total),
                                style: textTheme.headlineSmall?.copyWith(
                                  fontSize: 24,
                                  fontFeatures: _tabular,
                                ),
                              ),
                            ),
                            if (selected != null)
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  shownMoney(selected.total, currency),
                                  style: textTheme.bodySmall?.copyWith(
                                    fontFeatures: _tabular,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bars for each day or month. Days show either expense or income, because one
/// salary would press the expenses of all other days flat; months show both,
/// side by side.
class TrendChart extends StatefulWidget {
  const TrendChart({
    super.key,
    required this.trend,
    required this.currency,
    required this.isExpense,
  });

  final List<StatsBucket> trend;
  final String currency;
  final bool isExpense;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  /// Bucket whose figures are shown above the chart.
  String? _selected;

  static DateTime _date(String bucket) =>
      DateTime.parse(bucket.length == 7 ? '$bucket-01' : bucket);

  /// Axis label, with the month or year only when the trend spans several.
  String _axisLabel(String bucket) {
    final date = _date(bucket);
    final first = _date(widget.trend.first.bucket);
    final last = _date(widget.trend.last.bucket);
    if (bucket.length == 7) {
      return first.year == last.year
          ? monthShort(date.month)
          : '${date.month}/${date.year % 100}';
    }
    return first.year == last.year && first.month == last.month
        ? '${date.day}'
        : '${date.day}/${date.month}';
  }

  /// A round number that is at least [value].
  static double _niceStep(double value) {
    final power = math
        .pow(10, (math.log(value) / math.ln10).floor())
        .toDouble();
    for (final factor in const [1, 2, 2.5, 5]) {
      if (factor * power >= value) {
        return factor * power;
      }
    }
    return 10 * power;
  }

  double _textWidth(String text, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Widget _legend(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, style: Theme.of(context).textTheme.labelMedium),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final trend = widget.trend;
    if (trend.isEmpty) {
      return Text(
        tr('No trend for this period.', 'Belum ada tren di periode ini.'),
        style: textTheme.bodySmall,
      );
    }
    final small = textTheme.bodySmall;
    final isByMonth = trend.first.bucket.length == 7;
    // These two differ in lightness in both themes, not only in hue.
    final incomeColor = Color.lerp(tokens.bgCanvas, tokens.borderStrong, 0.7)!;
    final expenseColor = tokens.brandAccent;
    List<(double, Color)> bars(StatsBucket bucket) => [
      if (isByMonth || !widget.isExpense)
        (bucket.income, isByMonth ? incomeColor : expenseColor),
      if (isByMonth || widget.isExpense) (bucket.expense, expenseColor),
    ];

    final peak = trend.fold<double>(
      0,
      (peak, b) => bars(b).fold(peak, (peak, bar) => math.max(peak, bar.$1)),
    );
    if (peak <= 0) {
      return Text(
        widget.isExpense
            ? tr(
                'Nothing spent in this period.',
                'Belum ada pengeluaran di periode ini.',
              )
            : tr(
                'Nothing received in this period.',
                'Belum ada pemasukan di periode ini.',
              ),
        style: textTheme.bodySmall,
      );
    }
    final step = _niceStep(peak / 3);
    final top = step * (peak / step).ceil();
    final axisStyle = textTheme.labelSmall?.copyWith(fontFeatures: _tabular);
    var leftWidth = 0.0;
    for (var value = 0.0; value <= top + step / 2; value += step) {
      leftWidth = math.max(
        leftWidth,
        _textWidth(compactAmount(value), axisStyle),
      );
    }
    leftWidth += 8;
    final labelWidth = trend.fold<double>(
      0,
      (max, b) => math.max(max, _textWidth(_axisLabel(b.bucket), axisStyle)),
    );
    final labelHeight =
        MediaQuery.textScalerOf(context).scale(axisStyle?.fontSize ?? 11) * 1.6;
    // The zero of the left axis reaches half a line below the plot.
    final labelGap = labelHeight / 2 + 2;
    final selected = trend.where((b) => b.bucket == _selected).firstOrNull;
    // One group is solid, as today is on the start page; the others are softer.
    final now = DateTime.now();
    final solid =
        selected ??
        trend.lastWhere(
          (b) => !_date(b.bucket).isAfter(now),
          orElse: () => trend.last,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          // Two lines from the start, so that the chart stays in place.
          constraints: BoxConstraints(
            minHeight:
                2 *
                MediaQuery.textScalerOf(
                  context,
                ).scale((small?.fontSize ?? 14) * (small?.height ?? 1.4)),
          ),
          child: Semantics(
            liveRegion: true,
            child: Text(
              selected == null
                  ? tr(
                      'Touch a bar to see its amounts.',
                      'Sentuh batang untuk melihat jumlahnya.',
                    )
                  : tr(
                      '${_longLabel(context, selected.bucket)}\nExpense ${shownMoney(selected.expense, widget.currency)} · Income ${shownMoney(selected.income, widget.currency)}',
                      '${_longLabel(context, selected.bucket)}\nPengeluaran ${shownMoney(selected.expense, widget.currency)} · Pemasukan ${shownMoney(selected.income, widget.currency)}',
                    ),
              key: const Key('stats_trend_details'),
              style: small?.copyWith(
                color: selected == null ? null : tokens.textPrimary,
                fontFeatures: _tabular,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 188,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slot = (constraints.maxWidth - leftWidth) / trend.length;
              // Every nth label, so that neighbours never touch.
              final every = math.max(1, ((labelWidth + 6) / slot).ceil());
              final rod = isByMonth
                  ? math.min(12.0, slot * 0.36)
                  : math.min(18.0, slot * 0.66);
              return BarChart(
                duration: moveDuration(context, 200),
                BarChartData(
                  minY: 0,
                  maxY: top,
                  alignment: BarChartAlignment.spaceAround,
                  borderData: FlBorderData(show: false),
                  gridData: FlGridData(
                    drawVerticalLine: false,
                    horizontalInterval: step,
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: tokens.borderSubtle, strokeWidth: 1),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(),
                    rightTitles: const AxisTitles(),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: step,
                        reservedSize: leftWidth,
                        getTitlesWidget: (value, meta) => SideTitleWidget(
                          meta: meta,
                          space: 8,
                          child: Text(compactAmount(value), style: axisStyle),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: labelHeight + labelGap,
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index % every != 0) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            space: labelGap,
                            fitInside: SideTitleFitInsideData.fromTitleMeta(
                              meta,
                              distanceFromEdge: 0,
                            ),
                            child: Text(
                              _axisLabel(trend[index].bucket),
                              style: axisStyle,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    handleBuiltInTouches: false,
                    allowTouchBarBackDraw: true,
                    touchExtraThreshold: EdgeInsets.symmetric(
                      horizontal: slot / 2,
                    ),
                    touchCallback: (event, response) {
                      final spot = response?.spot;
                      if (spot == null || !event.isInterestedForInteractions) {
                        return;
                      }
                      final bucket = trend[spot.touchedBarGroupIndex].bucket;
                      if (bucket != _selected) {
                        setState(() => _selected = bucket);
                      }
                    },
                  ),
                  barGroups: [
                    for (var i = 0; i < trend.length; i++)
                      BarChartGroupData(
                        x: i,
                        barsSpace: 2,
                        barRods: [
                          for (final (amount, color) in bars(trend[i]))
                            BarChartRodData(
                              toY: amount,
                              color: trend[i] == solid
                                  ? color
                                  : Color.lerp(tokens.bgCanvas, color, 0.42),
                              width: rod,
                              borderRadius: BorderRadius.circular(
                                math.min(4, rod / 2),
                              ),
                              // Invisible; makes the whole column touchable.
                              backDrawRodData: BackgroundBarChartRodData(
                                show: true,
                                toY: top,
                                color: Colors.transparent,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        if (isByMonth) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            children: [
              _legend(tr('Income (left)', 'Pemasukan (kiri)'), incomeColor),
              _legend(
                tr('Expense (right)', 'Pengeluaran (kanan)'),
                expenseColor,
              ),
            ],
          ),
        ],
      ],
    );
  }

  String _longLabel(BuildContext context, String bucket) {
    final localizations = MaterialLocalizations.of(context);
    return bucket.length == 7
        ? localizations.formatMonthYear(_date(bucket))
        : localizations.formatShortDate(_date(bucket));
  }
}
