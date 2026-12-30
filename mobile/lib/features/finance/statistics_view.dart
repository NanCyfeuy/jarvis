import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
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
          padding: const EdgeInsets.only(top: 4, bottom: 96),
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: RetryMessage(
            message: error,
            retryKey: const Key('stats_retry'),
            onRetry: _stats.reload,
          ),
        ),
      if (data == null && _stats.isLoading)
        const Padding(
          padding: EdgeInsets.all(32),
          child: Center(child: CircularProgressIndicator()),
        ),
      if (data != null) ...[
        const SizedBox(height: 16),
        _Kinds(
          data: data,
          kind: _kind,
          onSelect: (kind) => setState(() => _kind = kind),
        ),
        if (data.transactionCount == 0)
          EmptyText(
            key: const Key('stats_empty'),
            tr(
              'No transactions in this period.',
              'Tidak ada transaksi di periode ini.',
            ),
          )
        else ...[
          ..._buildKind(context, data),
          if (_stats.walletId == null && data.byWallet.isNotEmpty) ...[
            const SizedBox(height: 16),
            AppCard(
              isPlain: true,
              title: tr('Wallets', 'Dompet'),
              children: [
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
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: SegmentBar(
            segments: [
              (
                key: const Key('stats_period_month'),
                label: tr('Month', 'Bulan'),
              ),
              (key: const Key('stats_period_year'), label: tr('Year', 'Tahun')),
              (
                key: const Key('stats_period_custom'),
                label: tr('Custom', 'Pilih tanggal'),
              ),
            ],
            selected: period.index,
            onSelect: (index) => switch (StatsPeriod.values[index]) {
              StatsPeriod.month => _stats.showMonth(),
              StatsPeriod.year => _stats.showYear(),
              StatsPeriod.custom => _pickRange(),
            },
          ),
        ),
        if (period == StatsPeriod.custom)
          AppRow(
            key: const Key('stats_range'),
            minHeight: 48,
            onTap: _pickRange,
            title:
                '${localizations.formatShortDate(_stats.start)} – '
                '${localizations.formatShortDate(_stats.end)}',
            titleStyle: Theme.of(context).textTheme.titleSmall,
            keepsTrailing: true,
            trailing: Icon(
              LucideIcons.calendarRange,
              size: 20,
              color: context.jarvis.textSecondary,
            ),
          )
        else
          PeriodBar(
            title: period == StatsPeriod.month
                ? localizations.formatMonthYear(_stats.month)
                : '${_stats.year}',
            previousKey: const Key('stats_prev'),
            previousLabel: period == StatsPeriod.month
                ? tr('Previous month', 'Bulan sebelumnya')
                : tr('Previous year', 'Tahun sebelumnya'),
            nextKey: const Key('stats_next'),
            nextLabel: period == StatsPeriod.month
                ? tr('Next month', 'Bulan berikutnya')
                : tr('Next year', 'Tahun berikutnya'),
            onShift: _stats.shift,
          ),
      ],
    );
  }

  List<Widget> _buildWalletChoice(BuildContext context) {
    final wallets = widget.controller.wallets;
    final currencies = {for (final wallet in wallets) wallet.currency};
    return [
      ChipLine(
        inset: 16,
        children: [
          OptionChip(
            key: const Key('stats_wallet_all'),
            label: tr('All wallets', 'Semua dompet'),
            selected: _stats.walletId == null,
            onSelected: () => _stats.setWallet(null),
          ),
          for (final wallet in wallets)
            OptionChip(
              key: Key('stats_wallet_${wallet.id}'),
              label: _walletName(wallet.name, wallet.isArchived),
              icon: walletIconData(wallet.icon),
              iconColor: apiInk(context, wallet.color),
              selected: _stats.walletId == wallet.id,
              onSelected: () => _stats.setWallet(wallet.id),
            ),
        ],
      ),
      if (_stats.walletId == null && currencies.length > 1)
        ChipLine(
          inset: 16,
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

  /// What was spent, or what came in, by time and by category.
  List<Widget> _buildKind(BuildContext context, FinanceStats data) {
    final expense = _kind == 'expense';
    final categories = expense ? data.expenseByCategory : data.incomeByCategory;
    final total = expense ? data.totalExpense : data.totalIncome;
    final isByMonth =
        data.trend.isNotEmpty && data.trend.first.bucket.length == 7;
    return [
      const SizedBox(height: 20),
      _heading(
        context,
        isByMonth ? tr('By month', 'Per bulan') : tr('By day', 'Per hari'),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TrendChart(
          key: const Key('stats_trend'),
          trend: data.trend,
          currency: data.currency,
          isExpense: expense,
        ),
      ),
      const SizedBox(height: 24),
      _Facts(data: data),
      const SizedBox(height: 24),
      _heading(context, tr('Categories', 'Kategori')),
      if (categories.isEmpty)
        EmptyText(
          expense
              ? tr(
                  'No expense in this period.',
                  'Belum ada pengeluaran di periode ini.',
                )
              : tr(
                  'No income in this period.',
                  'Belum ada pemasukan di periode ini.',
                ),
        )
      else ...[
        CategoryDonut(
          key: const Key('stats_donut'),
          categories: categories,
          total: total,
          currency: data.currency,
          title: expense
              ? tr('Expense', 'Pengeluaran')
              : tr('Income', 'Pemasukan'),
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
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      ),
    );
  }
}

String _walletName(String name, bool isArchived) =>
    isArchived ? tr('$name (archived)', '$name (diarsipkan)') : name;

/// What was spent and what came in. The chosen one leads, and the charts below
/// show it.
class _Kinds extends StatelessWidget {
  const _Kinds({
    required this.data,
    required this.kind,
    required this.onSelect,
  });

  final FinanceStats data;
  final String kind;
  final ValueChanged<String> onSelect;

  String get _change {
    final previous = data.previousExpense;
    if (previous == 0) {
      return tr(
        'No expense in the previous period to compare with.',
        'Belum ada pengeluaran di periode sebelumnya untuk dibandingkan.',
      );
    }
    final difference = data.totalExpense - previous;
    final percent = (difference.abs() / previous * 100).round();
    if (percent == 0) {
      return tr(
        'Expense is about the same as in the previous period.',
        'Pengeluaran hampir sama dengan periode sebelumnya.',
      );
    }
    return tr(
      'Expense is $percent% ${difference > 0 ? 'more' : 'less'} than in the previous period.',
      'Pengeluaran $percent% ${difference > 0 ? 'lebih banyak' : 'lebih sedikit'} dari periode sebelumnya.',
    );
  }

  Widget _figure(
    BuildContext context,
    String kind,
    String label,
    double amount,
  ) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isSelected = kind == this.kind;
    return Expanded(
      child: Semantics(
        button: true,
        selected: isSelected,
        child: InkWell(
          key: Key('stats_kind_$kind'),
          onTap: () => onSelect(kind),
          borderRadius: BorderRadius.circular(JarvisRadii.input),
          child: Padding(
            key: Key('stats_$kind'),
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label, style: textTheme.bodySmall),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatMoney(amount, data.currency),
                    style: textTheme.headlineSmall?.copyWith(
                      fontSize: 26,
                      color: isSelected ? null : tokens.textSecondary,
                      fontWeight: isSelected ? null : FontWeight.w500,
                      fontFeatures: _tabular,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 3,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? tokens.brandAccent
                        : tokens.bgSurfaceRaised,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            spacing: 4,
            children: [
              _figure(
                context,
                'expense',
                tr('Expense', 'Pengeluaran'),
                data.totalExpense,
              ),
              _figure(
                context,
                'income',
                tr('Income', 'Pemasukan'),
                data.totalIncome,
              ),
            ],
          ),
        ),
        Padding(
          key: const Key('stats_change'),
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: Text(_change, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}

/// Figures that follow from the two at the top.
class _Facts extends StatelessWidget {
  const _Facts({required this.data});

  final FinanceStats data;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: AppCard(
        children: [
          for (final (key, label, amount) in [
            (
              'stats_net',
              tr('Net', 'Selisih'),
              signedMoney(data.net, data.currency),
            ),
            (
              'stats_average',
              tr('Average expense per day', 'Rata-rata pengeluaran per hari'),
              formatMoney(data.averageDailyExpense, data.currency),
            ),
          ])
            AppRow(
              key: Key(key),
              minHeight: 48,
              title: label,
              titleStyle: textTheme.bodyMedium,
              trailing: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  amount,
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: _tabular,
                  ),
                ),
              ),
            ),
        ],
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
    final percent = share.endsWith('.0')
        ? share.substring(0, share.length - 2)
        : tr(share, share.replaceAll('.', ','));
    return Semantics(
      button: true,
      child: MeterRow(
        onTap: onTap,
        leading: ApiBubble(categoryIconData(category.icon), category.color),
        title: category.name,
        value: Text(
          formatMoney(category.total, currency),
          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontFeatures: _tabular,
          ),
        ),
        bar: QuietBar(
          part: category.sharePercent / 100,
          color: apiInk(context, category.color),
        ),
        detail:
            '$percent% · ${tr('$count ${count == 1 ? 'transaction' : 'transactions'}', '$count transaksi')}',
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
    final style = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(fontFeatures: _tabular);
    final income = formatMoney(wallet.income, currency);
    final expense = formatMoney(wallet.expense, currency);
    return AppRow(
      minHeight: 60,
      leading: ApiBubble(walletIconData(wallet.icon), wallet.color),
      title: _walletName(wallet.name, archived),
      trailing: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final text in [
            tr('In $income', 'Masuk $income'),
            tr('Out $expense', 'Keluar $expense'),
          ])
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, style: style),
            ),
        ],
      ),
    );
  }
}
