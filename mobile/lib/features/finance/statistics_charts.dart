import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import 'calendar_view.dart';
import 'finance_ui.dart';

/// Largest categories with their own slice; the rest share one.
const _slices = 6;

/// Shares of the categories, which are listed in full next to it.
class CategoryDonut extends StatelessWidget {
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

  static const double _size = 208;
  static const double _ring = 26;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final largest = categories.take(_slices).toList();
    final rest = categories
        .skip(_slices)
        .fold<double>(0, (sum, c) => sum + c.total);
    final description = [
      tr(
        '$title ${formatMoney(total, currency)} by category',
        '$title ${formatMoney(total, currency)} per kategori',
      ),
      for (final c in largest) '${c.name} ${c.sharePercent.round()}%',
      if (rest > 0 && total > 0)
        tr('other categories ${(rest / total * 100).round()}%', 'kategori lain ${(rest / total * 100).round()}%'),
    ].join(', ');
    return Semantics(
      label: description,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: JarvisSpacing.sectionGap,
          ),
          child: Center(
            child: SizedBox.square(
              dimension: _size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PieChart(
                    PieChartData(
                      startDegreeOffset: -90,
                      sectionsSpace: 2,
                      centerSpaceRadius: _size / 2 - _ring,
                      pieTouchData: PieTouchData(enabled: false),
                      sections: [
                        for (final c in largest)
                          PieChartSectionData(
                            value: c.total,
                            color: apiColor(c.color, tokens.textSecondary),
                            radius: _ring,
                            showTitle: false,
                          ),
                        if (rest > 0)
                          PieChartSectionData(
                            value: rest,
                            color: tokens.borderStrong,
                            radius: _ring,
                            showTitle: false,
                          ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: _size - 2 * _ring - 24,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(currency, style: textTheme.bodySmall),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            formatMoney(total, ''),
                            style: textTheme.titleLarge?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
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

/// Income and expense per day or month, side by side.
class TrendChart extends StatefulWidget {
  const TrendChart({super.key, required this.trend, required this.currency});

  final List<StatsBucket> trend;
  final String currency;

  @override
  State<TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<TrendChart> {
  /// Bucket whose figures are shown below the chart.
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
          ? monthName(date.month).substring(0, 3)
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
        Container(width: 12, height: 12, color: color),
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
      return Text(tr('No trend for this period.', 'Belum ada tren di periode ini.'));
    }
    // These two differ in lightness in both themes, not only in hue.
    final incomeColor = tokens.brandAccent;
    final expenseColor = tokens.textPrimary;

    final peak = trend.fold<double>(
      0,
      (max, b) => math.max(max, math.max(b.income, b.expense)),
    );
    final step = peak <= 0 ? 1.0 : _niceStep(peak / 4);
    final top = step * math.max(1, (peak / step).ceil());
    final axisStyle = textTheme.labelSmall;
    var leftWidth = 0.0;
    for (var value = 0.0; value <= top + step / 2; value += step) {
      leftWidth = math.max(
        leftWidth,
        _textWidth(compactAmount(value), axisStyle),
      );
    }
    leftWidth += 6;
    final labelWidth = trend.fold<double>(
      0,
      (max, b) => math.max(max, _textWidth(_axisLabel(b.bucket), axisStyle)),
    );
    final labelHeight =
        MediaQuery.textScalerOf(context).scale(axisStyle?.fontSize ?? 11) * 1.6;
    // The zero of the left axis reaches half a line below the plot.
    final labelGap = labelHeight / 2 + 2;
    final selected = trend.where((b) => b.bucket == _selected).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: JarvisSpacing.topBarHorizontal,
          children: [
            _legend(tr('Income (left)', 'Pemasukan (kiri)'), incomeColor),
            _legend(tr('Expense (right)', 'Pengeluaran (kanan)'), expenseColor),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        SizedBox(
          height: 200,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slot = (constraints.maxWidth - leftWidth) / trend.length;
              // Every nth label, so that neighbours never touch.
              final every = math.max(1, ((labelWidth + 6) / slot).ceil());
              final rod = math.min(12.0, slot * 0.38);
              return BarChart(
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
                          space: 4,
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
                        barsSpace: slot * 0.06,
                        barRods: [
                          for (final (amount, color) in [
                            (trend[i].income, incomeColor),
                            (trend[i].expense, expenseColor),
                          ])
                            BarChartRodData(
                              toY: amount,
                              // The selected group stands out from the others.
                              color: selected == null || trend[i] == selected
                                  ? color
                                  : color.withValues(alpha: 0.4),
                              width: rod,
                              borderRadius: BorderRadius.circular(rod / 3),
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
        const SizedBox(height: JarvisSpacing.buttonGap),
        Semantics(
          liveRegion: true,
          child: Text(
            selected == null
                ? tr('Touch a bar to see its amounts.', 'Sentuh batang untuk melihat jumlahnya.')
                : tr('${_longLabel(context, selected.bucket)}\nIncome ${formatMoney(selected.income, widget.currency)}\nExpense ${formatMoney(selected.expense, widget.currency)}', '${_longLabel(context, selected.bucket)}\nPemasukan ${formatMoney(selected.income, widget.currency)}\nPengeluaran ${formatMoney(selected.expense, widget.currency)}'),
            key: const Key('stats_trend_details'),
            style: textTheme.bodySmall,
          ),
        ),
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
