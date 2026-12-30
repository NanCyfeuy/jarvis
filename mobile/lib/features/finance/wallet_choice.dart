import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../profile/settings_page.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

/// One of the active wallets, on a line that moves sideways.
class WalletChips extends StatelessWidget {
  const WalletChips({
    super.key,
    required this.controller,
    required this.selectedId,
    required this.onSelected,
    this.currency,
  });

  final FinanceController controller;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  /// Leaves out the wallets with another one.
  final String? currency;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final wallets = walletsIn(controller, currency);
      if (wallets.isEmpty) {
        return Text(
          controller.isLoading
              ? tr('Wallets are still loading.', 'Dompet masih dimuat.')
              : controller.errorMessage ??
                    tr(
                      'There is no wallet in $currency.',
                      'Tidak ada dompet dalam $currency.',
                    ),
          style: Theme.of(context).textTheme.bodySmall,
        );
      }
      return ChipLine(
        children: [
          for (final wallet in wallets)
            OptionChip(
              key: Key('wallet_${wallet.id}'),
              label: wallet.name,
              icon: walletIconData(wallet.icon),
              iconColor: apiInk(context, wallet.color),
              selected: selectedId == wallet.id,
              onSelected: () => onSelected(wallet.id),
            ),
        ],
      );
    },
  );
}

/// The active wallets, or only those in [currency].
List<WalletItem> walletsIn(FinanceController controller, String? currency) => [
  for (final wallet in controller.activeWallets)
    if (currency == null || wallet.currency == currency) wallet,
];

/// The wallet that is chosen at first.
String? firstWalletId(FinanceController controller, {String? currency}) {
  final wallets = walletsIn(controller, currency);
  return (wallets.where((wallet) => wallet.isDefault).firstOrNull ??
          wallets.firstOrNull)
      ?.id;
}

/// Lets the user write a movement of money in a wallet as well. Off at first.
class WalletSwitch extends StatelessWidget {
  const WalletSwitch({
    super.key,
    required this.controller,
    required this.walletId,
    required this.subtitle,
    required this.onChanged,
    this.currency,
  });

  final FinanceController controller;

  /// Null while it is off.
  final String? walletId;
  final String subtitle;
  final ValueChanged<String?> onChanged;
  final String? currency;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final first = firstWalletId(controller, currency: currency);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppCard(
            children: [
              SwitchRow(
                switchKey: const Key('wallet_switch'),
                title: tr('Record in a wallet', 'Catat di dompet'),
                subtitle: subtitle,
                value: walletId != null,
                onChanged: first == null
                    ? null
                    : (isOn) => onChanged(isOn ? first : null),
              ),
            ],
          ),
          if (walletId != null || first == null) ...[
            const SizedBox(height: JarvisSpacing.buttonGap),
            WalletChips(
              controller: controller,
              selectedId: walletId,
              onSelected: onChanged,
              currency: currency,
            ),
          ],
        ],
      );
    },
  );
}
