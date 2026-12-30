import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_controllers.dart';
import 'add_entry_sheet.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

/// `+IDR 5,000` for gains, `-IDR 5,000` for losses.
String signedMoney(double amount, String currency) =>
    '${amount > 0 && !amountsHidden.value ? '+' : ''}'
    '${shownMoney(amount, currency)}';

/// The period that is shown, with the steps to the ones around it.
class PeriodBar extends StatelessWidget {
  const PeriodBar({
    super.key,
    required this.title,
    required this.previousKey,
    required this.previousLabel,
    required this.nextKey,
    required this.nextLabel,
    required this.onShift,
  });

  final String title;
  final Key previousKey;
  final String previousLabel;
  final Key nextKey;
  final String nextLabel;
  final ValueChanged<int> onShift;

  @override
  Widget build(BuildContext context) {
    final color = context.jarvis.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(title, style: Theme.of(context).textTheme.titleSmall),
            ),
          ),
          IconButton(
            key: previousKey,
            tooltip: previousLabel,
            onPressed: () => onShift(-1),
            icon: Icon(LucideIcons.chevronLeft, size: 22, color: color),
          ),
          IconButton(
            key: nextKey,
            tooltip: nextLabel,
            onPressed: () => onShift(1),
            icon: Icon(LucideIcons.chevronRight, size: 22, color: color),
          ),
        ],
      ),
    );
  }
}

class MonthBar extends StatelessWidget {
  const MonthBar({
    super.key,
    required this.keyPrefix,
    required this.month,
    required this.onShift,
  });

  final String keyPrefix;
  final DateTime month;
  final ValueChanged<int> onShift;

  @override
  Widget build(BuildContext context) => PeriodBar(
    title: MaterialLocalizations.of(context).formatMonthYear(month),
    previousKey: Key('${keyPrefix}_month_prev'),
    previousLabel: tr('Previous month', 'Bulan sebelumnya'),
    nextKey: Key('${keyPrefix}_month_next'),
    nextLabel: tr('Next month', 'Bulan berikutnya'),
    onShift: onShift,
  );
}

/// What went wrong while loading, with the way to try it again.
class RetryMessage extends StatelessWidget {
  const RetryMessage({
    super.key,
    required this.message,
    required this.retryKey,
    required this.onRetry,
  });

  final String message;
  final Key retryKey;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => AppCard(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: ErrorText(message, top: 0),
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: TextButton(
            key: retryKey,
            onPressed: onRetry,
            child: Text(tr('Try again', 'Coba lagi')),
          ),
        ),
      ),
    ],
  );
}

/// One transaction or transfer. Tapping it opens the edit sheet.
class EntryRow extends StatelessWidget {
  const EntryRow({
    super.key,
    required this.entry,
    required this.finance,
    this.showDate = false,
  });

  final ActivityEntry entry;
  final FinanceController finance;

  /// Adds the date, for lists that span several days without day headers.
  final bool showDate;

  String _walletName(String? id) {
    for (final wallet in finance.wallets) {
      if (wallet.id == id) {
        return wallet.name;
      }
    }
    return tr('Unknown wallet', 'Dompet tidak dikenal');
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final localizations = MaterialLocalizations.of(context);
    final clock = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(entry.time),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final time = showDate
        ? '${formatDay(DateUtils.dateOnly(entry.time))} · $clock'
        : clock;
    final transaction = entry.transaction;
    final transfer = entry.transfer;

    final Widget icon;
    final String title;
    final String subtitle;
    final String amount;
    Color? amountColor;
    if (transaction != null) {
      final category = categoryFor(finance.categories, transaction.category);
      icon = transaction.isLoan
          ? const IconBubble(LucideIcons.handCoins, JarvisHue.grey)
          : ApiBubble(categoryIconData(category.icon), category.color);
      title = transaction.description;
      subtitle = [
        if (transaction.isLoan) tr('Debt', 'Utang'),
        _walletName(transaction.walletId),
        time,
      ].join(' · ');
      final isIncome = transaction.txType == 'income';
      amount = signedMoney(
        isIncome ? transaction.amount : -transaction.amount,
        transaction.currency,
      );
      if (transaction.isLoan) {
        amountColor = tokens.textSecondary;
      } else if (isIncome) {
        amountColor = tokens.semanticSuccess;
      }
    } else {
      icon = const IconBubble(LucideIcons.arrowLeftRight, JarvisHue.grey);
      title =
          '${_walletName(transfer!.fromWalletId)} → '
          '${_walletName(transfer.toWalletId)}';
      subtitle = 'Transfer · $time';
      amount = shownMoney(transfer.amount, transfer.currency);
      amountColor = tokens.textSecondary;
    }

    final isRecurring =
        transaction != null &&
        transaction.recurringId != null &&
        transaction.recurringId!.isNotEmpty;

    return AppRow(
      onTap: () => showFinanceSheet<void>(
        context,
        (_) => AddEntrySheet(
          controller: finance,
          transaction: transaction,
          transfer: transfer,
        ),
      ),
      leading: icon,
      title: title,
      subtitleWidget: Row(
        children: [
          if (isRecurring) ...[
            Semantics(
              container: true,
              label: tr('Recurring transaction', 'Transaksi rutin'),
              excludeSemantics: true,
              child: Tooltip(
                message: tr('Recurring', 'Rutin'),
                child: Icon(
                  LucideIcons.repeat,
                  key: Key('tx_recurring_${transaction.id}'),
                  size: 14,
                  color: tokens.brandAccent,
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              subtitle,
              maxLines: showDate ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall,
            ),
          ),
        ],
      ),
      trailing: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          amount,
          style: textTheme.bodyLarge?.copyWith(
            color: amountColor,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A page above Money with a list, and a button to add to it.
class FinanceListPage extends StatelessWidget {
  const FinanceListPage({
    super.key,
    required this.title,
    required this.id,
    required this.addLabel,
    required this.onAdd,
    required this.onRefresh,
    this.isBusy = false,
    this.actionError,
    this.loadError,
    this.onRetry,
    this.isLoading = false,
    this.emptyText,
    required this.children,
  });

  final String title;

  /// Start of the keys, such as `budgets`.
  final String id;
  final String addLabel;
  final VoidCallback onAdd;
  final Future<void> Function() onRefresh;

  /// While a change is stored.
  final bool isBusy;
  final String? actionError;
  final String? loadError;
  final VoidCallback? onRetry;

  /// Whether there is nothing to show yet.
  final bool isLoading;

  /// Stands in for the list when it is empty.
  final String? emptyText;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final actionError = this.actionError;
    final loadError = this.loadError;
    final emptyText = this.emptyText;
    return AddButtonScope(
      page: id,
      builder: (context, isShown) => Scaffold(
        appBar: SubPageBar(title: title),
        floatingActionButton: AddButton(
          key: Key('${id}_add_btn'),
          isShown: isShown,
          tooltip: addLabel,
          onPressed: isBusy ? () {} : onAdd,
        ),
        body: RefreshIndicator(
          onRefresh: onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 96),
            children: [
              SizedBox(
                height: 2,
                child: isBusy
                    ? const LinearProgressIndicator(minHeight: 2)
                    : null,
              ),
              if (actionError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: ErrorText(actionError, top: 0),
                ),
              if (loadError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: RetryMessage(
                    message: loadError,
                    retryKey: Key('${id}_retry'),
                    onRetry: onRetry,
                  ),
                )
              else if (isLoading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (emptyText != null)
                EmptyText(key: Key('${id}_empty'), emptyText)
              else
                ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// Asks before something is deleted.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
  Key? confirmKey,
  String? action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: confirmKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action ?? tr('Delete', 'Hapus')),
          ),
        ],
      ),
    ) ??
    false;

/// A name with its amount above a bar, and what the bar means below it.
class MeterRow extends StatelessWidget {
  const MeterRow({
    super.key,
    this.leading,
    required this.title,
    required this.value,
    required this.bar,
    this.detailKey,
    this.detail,
    this.detailColor,
    this.detailEnd,
    this.trailing,
    this.onTap,
  });

  final Widget? leading;
  final String title;
  final Widget value;
  final Widget bar;
  final Key? detailKey;
  final String? detail;
  final Color? detailColor;
  final String? detailEnd;

  /// Such as a menu.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final small = textTheme.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final leading = this.leading;
    final detail = this.detail;
    final detailEnd = this.detailEnd;
    final row = Padding(
      padding: EdgeInsets.fromLTRB(16, 10, trailing == null ? 16 : 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (leading != null) ...[
                  // Level with the name.
                  Transform.translate(
                    offset: const Offset(0, -8),
                    child: leading,
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Large text puts the amount below the name.
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodyLarge,
                          ),
                          FittedBox(fit: BoxFit.scaleDown, child: value),
                        ],
                      ),
                      const SizedBox(height: 7),
                      bar,
                      if (detail != null) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          key: detailKey,
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          children: [
                            Text(
                              detail,
                              style: small?.copyWith(color: detailColor),
                            ),
                            if (detailEnd != null)
                              Text(detailEnd, style: small),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// How much of a budget is used.
class BudgetBar extends StatelessWidget {
  const BudgetBar({super.key, required this.budget});

  final FinanceBudgetStatusItem budget;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return QuietBar(
      part: budget.percentUsed / 100,
      color: budget.isOverBudget
          ? tokens.semanticDanger
          : budget.percentUsed >= 80
          ? tokens.semanticWarning
          : null,
    );
  }
}

/// What is left of the budgets of the month in [currency], or null without
/// one. The overall budget counts when there is one, otherwise all categories.
/// The budgets of single wallets are part of those for all wallets, so they
/// count only when there are no others.
double? budgetLeft(List<FinanceBudgetStatusItem> all, String currency) {
  final budgets = [
    for (final budget in all)
      if (budget.currency.isEmpty || budget.currency == currency) budget,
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

/// The category with [key]; values outside the list are still valid.
FinanceCategoryItem categoryFor(
  List<FinanceCategoryItem> categories,
  String key, {
  String kind = 'both',
}) {
  for (final category in categories) {
    if (category.key == key) {
      return category;
    }
  }
  final name = key
      .split(RegExp(r'[ _]+'))
      .where((word) => word.isNotEmpty)
      .map((word) => '${word[0].toUpperCase()}${word.substring(1)}')
      .join(' ');
  return FinanceCategoryItem(
    key: key,
    name: name,
    kind: kind,
    icon: 'category',
    color: '#64748B',
    isBuiltin: false,
  );
}
