import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';

/// Short form for a calendar cell, for example `45K` or `1,2jt`.
String compactAmount(double amount) {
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
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: JarvisSpacing.screenHorizontal,
        vertical: JarvisSpacing.buttonGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MonthBar(
            keyPrefix: 'calendar',
            month: _calendar.month,
            onShift: _calendar.shiftMonth,
          ),
          if (error != null)
            RetryMessage(
              message: error,
              retryKey: const Key('calendar_retry'),
              onRetry: _calendar.reload,
            ),
          if (data == null && _calendar.isLoadingMonth)
            const LinearProgressIndicator(),
          const SizedBox(height: JarvisSpacing.buttonGap),
          if (data != null) ...[
            _Totals(data: data),
            const SizedBox(height: JarvisSpacing.sectionGap),
          ],
          _buildGrid(context),
        ],
      ),
    );
  }

  Widget _buildGrid(BuildContext context) {
    final month = _calendar.month;
    final localizations = MaterialLocalizations.of(context);
    final style = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: context.jarvis.textSecondary);
    // Empty cells before the 1st, with weeks starting on Monday.
    final leading = month.weekday - DateTime.monday;
    final length = DateUtils.getDaysInMonth(month.year, month.month);
    final cells = ((leading + length) / 7).ceil() * 7;
    // narrowWeekdays starts on Sunday.
    final weekdays = [
      for (var i = 1; i <= 7; i++) localizations.narrowWeekdays[i % 7],
    ];
    return Column(
      children: [
        Row(
          children: [
            for (final weekday in weekdays)
              Expanded(
                child: Text(weekday, textAlign: TextAlign.center, style: style),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var week = 0; week < cells; week += 7)
          Row(
            children: [
              for (var i = week; i < week + 7; i++)
                Expanded(
                  child: i < leading || i >= leading + length
                      ? const SizedBox.shrink()
                      : _buildCell(
                          DateTime(month.year, month.month, i - leading + 1),
                        ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildCell(DateTime day) {
    return _DayCell(
      key: Key('calendar_day_${dateParam(day)}'),
      day: day,
      totals: _calendar.data?.days[dateParam(day)],
      selected: _calendar.selectedDay == day,
      today: DateUtils.isSameDay(day, DateTime.now()),
      onTap: () => _calendar.selectDay(day),
    );
  }

  List<Widget> _buildDay(BuildContext context) {
    final day = _calendar.selectedDay;
    if (day == null) {
      return const [];
    }
    final error = _calendar.dayError;
    final entries = _calendar.dayEntries;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: JarvisSpacing.screenHorizontal,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                MaterialLocalizations.of(context).formatMediumDate(day),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (error != null)
                RetryMessage(
                  message: error,
                  retryKey: const Key('calendar_day_retry'),
                  onRetry: _calendar.reload,
                ),
              if (!_calendar.hasDayEntries && _calendar.isLoadingDay)
                const LinearProgressIndicator(),
              if (_calendar.hasDayEntries && entries.isEmpty)
                Text(tr('No transactions on this day.', 'Tidak ada transaksi di hari ini.')),
            ],
          ),
        ),
      ),
      if (entries.isNotEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: AppCard(
              children: [
                for (final entry in entries)
                  EntryRow(
                    key: Key('calendar_tx_${entry.transaction!.id}'),
                    entry: entry,
                    finance: widget.controller,
                  ),
              ],
            ),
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
    String amount,
    Color color,
  ) {
    final textTheme = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        key: Key('calendar_$id'),
        children: [
          Text(
            label,
            style: textTheme.bodySmall?.copyWith(
              color: context.jarvis.textSecondary,
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              amount,
              style: textTheme.bodyMedium?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
        child: Row(
          children: [
            _total(
              context,
              'income',
              tr('Income', 'Pemasukan'),
              formatMoney(data.totalIncome, data.currency),
              tokens.semanticSuccess,
            ),
            const SizedBox(width: JarvisSpacing.buttonGap),
            _total(
              context,
              'expense',
              tr('Expense', 'Pengeluaran'),
              formatMoney(data.totalExpense, data.currency),
              tokens.textPrimary,
            ),
            const SizedBox(width: JarvisSpacing.buttonGap),
            _total(
              context,
              'net',
              tr('Net', 'Selisih'),
              signedMoney(data.net, data.currency),
              tokens.textPrimary,
            ),
          ],
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    super.key,
    required this.day,
    required this.totals,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final DateTime day;
  final CalendarDayTotals? totals;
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
    final radius = BorderRadius.circular(JarvisRadii.badge);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: JarvisSpacing.minTouchTarget,
          ),
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 1),
          decoration: BoxDecoration(
            color: selected ? tokens.brandAccentContainer : null,
            borderRadius: radius,
            border: Border.all(
              color: today ? tokens.brandAccent : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '${day.day}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected
                      ? tokens.brandOnAccentContainer
                      : tokens.textPrimary,
                  fontWeight: today ? FontWeight.w700 : null,
                ),
              ),
              // Empty lines keep every cell of a week the same height.
              _line(
                context,
                income == 0 ? ' ' : compactAmount(income),
                tokens.semanticSuccess,
              ),
              _line(
                context,
                expense == 0 ? ' ' : compactAmount(expense),
                tokens.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
