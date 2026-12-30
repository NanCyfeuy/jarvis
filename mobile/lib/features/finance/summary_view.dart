import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

/// What was spent in a month, what is left of the budgets, and the newest
/// transactions.
class SummaryView extends StatefulWidget {
  const SummaryView({
    super.key,
    required this.controller,
    required this.onOpenBudgets,
    required this.onOpenTransactions,
  });

  final FinanceController controller;
  final VoidCallback onOpenBudgets;
  final VoidCallback onOpenTransactions;

  @override
  State<SummaryView> createState() => _SummaryViewState();
}

class _SummaryViewState extends State<SummaryView> {
  late final SummaryController _summary = SummaryController(widget.controller);

  @override
  void dispose() {
    _summary.dispose();
    super.dispose();
  }

  Future<void> _refresh() =>
      Future.wait([widget.controller.load(), _summary.reload()]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _summary,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 96),
          children: [
            MonthBar(
              keyPrefix: 'summary',
              month: _summary.month,
              onShift: _summary.shiftMonth,
            ),
            const SizedBox(height: 4),
            ..._buildCards(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildCards(BuildContext context) {
    final error = _summary.errorMessage;
    final data = _summary.data;
    const gap = SizedBox(height: JarvisSpacing.sectionGap);
    return [
      if (error != null) ...[
        PageItem(
          gap: 0,
          child: RetryMessage(
            message: error,
            retryKey: const Key('summary_retry'),
            onRetry: _summary.reload,
          ),
        ),
        gap,
      ],
      if (data == null) ...[
        if (_summary.isLoading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          ),
      ] else ...[
        _SpentCard(data: data, month: _summary.month),
        gap,
        AppCard(
          isPlain: true,
          title: tr('Budgets', 'Anggaran'),
          trailing: TextButton(
            key: const Key('summary_budgets'),
            onPressed: widget.onOpenBudgets,
            child: Text(tr('Manage', 'Kelola')),
          ),
          children: [
            if (data.budgets.isEmpty)
              EmptyText(
                tr(
                  'Set a limit per category to see here how much is left.',
                  'Tentukan batas per kategori, lalu sisanya terlihat di sini.',
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                children: [
                  for (final budget in data.budgets)
                    _BudgetRow(
                      budget: budget,
                      finance: widget.controller,
                      onTap: widget.onOpenBudgets,
                    ),
                ],
              ),
            ),
          ],
        ),
        gap,
        AppCard(
          isPlain: true,
          title: tr('Newest', 'Terbaru'),
          trailing: TextButton(
            key: const Key('summary_all'),
            onPressed: widget.onOpenTransactions,
            child: Text(tr('See all', 'Lihat semua')),
          ),
          children: [
            if (_summary.newest.isEmpty)
              EmptyText(
                tr(
                  'No transactions in this month.',
                  'Belum ada transaksi di bulan ini.',
                ),
              ),
            for (final entry in _summary.newest)
              EntryRow(
                key: Key('summary_tx_${entry.transaction!.id}'),
                entry: entry,
                finance: widget.controller,
                showDate: true,
              ),
          ],
        ),
      ],
    ];
  }
}

class _SpentCard extends StatelessWidget {
  const _SpentCard({required this.data, required this.month});

  final FinanceSummaryItem data;
  final DateTime month;

  /// The overall budget counts when there is one, otherwise all categories.
  /// The budgets of single wallets are part of those for all wallets, so they
  /// count only when there are no others.
  double? get _left {
    final budgets = [
      for (final budget in data.budgets)
        if (budget.currency.isEmpty || budget.currency == data.currency) budget,
    ];
    if (budgets.any((budget) => budget.walletId == null)) {
      budgets.removeWhere((budget) => budget.walletId != null);
    }
    final overall = budgets.where((budget) => budget.category == 'overall');
    final counted = overall.isEmpty ? budgets : overall;
    return counted.isEmpty
        ? null
        : counted.fold<double>(
            0,
            (sum, budget) => sum + budget.monthlyLimit - budget.spent,
          );
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final now = DateTime.now();
    final isCurrent = month.year == now.year && month.month == now.month;
    final left = _left;
    final muted = textTheme.bodyMedium?.copyWith(color: tokens.textSecondary);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isCurrent
                ? tr('Spent this month', 'Pengeluaran bulan ini')
                : tr(
                    'Spent in ${monthName(month.month)}',
                    'Pengeluaran ${monthName(month.month)}',
                  ),
            style: muted,
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              formatMoney(data.totalExpense, data.currency),
              key: const Key('summary_spent'),
              style: textTheme.displaySmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              if (left != null)
                Text(
                  left < 0
                      ? tr(
                          '${formatMoney(-left, data.currency)} over budget',
                          'Lewat anggaran ${formatMoney(-left, data.currency)}',
                        )
                      : tr(
                          '${formatMoney(left, data.currency)} of the budget left',
                          'Sisa anggaran ${formatMoney(left, data.currency)}',
                        ),
                  style: left < 0
                      ? muted?.copyWith(color: tokens.semanticDanger)
                      : muted,
                ),
              Text(
                tr(
                  'Income ${formatMoney(data.totalIncome, data.currency)}',
                  'Pemasukan ${formatMoney(data.totalIncome, data.currency)}',
                ),
                style: muted,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BudgetRow extends StatelessWidget {
  const _BudgetRow({
    required this.budget,
    required this.finance,
    required this.onTap,
  });

  final FinanceBudgetStatusItem budget;
  final FinanceController finance;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isOverall = budget.category == 'overall';
    final category = categoryFor(finance.categories, budget.category);
    final currency = budget.currency.isEmpty
        ? finance.defaultCurrency
        : budget.currency;
    final spent = formatMoney(budget.spent, currency);
    final limit = formatMoney(budget.monthlyLimit, currency);
    return InkWell(
      key: Key('summary_budget_${budget.rowKey}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            if (isOverall)
              const IconBubble(LucideIcons.wallet, JarvisHue.blue)
            else
              ApiBubble(categoryIconData(category.icon), category.color),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      Text(
                        budget.label(
                          isOverall ? tr('Overall', 'Semua') : category.name,
                        ),
                        style: textTheme.bodyLarge,
                      ),
                      Text(
                        tr('$spent of $limit', '$spent dari $limit'),
                        style: textTheme.bodySmall?.copyWith(
                          color: budget.isOverBudget
                              ? tokens.semanticDanger
                              : null,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  BudgetBar(budget: budget),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
