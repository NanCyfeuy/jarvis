import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/month_grid.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';

/// Short form for a calendar cell, for example `45K` or `1,2jt`; dots while
/// amounts are hidden.
String compactAmount(double amount) {
  if (amountsHidden.value) {
    return '•••';
  }
  final units = appLanguage.value == AppLanguage.id
      ? const ['', 'rb', 'jt', 'M', 'T']
      : const ['', 'K', 'M', 'B', 'T'];
  var value = amount.abs();
  var unit = 0;
  while (unit < units.length - 1 && value >= 999.95) {
    value /= 1000;
    unit++;
  }
  final text = value.toStringAsFixed(1);
  final short = text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  final digits = tr(short, short.replaceAll('.', ','));
  return '${amount < 0 ? '-' : ''}$digits${units[unit]}';
}

class CalendarView extends StatefulWidget {
  const CalendarView({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  late final CalendarController _calendar = CalendarController(
    widget.controller,
  );

  @override
  void dispose() {
    _calendar.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait([widget.controller.load(), _calendar.reload()]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _calendar,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildMonth(context)),
            ..._buildDay(context),
            const SliverToBoxAdapter(
              child: SizedBox(height: JarvisSpacing.sectionGap),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMonth(BuildContext context) {
    final data = _calendar.data;
    final error = _calendar.monthError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MonthBar(
          keyPrefix: 'calendar',
          month: _calendar.month,
          onShift: _calendar.shiftMonth,
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: RetryMessage(
              message: error,
              retryKey: const Key('calendar_retry'),
              onRetry: _calendar.reload,
            ),
          ),
        if (data == null && _calendar.isLoadingMonth)
          const LinearProgressIndicator(minHeight: 2),
        if (data != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: _Totals(data: data),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: MonthGrid(month: _calendar.month, cellOf: _buildCell),
        ),
      ],
    );
  }

  Widget _buildCell(DateTime day) {
    final days = _calendar.data?.days;
    final totals = days?[dateParam(day)];
    final peak = days?.values.fold<double>(
      0,
      (peak, day) => max(peak, day.expense),
    );
    return _DayCell(
      key: Key('calendar_day_${dateParam(day)}'),
      day: day,
      totals: totals,
      heat: totals == null || peak == null || peak <= 0
          ? 0
          : totals.expense / peak,
      selected: _calendar.selectedDay == day,
      today: DateUtils.isSameDay(day, DateTime.now()),
      onTap: () => _calendar.selectDay(day),
    );
  }

  List<Widget> _buildDay(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final day = _calendar.selectedDay;
    if (day == null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              tr(
                'Touch a day to see its transactions.',
                'Sentuh satu hari untuk melihat transaksinya.',
              ),
              style: textTheme.bodySmall,
            ),
          ),
        ),
      ];
    }
    final error = _calendar.dayError;
    final entries = _calendar.dayEntries;
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
              child: Semantics(
                header: true,
                child: Text(
                  MaterialLocalizations.of(context).formatMediumDate(day),
                  style: textTheme.titleSmall,
                ),
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: RetryMessage(
                  message: error,
                  retryKey: const Key('calendar_day_retry'),
                  onRetry: _calendar.reload,
                ),
              ),
            if (!_calendar.hasDayEntries && _calendar.isLoadingDay)
              const LinearProgressIndicator(minHeight: 2),
            if (_calendar.hasDayEntries && entries.isEmpty)
              EmptyText(
                tr(
                  'No transactions on this day.',
                  'Tidak ada transaksi di hari ini.',
                ),
              ),
            if (entries.isNotEmpty)
              AppCard(
                isPlain: true,
                children: [
                  for (final entry in entries)
                    EntryRow(
                      key: Key('calendar_tx_${entry.transaction!.id}'),
                      entry: entry,
                      finance: widget.controller,
                    ),
                ],
              ),
          ],
        ),
      ),
    ];
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.data});

  final CalendarMonth data;

  Widget _total(
    BuildContext context,
    String id,
    String label,
    String amount, [
    Color? color,
  ]) {
    final textTheme = Theme.of(context).textTheme;
    final isWide = _isWide(context);
    final parts = [
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, style: textTheme.bodySmall),
        ),
      ),
      SizedBox(height: 2, width: isWide ? null : 12),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            amount,
            style: textTheme.titleSmall?.copyWith(
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    ];
    return isWide
        ? Expanded(
            child: Column(
              key: Key('calendar_$id'),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: parts,
            ),
          )
        : Row(
            key: Key('calendar_$id'),
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: parts,
          );
  }

  /// Whether the three stand beside each other. Very large text needs a line
  /// for each.
  static bool _isWide(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(10) <= 15;

  @override
  Widget build(BuildContext context) => Flex(
    direction: _isWide(context) ? Axis.horizontal : Axis.vertical,
    crossAxisAlignment: _isWide(context)
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: _isWide(context) ? 12 : 4,
    children: [
      _total(
        context,
        'expense',
        tr('Expense', 'Pengeluaran'),
        shownMoney(data.totalExpense, data.currency),
      ),
      _total(
        context,
        'income',
        tr('Income', 'Pemasukan'),
        shownMoney(data.totalIncome, data.currency),
        context.jarvis.semanticSuccess,
      ),
      _total(
        context,
        'net',
        tr('Net', 'Selisih'),
        signedMoney(data.net, data.currency),
      ),
    ],
  );
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.day,
    required this.totals,
    required this.heat,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final DateTime day;
  final CalendarDayTotals? totals;

  /// What was spent, as a part of the most expensive day.
  final double heat;
  final bool selected;
  final bool today;
  final VoidCallback onTap;

  Widget _line(BuildContext context, String text, Color color) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final income = totals?.income ?? 0;
    final expense = totals?.expense ?? 0;
    final radius = BorderRadius.circular(JarvisRadii.input);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
          foregroundDecoration: today && !selected
              ? BoxDecoration(
                  border: Border.all(color: tokens.brandAccent, width: 2),
                  borderRadius: radius,
                )
              : null,
          decoration: BoxDecoration(
            // The more was spent, the deeper the colour.
            color: selected
                ? tokens.brandAccent
                : heat > 0
                ? tokens.brandAccent.withValues(alpha: 0.05 + 0.17 * heat)
                : null,
            borderRadius: radius,
          ),
          child: Column(
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: selected
                        ? tokens.brandOnAccent
                        : tokens.textPrimary,
                    fontWeight: today ? FontWeight.w700 : null,
                  ),
                ),
              ),
              // Empty lines keep every cell of a week the same height.
              _line(
                context,
                expense == 0 ? ' ' : compactAmount(expense),
                selected ? tokens.brandOnAccent : tokens.textPrimary,
              ),
              _line(
                context,
                income == 0
                    ? ' '
                    : '${amountsHidden.value ? '' : '+'}${compactAmount(income)}',
                selected ? tokens.brandOnAccent : tokens.semanticSuccess,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
