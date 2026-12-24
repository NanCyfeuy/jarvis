import 'package:flutter/material.dart';

import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

const _entryTypes = <String, String>{
  'expense': 'Expense',
  'income': 'Income',
  'transfer': 'Transfer',
};

/// Records an expense, an income, or a transfer between wallets.
class AddEntrySheet extends StatefulWidget {
  const AddEntrySheet({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<AddEntrySheet> createState() => _AddEntrySheetState();
}

class _AddEntrySheetState extends State<AddEntrySheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _type = 'expense';
  String? _walletId;
  String? _fromId;
  String? _toId;
  String? _categoryKey;
  DateTime _occurredAt = DateTime.now();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  WalletItem? _walletById(String? id) {
    for (final wallet in widget.controller.activeWallets) {
      if (wallet.id == id) {
        return wallet;
      }
    }
    return null;
  }

  String? get _defaultWalletId {
    for (final wallet in widget.controller.activeWallets) {
      if (wallet.isDefault) {
        return wallet.id;
      }
    }
    return null;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _occurredAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          _occurredAt.hour,
          _occurredAt.minute,
        );
      });
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_occurredAt),
    );
    if (picked != null && mounted) {
      setState(() {
        _occurredAt = DateTime(
          _occurredAt.year,
          _occurredAt.month,
          _occurredAt.day,
          picked.hour,
          picked.minute,
        );
      });
    }
  }

  String? _validate(double? amount) {
    if (amount == null || amount <= 0) {
      return 'Enter an amount above zero, for example 45000 or 12.50.';
    }
    if (_type != 'transfer') {
      return _walletById(_walletId ?? _defaultWalletId) == null
          ? 'Choose a wallet.'
          : null;
    }
    final from = _walletById(_fromId ?? _defaultWalletId);
    final to = _walletById(_toId);
    if (from == null || to == null) {
      return 'Choose both wallets.';
    }
    if (from.id == to.id) {
      return 'Choose two different wallets.';
    }
    if (from.currency != to.currency) {
      return 'Both wallets must use the same currency.';
    }
    return null;
  }

  Future<String?> _send(double amount) {
    final note = _note.text.trim();
    if (_type == 'transfer') {
      return widget.controller.recordTransfer(
        fromWalletId: (_fromId ?? _defaultWalletId)!,
        toWalletId: _toId!,
        amount: amount,
        occurredAt: _occurredAt,
        notes: note,
      );
    }
    final key = _categoryKey ?? 'other';
    var categoryName = 'Other';
    for (final category in widget.controller.categories) {
      if (category.key == key) {
        categoryName = category.name;
      }
    }
    return widget.controller.recordTransaction(
      txType: _type,
      amount: amount,
      walletId: (_walletId ?? _defaultWalletId)!,
      category: key,
      description: note.isEmpty ? categoryName : note,
      occurredAt: _occurredAt,
    );
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final amount = parseAmount(_amount.text);
    final invalid = _validate(amount);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await _send(amount!);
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

  Widget _walletChips(
    String keyPrefix,
    String? selectedId,
    ValueChanged<String> onSelected,
  ) {
    final tokens = context.jarvis;
    return Wrap(
      spacing: JarvisSpacing.buttonGap,
      children: [
        for (final wallet in widget.controller.activeWallets)
          OptionChip(
            key: Key('${keyPrefix}_${wallet.id}'),
            label: wallet.name,
            icon: walletIconData(wallet.icon),
            iconColor: apiColor(wallet.color, tokens.brandAccent),
            selected: selectedId == wallet.id,
            onSelected: () => setState(() => onSelected(wallet.id)),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => _buildSheet(context),
    );
  }

  Widget _buildSheet(BuildContext context) {
    final tokens = context.jarvis;
    final localizations = MaterialLocalizations.of(context);
    final isTransfer = _type == 'transfer';
    final controller = widget.controller;
    return SheetBody(
      title: 'Add transaction',
      children: [
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final type in _entryTypes.entries)
              OptionChip(
                key: Key('entry_type_${type.key}'),
                label: type.value,
                selected: _type == type.key,
                onSelected: () => setState(() {
                  if (_type != type.key) {
                    _type = type.key;
                    _categoryKey = null;
                    _error = null;
                  }
                }),
              ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        TextField(
          key: const Key('entry_amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: Theme.of(context).textTheme.headlineSmall,
          decoration: const InputDecoration(labelText: 'Amount'),
        ),
        if (controller.activeWallets.isEmpty) ...[
          ErrorText(controller.errorMessage ?? 'Wallets are still loading.'),
          TextButton(
            onPressed: controller.isLoading ? null : controller.load,
            child: const Text('Reload wallets'),
          ),
        ],
        if (isTransfer) ...[
          const FieldLabel('From wallet'),
          _walletChips(
            'entry_from',
            _fromId ?? _defaultWalletId,
            (id) => _fromId = id,
          ),
          const FieldLabel('To wallet'),
          _walletChips('entry_to', _toId, (id) => _toId = id),
        ] else ...[
          const FieldLabel('Wallet'),
          _walletChips(
            'entry_wallet',
            _walletId ?? _defaultWalletId,
            (id) => _walletId = id,
          ),
          const FieldLabel('Category'),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final category in controller.categories)
                if (category.appliesTo(_type))
                  OptionChip(
                    key: Key('entry_category_${category.key}'),
                    label: category.name,
                    icon: categoryIconData(category.icon),
                    iconColor: apiColor(category.color, tokens.textSecondary),
                    selected: _categoryKey == category.key,
                    onSelected: () =>
                        setState(() => _categoryKey = category.key),
                  ),
            ],
          ),
        ],
        const FieldLabel('Date and time'),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          runSpacing: JarvisSpacing.buttonGap,
          children: [
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today_outlined, size: 18),
              label: Text(localizations.formatMediumDate(_occurredAt)),
            ),
            OutlinedButton.icon(
              onPressed: _pickTime,
              icon: const Icon(Icons.schedule, size: 18),
              label: Text(
                localizations.formatTimeOfDay(
                  TimeOfDay.fromDateTime(_occurredAt),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        TextField(
          key: const Key('entry_note'),
          controller: _note,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Note (optional)'),
        ),
        ErrorText(_error),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('entry_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}
