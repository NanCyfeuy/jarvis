import 'package:flutter/material.dart';

import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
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
          tooltip: 'Previous month',
          onPressed: () => onShift(-1),
          icon: const Icon(Icons.chevron_left),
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
          tooltip: 'Next month',
          onPressed: () => onShift(1),
          icon: const Icon(Icons.chevron_right),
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
          child: const Text('Try again'),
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
    return 'Unknown wallet';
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
    final date = entry.time.year == DateTime.now().year
        ? localizations.formatShortMonthDay(entry.time)
        : localizations.formatShortDate(entry.time);
    final time = showDate ? '$date · $clock' : clock;
    final transaction = entry.transaction;
    final transfer = entry.transfer;

    final Color iconBackground;
    final IconData icon;
    final String title;
    final String subtitle;
    final String amount;
    var amountColor = tokens.textPrimary;
    if (transaction != null) {
      final category = categoryFor(finance.categories, transaction.category);
      iconBackground = apiColor(category.color, tokens.bgSurfaceRaised);
      icon = categoryIconData(category.icon);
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
      iconBackground = tokens.bgSurfaceRaised;
      icon = Icons.swap_horiz;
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

    return InkWell(
      onTap: () => showFinanceSheet<void>(
        context,
        (_) => AddEntrySheet(
          controller: finance,
          transaction: transaction,
          transfer: transfer,
        ),
      ),
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
          horizontal: JarvisSpacing.screenHorizontal,
          vertical: 10,
        ),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: iconBackground,
                child: Icon(icon, size: 18, color: onApiColor(iconBackground)),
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
                    Row(
                      children: [
                        if (isRecurring) ...[
                          Semantics(
                            container: true,
                            label: 'Recurring transaction',
                            excludeSemantics: true,
                            child: Tooltip(
                              message: 'Recurring',
                              child: Icon(
                                Icons.repeat,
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
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: JarvisSpacing.buttonGap),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.45,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    amount,
                    style: textTheme.bodyMedium?.copyWith(
                      color: amountColor,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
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
