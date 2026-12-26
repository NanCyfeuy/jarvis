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
    '${amount > 0 ? '+' : ''}${formatMoney(amount, currency)}';

/// Previous and next month around the month's name.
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
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          key: Key('${keyPrefix}_month_prev'),
          tooltip: tr('Previous month', 'Bulan sebelumnya'),
          onPressed: () => onShift(-1),
          icon: const Icon(LucideIcons.chevronLeft),
        ),
        Expanded(
          child: Text(
            MaterialLocalizations.of(context).formatMonthYear(month),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        IconButton(
          key: Key('${keyPrefix}_month_next'),
          tooltip: tr('Next month', 'Bulan berikutnya'),
          onPressed: () => onShift(1),
          icon: const Icon(LucideIcons.chevronRight),
        ),
      ],
    );
  }
}

class RetryMessage extends StatelessWidget {
  const RetryMessage({
    super.key,
    required this.message,
    required this.retryKey,
    required this.onRetry,
  });

  final String message;
  final Key retryKey;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ErrorText(message),
        const SizedBox(height: JarvisSpacing.buttonGap),
        OutlinedButton(
          key: retryKey,
          onPressed: onRetry,
          child: Text(tr('Try again', 'Coba lagi')),
        ),
      ],
    );
  }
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
      icon = ApiBubble(categoryIconData(category.icon), category.color);
      title = transaction.description;
      subtitle = '${_walletName(transaction.walletId)} · $time';
      final isIncome = transaction.txType == 'income';
      amount = signedMoney(
        isIncome ? transaction.amount : -transaction.amount,
        transaction.currency,
      );
      if (isIncome) {
        amountColor = tokens.semanticSuccess;
      }
    } else {
      icon = const IconBubble(LucideIcons.arrowLeftRight, JarvisHue.grey);
      title =
          '${_walletName(transfer!.fromWalletId)} → '
          '${_walletName(transfer.toWalletId)}';
      subtitle = 'Transfer · $time';
      amount = formatMoney(transfer.amount, transfer.currency);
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

/// How much of a budget is used.
class BudgetBar extends StatelessWidget {
  const BudgetBar({super.key, required this.budget});

  final FinanceBudgetStatusItem budget;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return ClipRRect(
      borderRadius: BorderRadius.circular(JarvisRadii.pill),
      child: LinearProgressIndicator(
        value: (budget.percentUsed / 100).clamp(0.0, 1.0),
        minHeight: 6,
        backgroundColor: tokens.borderSubtle,
        valueColor: AlwaysStoppedAnimation<Color>(
          budget.isOverBudget
              ? tokens.semanticDanger
              : budget.percentUsed >= 80
              ? tokens.semanticWarning
              : tokens.brandAccent,
        ),
      ),
    );
  }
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
