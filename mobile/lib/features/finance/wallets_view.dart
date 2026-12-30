import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'manage_wallets_sheet.dart';
import 'wallet_form_sheet.dart';

class WalletsView extends StatelessWidget {
  const WalletsView({super.key, required this.controller});

  final FinanceController controller;

  void _openForm(BuildContext context, [WalletItem? wallet]) {
    showFinanceSheet<void>(
      context,
      (_) => WalletFormSheet(controller: controller, wallet: wallet),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallets = controller.activeWallets;
    return RefreshIndicator(
      onRefresh: controller.load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TotalsCard(totals: controller.totals),
            const SizedBox(height: JarvisSpacing.sectionGap),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: JarvisSpacing.buttonGap,
              runSpacing: JarvisSpacing.buttonGap,
              children: [
                OutlinedButton.icon(
                  key: const Key('wallets_manage_btn'),
                  onPressed: () => showFinanceSheet<void>(
                    context,
                    (_) => ManageWalletsSheet(controller: controller),
                  ),
                  icon: const Icon(LucideIcons.slidersHorizontal, size: 18),
                  label: Text(tr('Manage', 'Kelola')),
                ),
                FilledButton.icon(
                  key: const Key('wallets_add_btn'),
                  onPressed: () => _openForm(context),
                  icon: const Icon(LucideIcons.plus, size: 18),
                  label: Text(tr('Add wallet', 'Tambah dompet')),
                ),
              ],
            ),
            const SizedBox(height: JarvisSpacing.sectionGap),
            if (wallets.isEmpty)
              Text(tr('No wallets yet.', 'Belum ada dompet.'), textAlign: TextAlign.center),
            for (var i = 0; i < wallets.length; i += 2)
              Padding(
                padding: const EdgeInsets.only(
                  bottom: JarvisSpacing.sectionGap,
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _WalletCard(
                          wallet: wallets[i],
                          onTap: () => _openForm(context, wallets[i]),
                        ),
                      ),
                      const SizedBox(width: JarvisSpacing.sectionGap),
                      Expanded(
                        child: i + 1 < wallets.length
                            ? _WalletCard(
                                wallet: wallets[i + 1],
                                onTap: () => _openForm(context, wallets[i + 1]),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals});

  final List<WalletTotal> totals;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: const Key('wallets_total'),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Total balance', 'Total saldo'), style: textTheme.labelMedium),
          const SizedBox(height: 4),
          for (final total in totals)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatMoney(total.balance, total.currency),
                maxLines: 1,
                style: textTheme.headlineSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// How far the balance is on its way to [target].
class _TargetProgress extends StatelessWidget {
  const _TargetProgress({required this.wallet, required this.target});

  final WalletItem wallet;
  final double target;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final part = (wallet.balance / target).clamp(0.0, 1.0);
    final isReached = part >= 1;
    final amount = formatMoney(target, wallet.currency);
    // Never 100% before the target is reached.
    final percent = '${(part * 100).floor()}%';
    final date = wallet.targetDate;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Column(
      key: Key('wallet_target_${wallet.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          child: LinearProgressIndicator(
            value: part,
            minHeight: 6,
            backgroundColor: tokens.borderSubtle,
            color: isReached ? tokens.semanticSuccess : tokens.brandAccent,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          isReached
              ? tr('Target $amount reached', 'Target $amount tercapai')
              : tr('$percent of $amount', '$percent dari $amount'),
          style: style,
        ),
        if (date != null && !isReached)
          Text(
            tr('by ', 'sampai ') +
                MaterialLocalizations.of(context).formatShortDate(date),
            style: style,
          ),
      ],
    );
  }
}

class _WalletCard extends StatelessWidget {
  const _WalletCard({required this.wallet, required this.onTap});

  final WalletItem wallet;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Material(
      key: Key('wallet_card_${wallet.id}'),
      color: tokens.bgSurface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ApiBubble(walletIconData(wallet.icon), wallet.color),
              const SizedBox(height: JarvisSpacing.buttonGap),
              Text(
                wallet.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyLarge,
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatMoney(wallet.balance, wallet.currency),
                  maxLines: 1,
                  style: textTheme.titleMedium?.copyWith(
                    color: wallet.balance < 0
                        ? tokens.semanticDanger
                        : tokens.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (wallet.targetAmount case final target?)
                _TargetProgress(wallet: wallet, target: target),
              if (wallet.isDefault) ...[
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.brandAccentContainer,
                    borderRadius: BorderRadius.circular(JarvisRadii.badge),
                  ),
                  child: Text(
                    tr('Default', 'Utama'),
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.brandOnAccentContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
