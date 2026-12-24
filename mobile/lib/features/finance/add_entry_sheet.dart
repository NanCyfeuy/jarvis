import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

const _entryTypes = <String, String>{
  'expense': 'Expense',
  'income': 'Income',
  'transfer': 'Transfer',
};

/// Records an expense, an income, or a transfer between wallets, or edits one
/// when [transaction] or [transfer] is given.
class AddEntrySheet extends StatefulWidget {
  const AddEntrySheet({
    super.key,
    required this.controller,
    this.transaction,
    this.transfer,
  });

  final FinanceController controller;
  final FinanceTransactionItem? transaction;
  final TransferItem? transfer;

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
  String _initialAmount = '';

  FinanceTransactionItem? get _transaction => widget.transaction;
  TransferItem? get _transfer => widget.transfer;
  bool get _isEdit => _transaction != null || _transfer != null;

  @override
  void initState() {
    super.initState();
    final transaction = _transaction;
    final transfer = _transfer;
    if (transaction != null) {
      _type = transaction.txType;
      _walletId = transaction.walletId;
      _categoryKey = transaction.category;
      _note.text = transaction.description;
      _occurredAt = transaction.occurredAt.toLocal();
      _initialAmount = _amountText(transaction.amount);
    } else if (transfer != null) {
      _type = 'transfer';
      _fromId = transfer.fromWalletId;
      _toId = transfer.toWalletId;
      _note.text = transfer.notes ?? '';
      _occurredAt = transfer.occurredAt.toLocal();
      _initialAmount = _amountText(transfer.amount);
    }
    _amount.text = _initialAmount;
  }

  static String _amountText(double amount) => amount == amount.roundToDouble()
      ? amount.toStringAsFixed(0)
      : amount.toStringAsFixed(2);

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Active wallets, and [keepId] even when it is archived.
  List<WalletItem> _selectableWallets(String? keepId) => widget
      .controller
      .wallets
      .where((wallet) => !wallet.isArchived || wallet.id == keepId)
      .toList();

  WalletItem? _walletById(String? id) {
    final wallets = _isEdit
        ? widget.controller.wallets
        : widget.controller.activeWallets;
    for (final wallet in wallets) {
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
    final amountKept = _isEdit && _amount.text == _initialAmount;
    if (!amountKept && (amount == null || amount <= 0)) {
      return 'Enter an amount above zero, for example 45000 or 12.50.';
    }
    if (_transaction != null) {
      return _note.text.trim().isEmpty ? 'Enter a description.' : null;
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

  bool get _timeChanged {
    final original = (_transaction?.occurredAt ?? _transfer!.occurredAt)
        .toLocal();
    return !DateUtils.isSameDay(original, _occurredAt) ||
        original.hour != _occurredAt.hour ||
        original.minute != _occurredAt.minute;
  }

  /// The fields that differ from the edited entry.
  Map<String, dynamic> _changes(double? amount) {
    final note = _note.text.trim();
    final amountChanged = _amount.text != _initialAmount;
    final occurredAt = _occurredAt.toUtc().toIso8601String();
    final transaction = _transaction;
    if (transaction != null) {
      return {
        if (_type != transaction.txType) 'tx_type': _type,
        if (amountChanged && amount != transaction.amount) 'amount': amount,
        if (_walletId != transaction.walletId) 'wallet_id': _walletId,
        if (_categoryKey != transaction.category) 'category': _categoryKey,
        if (note != transaction.description.trim()) 'description': note,
        if (_timeChanged) 'occurred_at': occurredAt,
      };
    }
    final transfer = _transfer!;
    return {
      if (_fromId != transfer.fromWalletId) 'from_wallet_id': _fromId,
      if (_toId != transfer.toWalletId) 'to_wallet_id': _toId,
      if (amountChanged && amount != transfer.amount) 'amount': amount,
      if (_timeChanged) 'occurred_at': occurredAt,
      if (note != (transfer.notes ?? '').trim())
        'notes': note.isEmpty ? null : note,
    };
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
    final Future<String?> Function() request;
    if (_isEdit) {
      final changes = _changes(amount);
      if (changes.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
      final transaction = _transaction;
      request = transaction != null
          ? () => widget.controller.updateTransaction(transaction.id, changes)
          : () => widget.controller.updateTransfer(_transfer!.id, changes);
    } else {
      request = () => _send(amount!);
    }
    await _submit(request);
  }

  Future<void> _delete() async {
    final transaction = _transaction;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          transaction != null ? 'Delete transaction?' : 'Delete transfer?',
        ),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('entry_delete_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    await _submit(
      transaction != null
          ? () => widget.controller.deleteTransaction(transaction.id)
          : () => widget.controller.deleteTransfer(_transfer!.id),
    );
  }

  /// Runs a write; closes the sheet on success, otherwise shows the message.
  Future<void> _submit(Future<String?> Function() request) async {
    final messenger = ScaffoldMessenger.of(context);
    final error = await request();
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
    ValueChanged<String> onSelected, {
    String? keepId,
  }) {
    final tokens = context.jarvis;
    return Wrap(
      spacing: JarvisSpacing.buttonGap,
      children: [
        for (final wallet in _selectableWallets(keepId))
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

  void _selectType(String type) {
    if (_type == type) {
      return;
    }
    final transaction = _transaction;
    setState(() {
      _type = type;
      _error = null;
      if (transaction == null) {
        _categoryKey = null;
      } else if (type == transaction.txType) {
        _categoryKey = transaction.category;
      } else if (!_categories.any((c) => c.key == _categoryKey)) {
        _categoryKey = 'other';
      }
    });
  }

  /// Categories for the chosen type, plus the edited entry's own one.
  List<FinanceCategoryItem> get _categories {
    final categories = widget.controller.categories;
    final transaction = _transaction;
    final own = transaction != null && _type == transaction.txType
        ? transaction.category
        : null;
    return [
      for (final category in categories)
        if (category.appliesTo(_type) || category.key == own) category,
      if (own != null && !categories.any((c) => c.key == own))
        categoryFor(categories, own, kind: _type),
    ];
  }

  Widget _buildSheet(BuildContext context) {
    final tokens = context.jarvis;
    final localizations = MaterialLocalizations.of(context);
    final isTransfer = _type == 'transfer';
    final controller = widget.controller;
    return SheetBody(
      title: _transaction != null
          ? 'Edit transaction'
          : _transfer != null
          ? 'Edit transfer'
          : 'Add transaction',
      children: [
        if (_transfer == null) ...[
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final type in _entryTypes.entries)
                if (_transaction == null || type.key != 'transfer')
                  OptionChip(
                    key: Key('entry_type_${type.key}'),
                    label: type.value,
                    selected: _type == type.key,
                    onSelected: () => _selectType(type.key),
                  ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
        ],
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
            keepId: _transfer?.fromWalletId,
          ),
          const FieldLabel('To wallet'),
          _walletChips(
            'entry_to',
            _toId,
            (id) => _toId = id,
            keepId: _transfer?.toWalletId,
          ),
        ] else ...[
          const FieldLabel('Wallet'),
          _walletChips(
            'entry_wallet',
            _walletId ?? _defaultWalletId,
            (id) => _walletId = id,
            keepId: _transaction?.walletId,
          ),
          const FieldLabel('Category'),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final category in _categories)
                OptionChip(
                  key: Key('entry_category_${category.key}'),
                  label: category.name,
                  icon: categoryIconData(category.icon),
                  iconColor: apiColor(category.color, tokens.textSecondary),
                  selected: _categoryKey == category.key,
                  onSelected: () => setState(() => _categoryKey = category.key),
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
          decoration: InputDecoration(
            labelText: _transaction != null ? 'Description' : 'Note (optional)',
          ),
        ),
        ErrorText(_error),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('entry_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
        if (_isEdit) ...[
          const SizedBox(height: JarvisSpacing.buttonGap),
          OutlinedButton.icon(
            key: const Key('entry_delete'),
            onPressed: _saving ? null : _delete,
            style: OutlinedButton.styleFrom(
              foregroundColor: tokens.semanticDanger,
              side: BorderSide(color: tokens.semanticDanger),
            ),
            icon: const Icon(Icons.delete_outline, size: 18),
            label: const Text('Delete'),
          ),
        ],
      ],
    );
  }
}
