import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

/// Creates a wallet, or edits [wallet] when given.
class WalletFormSheet extends StatefulWidget {
  const WalletFormSheet({super.key, required this.controller, this.wallet});

  final FinanceController controller;
  final WalletItem? wallet;

  @override
  State<WalletFormSheet> createState() => _WalletFormSheetState();
}

class _WalletFormSheetState extends State<WalletFormSheet> {
  late final TextEditingController _name;
  late final TextEditingController _balance;
  late final TextEditingController _currency;
  late String _type;
  late String _icon;
  late String _color;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final wallet = widget.wallet;
    final defaults = widget.controller.wallets.where((w) => w.isDefault);
    _name = TextEditingController(text: wallet?.name ?? '');
    _balance = TextEditingController(
      text: wallet == null ? '' : _plainNumber(wallet.initialBalance),
    );
    _currency = TextEditingController(
      text: defaults.isEmpty ? 'IDR' : defaults.first.currency,
    );
    _type = wallet?.walletType ?? 'cash';
    _icon = wallet?.icon ?? 'wallet';
    _color = wallet?.color ?? walletColors.first;
  }

  static String _plainNumber(double value) => value == value.truncateToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    _currency.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final wallet = widget.wallet;
    final name = _name.text.trim();
    final balanceText = _balance.text.trim();
    final balance = balanceText.isEmpty ? 0.0 : parseAmount(balanceText);
    final currency = _currency.text.trim().toUpperCase();
    String? invalid;
    if (name.isEmpty) {
      invalid = tr('Enter a wallet name.', 'Isi nama dompet.');
    } else if (balance == null) {
      invalid =
          tr('Enter a valid starting balance, for example 150000 or -500.50.', 'Isi saldo awal yang benar, misalnya 150.000.');
    } else if (wallet == null && !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      invalid = tr('Enter a 3-letter currency code, for example IDR.', 'Isi kode mata uang 3 huruf, misalnya IDR.');
    }
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final String? error;
    if (wallet == null) {
      error = await widget.controller.createWallet(
        name: name,
        walletType: _type,
        icon: _icon,
        color: _color,
        currency: currency,
        initialBalance: balance!,
      );
    } else {
      final changes = <String, dynamic>{
        if (name != wallet.name) 'name': name,
        if (_type != wallet.walletType) 'wallet_type': _type,
        if (_icon != wallet.icon) 'icon': _icon,
        if (_color != wallet.color) 'color': _color,
        if (balance != wallet.initialBalance) 'initial_balance': balance,
      };
      error = changes.isEmpty
          ? null
          : await widget.controller.updateWallet(wallet.id, changes);
    }
    if (!mounted) {
      if (error != null) {
        messenger.showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final isNew = widget.wallet == null;
    return SheetBody(
      title: isNew ? tr('New wallet', 'Dompet baru') : tr('Edit wallet', 'Ubah dompet'),
      children: [
        TextField(
          key: const Key('wallet_form_name'),
          controller: _name,
          inputFormatters: [LengthLimitingTextInputFormatter(60)],
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: tr('Name', 'Nama')),
        ),
        FieldLabel(tr('Type', 'Jenis')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final type in walletTypes.entries)
              OptionChip(
                key: Key('wallet_form_type_${type.key}'),
                label: type.value,
                selected: _type == type.key,
                onSelected: () => setState(() => _type = type.key),
              ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        TextField(
          key: const Key('wallet_form_balance'),
          controller: _balance,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          decoration: InputDecoration(
            labelText: tr('Starting balance', 'Saldo awal'),
            hintText: '0',
          ),
        ),
        FieldLabel(tr('Icon', 'Ikon')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final icon in walletIcons.entries)
              IconButton(
                tooltip: icon.key,
                isSelected: _icon == icon.key,
                onPressed: () => setState(() => _icon = icon.key),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                  backgroundColor: _icon == icon.key
                      ? tokens.brandAccentContainer
                      : null,
                  foregroundColor: _icon == icon.key
                      ? tokens.brandOnAccentContainer
                      : tokens.textSecondary,
                ),
                icon: Icon(icon.value),
              ),
          ],
        ),
        FieldLabel(tr('Color', 'Warna')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (var i = 0; i < walletColors.length; i++)
              _Swatch(
                label: tr('Color ${i + 1}', 'Warna ${i + 1}'),
                color: apiColor(walletColors[i], tokens.brandAccent),
                selected: _color.toUpperCase() == walletColors[i],
                onTap: () => setState(() => _color = walletColors[i]),
              ),
          ],
        ),
        if (isNew) ...[
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            controller: _currency,
            inputFormatters: [LengthLimitingTextInputFormatter(3)],
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(labelText: tr('Currency', 'Mata uang')),
          ),
        ],
        ErrorText(_error),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('wallet_form_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? tr('Saving…', 'Menyimpan…') : tr('Save', 'Simpan')),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: JarvisSpacing.minTouchTarget / 2,
        child: SizedBox.square(
          dimension: JarvisSpacing.minTouchTarget,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? Icon(LucideIcons.check, size: 18, color: onApiColor(color))
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
