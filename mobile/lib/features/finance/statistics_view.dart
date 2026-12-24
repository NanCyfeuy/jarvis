import 'package:flutter/material.dart';

import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'category_sheet.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'statistics_charts.dart';

const _tabular = [FontFeature.tabularFigures()];

class StatisticsView extends StatefulWidget {
  const StatisticsView({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<StatisticsView> createState() => _StatisticsViewState();
}

class _StatisticsViewState extends State<StatisticsView> {
  late final StatisticsController _stats = StatisticsController(
    widget.controller,
  );
  String _kind = 'expense';

  @override
  void dispose() {
    _stats.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    await Future.wait([widget.controller.load(), _stats.reload()]);
  }

  Future<void> _pickRange() async {
    final first = DateTime(2000);
    final last = DateTime(DateTime.now().year + 1, 12, 31);
    DateTime clamp(DateTime day) => day.isBefore(first)
        ? first
        : day.isAfter(last)
        ? last
        : day;
    final range = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: last,
      initialDateRange: DateTimeRange(
        start: clamp(_stats.start),
        end: clamp(_stats.end),
      ),
    );
    if (range != null && mounted) {
      _stats.showRange(range.start, range.end);
    }
  }

  void _openCategory(FinanceStats data, StatsCategory category) {
    showFinanceSheet<void>(
      context,
      (_) => CategorySheet(
        finance: widget.controller,
        category: category,
        txType: _kind,
        start: _stats.start,
        end: _stats.end,
        currency: data.currency,
        walletId: _stats.walletId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_stats, widget.controller]),
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(
            horizontal: JarvisSpacing.screenHorizontal,
            vertical: JarvisSpacing.buttonGap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _buildContent(context),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildContent(BuildContext context) {
    final data = _stats.data;
    final error = _stats.errorMessage;
    return [
      _buildPeriod(context),
      ..._buildWalletChoice(context),
      if (error != null)
        RetryMessage(
          message: error,
          retryKey: const Key('stats_retry'),
          onRetry: _stats.reload,
        ),
      if (data == null && _stats.isLoading)
        const Padding(
          padding: EdgeInsets.only(top: JarvisSpacing.sectionGap),
          child: LinearProgressIndicator(),
        ),
      if (data != null) ...[
        const SizedBox(height: JarvisSpacing.sectionGap),
        _Summary(data: data),
        if (data.transactionCount == 0)
          Padding(
            key: const Key('stats_empty'),
            padding: const EdgeInsets.all(JarvisSpacing.topBarHorizontal),
            child: Text(
              'No transactions in this period.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.jarvis.textSecondary,
              ),
            ),
          )
        else ...[
          ..._buildCategories(context, data),
          _heading(context, 'Trend'),
          _card(
            TrendChart(
              key: const Key('stats_trend'),
              trend: data.trend,
              currency: data.currency,
            ),
          ),
          if (_stats.walletId == null && data.byWallet.isNotEmpty) ...[
            _heading(context, 'Wallets'),
            for (final wallet in data.byWallet)
              _WalletRow(
                key: Key('stats_wallet_row_${wallet.walletId}'),
                wallet: wallet,
                archived: widget.controller.archivedWallets.any(
                  (w) => w.id == wallet.walletId,
                ),
                currency: data.currency,
              ),
          ],
        ],
      ],
    ];
  }

  Widget _buildPeriod(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final period = _stats.period;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: JarvisSpacing.buttonGap,
          children: [
            OptionChip(
              key: const Key('stats_period_month'),
              label: 'Month',
              selected: period == StatsPeriod.month,
              onSelected: _stats.showMonth,
            ),
            OptionChip(
              key: const Key('stats_period_year'),
              label: 'Year',
              selected: period == StatsPeriod.year,
              onSelected: _stats.showYear,
            ),
            OptionChip(
              key: const Key('stats_period_custom'),
              label: 'Custom',
              selected: period == StatsPeriod.custom,
              onSelected: _pickRange,
            ),
          ],
        ),
        if (period == StatsPeriod.custom)
          OutlinedButton.icon(
            key: const Key('stats_range'),
            onPressed: _pickRange,
            icon: const Icon(Icons.date_range, size: 18),
            label: Text(
              '${localizations.formatShortDate(_stats.start)} – '
              '${localizations.formatShortDate(_stats.end)}',
              textAlign: TextAlign.center,
            ),
          )
        else
          Row(
            children: [
              IconButton(
                key: const Key('stats_prev'),
                tooltip: period == StatsPeriod.month
                    ? 'Previous month'
                    : 'Previous year',
                onPressed: () => _stats.shift(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  period == StatsPeriod.month
                      ? localizations.formatMonthYear(_stats.month)
                      : '${_stats.year}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                key: const Key('stats_next'),
                tooltip: period == StatsPeriod.month
                    ? 'Next month'
                    : 'Next year',
                onPressed: () => _stats.shift(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  List<Widget> _buildWalletChoice(BuildContext context) {
    final tokens = context.jarvis;
    final wallets = widget.controller.wallets;
    final currencies = {for (final wallet in wallets) wallet.currency};
    return [
      Wrap(
        spacing: JarvisSpacing.buttonGap,
        children: [
          OptionChip(
            key: const Key('stats_wallet_all'),
            label: 'All',
            selected: _stats.walletId == null,
            onSelected: () => _stats.setWallet(null),
          ),
          for (final wallet in wallets)
            OptionChip(
              key: Key('stats_wallet_${wallet.id}'),
              label: wallet.isArchived
                  ? '${wallet.name} (archived)'
                  : wallet.name,
              icon: walletIconData(wallet.icon),
              iconColor: apiColor(wallet.color, tokens.brandAccent),
              selected: _stats.walletId == wallet.id,
              onSelected: () => _stats.setWallet(wallet.id),
            ),
        ],
      ),
      if (_stats.walletId == null && currencies.length > 1)
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final currency in currencies)
              OptionChip(
                key: Key('stats_currency_$currency'),
                label: currency,
                selected: _stats.currency == currency,
                onSelected: () => _stats.setCurrency(currency),
              ),
          ],
        ),
    ];
  }

  List<Widget> _buildCategories(BuildContext context, FinanceStats data) {
    final expense = _kind == 'expense';
    final categories = expense ? data.expenseByCategory : data.incomeByCategory;
    return [
      _heading(context, 'Categories'),
      Wrap(
        spacing: JarvisSpacing.buttonGap,
        children: [
          for (final (kind, label) in const [
            ('expense', 'Expense'),
            ('income', 'Income'),
          ])
            OptionChip(
              key: Key('stats_kind_$kind'),
              label: label,
              selected: _kind == kind,
              onSelected: () => setState(() => _kind = kind),
            ),
        ],
      ),
      if (categories.isEmpty)
        Padding(
          padding: const EdgeInsets.all(JarvisSpacing.sectionGap),
          child: Text('No $_kind in this period.', textAlign: TextAlign.center),
        )
      else ...[
        CategoryDonut(
          key: const Key('stats_donut'),
          categories: categories,
          total: expense ? data.totalExpense : data.totalIncome,
          currency: data.currency,
          title: expense ? 'Expense' : 'Income',
        ),
        for (final category in categories)
          _CategoryRow(
            key: Key('stats_category_${category.key}'),
            category: category,
            currency: data.currency,
            onTap: () => _openCategory(data, category),
          ),
      ],
    ];
  }

  Widget _heading(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(
        top: JarvisSpacing.topBarHorizontal,
        bottom: JarvisSpacing.buttonGap,
      ),
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      ),
    );
  }

  Widget _card(Widget child) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
        child: child,
      ),
    );
  }
}

/// A label and its amount, which shrinks instead of overflowing.
class _Figure extends StatelessWidget {
  const _Figure({
    super.key,
    required this.label,
    required this.value,
    this.color,
  });

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: textTheme.bodyMedium?.copyWith(
                color: context.jarvis.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: JarvisSpacing.buttonGap),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value,
                  style: textTheme.titleMedium?.copyWith(
                    color: color,
                    fontFeatures: _tabular,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.data});

  final FinanceStats data;

  String get _change {
    final previous = data.previousExpense;
    if (previous == 0) {
      return 'No expense in the previous period to compare with.';
    }
    final difference = data.totalExpense - previous;
    final percent = (difference.abs() / previous * 100).round();
    if (percent == 0) {
      return 'Expense is about the same as in the previous period.';
    }
    return 'Expense is $percent% ${difference > 0 ? 'more' : 'less'} '
        'than in the previous period.';
  }

  @override
  Widget build(BuildContext context) {
    final currency = data.currency;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Figure(
              key: const Key('stats_income'),
              label: 'Income',
              value: formatMoney(data.totalIncome, currency),
              color: context.jarvis.semanticSuccess,
            ),
            _Figure(
              key: const Key('stats_expense'),
              label: 'Expense',
              value: formatMoney(data.totalExpense, currency),
            ),
            _Figure(
              key: const Key('stats_net'),
              label: 'Net',
              value: signedMoney(data.net, currency),
            ),
            _Figure(
              key: const Key('stats_average'),
              label: 'Average expense per day',
              value: formatMoney(data.averageDailyExpense, currency),
            ),
            const SizedBox(height: JarvisSpacing.buttonGap),
            KeyedSubtree(
              key: const Key('stats_change'),
              child: Text(
                _change,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// An icon on its color, a name with a detail line, and amounts.
class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
    required this.amounts,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final List<String> amounts;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final detail = subtitle;
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: color,
              child: Icon(icon, size: 18, color: onApiColor(color)),
            ),
            const SizedBox(width: JarvisSpacing.sectionGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium,
                  ),
                  if (detail != null) Text(detail, style: textTheme.bodySmall),
                ],
              ),
            ),
            const SizedBox(width: JarvisSpacing.buttonGap),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: constraints.maxWidth * 0.45,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final amount in amounts)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        amount,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: _tabular,
                        ),
                      ),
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

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    super.key,
    required this.category,
    required this.currency,
    required this.onTap,
  });

  final StatsCategory category;
  final String currency;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final share = category.sharePercent.toStringAsFixed(1);
    final count = category.count;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: _StatsRow(
          icon: categoryIconData(category.icon),
          color: apiColor(category.color, context.jarvis.bgSurfaceRaised),
          title: category.name,
          subtitle:
              '${share.endsWith('.0') ? share.substring(0, share.length - 2) : share}%'
              ' · $count ${count == 1 ? 'transaction' : 'transactions'}',
          amounts: [formatMoney(category.total, currency)],
        ),
      ),
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow({
    super.key,
    required this.wallet,
    required this.archived,
    required this.currency,
  });

  final StatsWallet wallet;
  final bool archived;
  final String currency;

  @override
  Widget build(BuildContext context) {
    return _StatsRow(
      icon: walletIconData(wallet.icon),
      color: apiColor(wallet.color, context.jarvis.bgSurfaceRaised),
      title: archived ? '${wallet.name} (archived)' : wallet.name,
      amounts: [
        'In ${formatMoney(wallet.income, currency)}',
        'Out ${formatMoney(wallet.expense, currency)}',
      ],
    );
  }
}
