import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/utils/currency_formatter.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'wallet_form_sheet.dart';

enum _WalletAction { edit, setDefault, archive, restore, delete }

class ManageWalletsSheet extends StatefulWidget {
  const ManageWalletsSheet({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<ManageWalletsSheet> createState() => _ManageWalletsSheetState();
}

class _ManageWalletsSheetState extends State<ManageWalletsSheet> {
  bool _busy = false;
  String? _error;

  FinanceController get _controller => widget.controller;

  Future<String?> _run(Future<String?> Function() write) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await write();
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    } else if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
    return error;
  }

  void _move(int index, int offset) {
    final ids = _controller.activeWallets.map((w) => w.id).toList();
    final id = ids.removeAt(index);
    ids.insert(index + offset, id);
    _run(() => _controller.reorderWallets(ids));
  }

  void _onAction(WalletItem wallet, _WalletAction action) {
    switch (action) {
      case _WalletAction.edit:
        showFinanceSheet<void>(
          context,
          (_) => WalletFormSheet(controller: _controller, wallet: wallet),
        );
      case _WalletAction.setDefault:
        _run(() => _controller.setDefaultWallet(wallet.id));
      case _WalletAction.archive:
        _run(() => _controller.archiveWallet(wallet.id));
      case _WalletAction.restore:
        _run(() => _controller.archiveWallet(wallet.id, archived: false));
      case _WalletAction.delete:
        _delete(wallet);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
  }) async =>
      await confirmDelete(
        context,
        title: title,
        message: message,
        action: action,
      ) &&
      mounted;

  Future<void> _delete(WalletItem wallet) async {
    final confirmed = await _confirm(
      title: tr('Delete wallet', 'Hapus dompet'),
      message: tr(
        'Delete "${wallet.name}"? This cannot be undone.',
        'Hapus "${wallet.name}"? Tidak bisa dikembalikan.',
      ),
      action: tr('Delete', 'Hapus'),
    );
    if (!confirmed) {
      return;
    }
    final error = await _run(() => _controller.deleteWallet(wallet.id));
    if (!mounted ||
        error == null ||
        wallet.isArchived ||
        _controller.lastErrorCode != 'WALLET_IN_USE') {
      return;
    }
    final archive = await _confirm(
      title: tr('Archive instead?', 'Arsipkan saja?'),
      message: error,
      action: tr('Archive', 'Arsipkan'),
    );
    if (archive) {
      await _run(() => _controller.archiveWallet(wallet.id));
    }
  }

  PopupMenuItem<_WalletAction> _menuItem(
    _WalletAction action,
    String id,
    String label,
  ) {
    return PopupMenuItem<_WalletAction>(
      key: Key('wallet_manage_$id'),
      value: action,
      child: Text(label),
    );
  }

  Widget _row(WalletItem wallet, {int? index, int count = 0}) {
    final textTheme = Theme.of(context).textTheme;
    final id = wallet.id;
    // Very large text leaves no room for them beside the name.
    final isBelow = MediaQuery.textScalerOf(context).scale(10) > 15;
    final moves = [
      if (index != null) ...[
        IconButton(
          key: Key('wallet_manage_up_$id'),
          tooltip: tr('Move up', 'Naikkan'),
          onPressed: _busy || index == 0 ? null : () => _move(index, -1),
          icon: const Icon(LucideIcons.arrowUp, size: 20),
        ),
        IconButton(
          key: Key('wallet_manage_down_$id'),
          tooltip: tr('Move down', 'Turunkan'),
          onPressed: _busy || index == count - 1 ? null : () => _move(index, 1),
          icon: const Icon(LucideIcons.arrowDown, size: 20),
        ),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ApiBubble(walletIconData(wallet.icon), wallet.color, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  wallet.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge,
                ),
                Text(
                  [
                    formatMoney(wallet.balance, wallet.currency),
                    if (wallet.isDefault) tr('Default', 'Utama'),
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (isBelow) Row(children: moves),
              ],
            ),
          ),
          if (!isBelow) ...moves,
          PopupMenuButton<_WalletAction>(
            key: Key('wallet_manage_menu_$id'),
            tooltip: tr('Wallet options', 'Pilihan dompet'),
            icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
            enabled: !_busy,
            onSelected: (action) => _onAction(wallet, action),
            itemBuilder: (_) => [
              _menuItem(_WalletAction.edit, 'edit_$id', tr('Edit', 'Ubah')),
              if (!wallet.isDefault && !wallet.isArchived)
                _menuItem(
                  _WalletAction.setDefault,
                  'default_$id',
                  tr('Set as default', 'Jadikan utama'),
                ),
              if (wallet.isArchived)
                _menuItem(
                  _WalletAction.restore,
                  'restore_$id',
                  tr('Restore', 'Kembalikan'),
                )
              else if (!wallet.isDefault)
                _menuItem(
                  _WalletAction.archive,
                  'archive_$id',
                  tr('Archive', 'Arsipkan'),
                ),
              if (!wallet.isDefault)
                _menuItem(
                  _WalletAction.delete,
                  'delete_$id',
                  tr('Delete', 'Hapus'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final active = _controller.activeWallets;
        final archived = _controller.archivedWallets;
        return SheetBody(
          title: tr('Manage wallets', 'Kelola dompet'),
          error: _error,
          children: [
            for (var i = 0; i < active.length; i++)
              _row(active[i], index: i, count: active.length),
            if (archived.isNotEmpty) ...[
              FieldLabel(tr('Archived', 'Diarsipkan')),
              for (final wallet in archived) _row(wallet),
            ],
          ],
        );
      },
    );
  }
}
