import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'manage_wallets_sheet.dart';
import 'wallet_form_sheet.dart';

const _tabular = [FontFeature.tabularFigures()];

enum _Group { everyday, savings, investment }

/// All money, and below it the wallets like the accounts of a bank.
class WalletsView extends StatelessWidget {
  const WalletsView({super.key, required this.controller});

  final FinanceController controller;

  void _openForm(BuildContext context, [WalletItem? wallet]) {
    showFinanceSheet<void>(
      context,
      (_) => WalletFormSheet(controller: controller, wallet: wallet),
    );
  }

  static _Group _groupOf(WalletItem wallet) =>
      wallet.targetAmount != null || wallet.walletType == 'savings'
      ? _Group.savings
      : wallet.walletType == 'investment'
      ? _Group.investment
      : _Group.everyday;

  static String _groupName(_Group group) => switch (group) {
    _Group.everyday => tr('Everyday money', 'Uang harian'),
    _Group.savings => tr('Savings', 'Tabungan'),
    _Group.investment => tr('Investments', 'Investasi'),
  };

  /// What a group holds, when it says more than its only row.
  static String? _groupTotal(List<WalletItem> wallets) {
    final currency = wallets.first.currency;
    if (wallets.length < 2 || wallets.any((w) => w.currency != currency)) {
      return null;
    }
    return formatMoney(
      wallets.fold<double>(0, (sum, wallet) => sum + wallet.balance),
      currency,
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallets = controller.activeWallets;
    final textTheme = Theme.of(context).textTheme;
    return RefreshIndicator(
      onRefresh: controller.load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 96),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Total(totals: controller.totals, wallets: wallets),
            const SizedBox(height: 20),
            if (wallets.isEmpty)
              EmptyText(
                tr(
                  'No wallets yet. Add the places where you keep your money, such as cash or a bank.',
                  'Belum ada dompet. Tambahkan tempat uang Anda, misalnya tunai atau bank.',
                ),
              ),
            for (final group in _Group.values)
              if ([
                    for (final wallet in wallets)
                      if (_groupOf(wallet) == group) wallet,
                  ]
                  case final List<WalletItem> rows when rows.isNotEmpty) ...[
                AppCard(
                  isPlain: true,
                  title: _groupName(group),
                  trailing: switch (_groupTotal(rows)) {
                    final total? => Text(
                      total,
                      style: textTheme.bodySmall?.copyWith(
                        fontFeatures: _tabular,
                      ),
                    ),
                    null => null,
                  },
                  children: [
                    for (final wallet in rows)
                      _WalletRow(
                        key: Key('wallet_card_${wallet.id}'),
                        wallet: wallet,
                        onTap: () => _openForm(context, wallet),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Wrap(
                children: [
                  TextButton.icon(
                    key: const Key('wallets_add_btn'),
                    onPressed: () => _openForm(context),
                    icon: const Icon(LucideIcons.plus, size: 20),
                    label: Text(tr('Add wallet', 'Tambah dompet')),
                  ),
                  TextButton.icon(
                    key: const Key('wallets_manage_btn'),
                    onPressed: () => showFinanceSheet<void>(
                      context,
                      (_) => ManageWalletsSheet(controller: controller),
                    ),
                    icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
                    label: Text(tr('Manage', 'Kelola')),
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

class _Total extends StatelessWidget {
  const _Total({required this.totals, required this.wallets});

  final List<WalletTotal> totals;
  final List<WalletItem> wallets;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            key: const Key('wallets_total'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr('Total balance', 'Total saldo'),
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              for (final (index, total) in totals.indexed)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatMoney(total.balance, total.currency),
                    maxLines: 1,
                    style:
                        (index == 0
                                ? textTheme.displaySmall
                                : textTheme.titleLarge)
                            ?.copyWith(fontFeatures: _tabular),
                  ),
                ),
            ],
          ),
          if (totals.length == 1) _Shares(wallets: wallets),
        ],
      ),
    );
  }
}

/// Where the money is: a part for each wallet in its colour, in the order and
/// with the icons of the rows below.
class _Shares extends StatelessWidget {
  const _Shares({required this.wallets});

  final List<WalletItem> wallets;

  @override
  Widget build(BuildContext context) {
    final filled = [
      for (final group in _Group.values)
        for (final wallet in wallets)
          if (wallet.balance > 0 && WalletsView._groupOf(wallet) == group)
            wallet,
    ];
    if (filled.length < 2) {
      return const SizedBox.shrink();
    }
    final sum = filled.fold<double>(0, (sum, wallet) => sum + wallet.balance);
    return Semantics(
      container: true,
      label: [
        for (final wallet in filled)
          '${wallet.name} ${(wallet.balance / sum * 100).round()}%',
      ].join(', '),
      child: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: 10,
            child: Row(
              spacing: 2,
              children: [
                for (final wallet in filled)
                  Expanded(
                    // Also a small part can be seen.
                    flex: (wallet.balance / sum * 1000).round().clamp(15, 1000),
                    child: ColoredBox(
                      color: apiInk(context, wallet.color),
                      child: const SizedBox.expand(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WalletRow extends StatelessWidget {
  const _WalletRow({super.key, required this.wallet, required this.onTap});

  final WalletItem wallet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final type = walletTypes[wallet.walletType];
    final target = wallet.targetAmount;
    final icon = ApiBubble(walletIconData(wallet.icon), wallet.color);
    final balance = Text(
      formatMoney(wallet.balance, wallet.currency),
      maxLines: 1,
      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: wallet.balance < 0 ? context.jarvis.semanticDanger : null,
        fontFeatures: _tabular,
      ),
    );
    final standard = wallet.isDefault ? tr('Default', 'Utama') : null;
    if (target == null) {
      return AppRow(
        minHeight: 60,
        onTap: onTap,
        leading: icon,
        title: wallet.name,
        subtitle: [
          if (type != null && type != wallet.name) type,
          ?standard,
        ].join(' · '),
        trailing: FittedBox(fit: BoxFit.scaleDown, child: balance),
      );
    }
    final tokens = context.jarvis;
    final part = (wallet.balance / target).clamp(0.0, 1.0);
    final isReached = part >= 1;
    final amount = formatMoney(target, wallet.currency);
    // Never 100% before the target is reached.
    final percent = '${(part * 100).floor()}%';
    final date = wallet.targetDate;
    return MeterRow(
      onTap: onTap,
      leading: icon,
      title: wallet.name,
      value: balance,
      bar: QuietBar(
        part: part,
        height: 8,
        color: isReached ? tokens.semanticSuccess : null,
      ),
      detailKey: Key('wallet_target_${wallet.id}'),
      detail: [
        ?standard,
        isReached
            ? tr('Target $amount reached', 'Target $amount tercapai')
            : tr('$percent of $amount', '$percent dari $amount'),
      ].join(' · '),
      detailColor: isReached ? tokens.semanticSuccess : null,
      detailEnd: date == null || isReached
          ? null
          : tr('by ', 'sampai ') +
                MaterialLocalizations.of(context).formatShortDate(date),
    );
  }
}
