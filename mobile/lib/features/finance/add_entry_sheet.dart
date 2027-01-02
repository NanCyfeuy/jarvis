import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

Map<String, String> get _entryTypes => <String, String>{
  'expense': tr('Expense', 'Pengeluaran'),
  'income': tr('Income', 'Pemasukan'),
  'transfer': tr('Transfer', 'Transfer'),
};

/// Money that was read from a picture, to be checked and recorded.
class MoneyDraft {
  const MoneyDraft({
    required this.type,
    required this.amount,
    this.party = '',
    this.occurredAt,
  });

  /// `expense`, `income` or `transfer` between the user's own wallets.
  final String type;
  final double amount;

  /// Who was paid or who paid.
  final String party;
  final DateTime? occurredAt;

  /// What a look at a picture says about money, or null when it says nothing.
  static MoneyDraft? fromAnalysis(Object? analysis) {
    if (analysis is! Map) {
      return null;
    }
    var money = analysis['money'];
    var type = money is Map ? money['direction'] : null;
    var party = money is Map ? money['party'] : null;
    if (money is! Map) {
      // A shop receipt may come as an entry only.
      for (final item in analysis['extracted_items'] as List? ?? const []) {
        if (item is Map && item['action_type'] == 'record_transaction') {
          money = item['payload'];
          type = money is Map ? money['tx_type'] : null;
          party = money is Map ? money['description'] : null;
          break;
        }
      }
    }
    if (money is! Map || !_entryTypes.containsKey(type)) {
      return null;
    }
    final amount = money['amount'];
    if (amount is! num || amount <= 0) {
      return null;
    }
    return MoneyDraft(
      type: '$type',
      amount: amount.toDouble(),
      party: '${party ?? ''}'.trim(),
      occurredAt: DateTime.tryParse('${money['occurred_at']}')?.toLocal(),
    );
  }
}

/// Records an expense, an income, or a transfer between wallets, or edits one
/// when [transaction] or [transfer] is given.
class AddEntrySheet extends StatefulWidget {
  const AddEntrySheet({
    super.key,
    required this.controller,
    this.transaction,
    this.transfer,
    this.draft,
  });

  final FinanceController controller;
  final FinanceTransactionItem? transaction;
  final TransferItem? transfer;

  /// Fills a new entry. The wallet and the category are left for the user.
  final MoneyDraft? draft;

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

  /// Says that an entry like this one is there already.
  String? _double;

  /// What [_double] was last asked about.
  String? _askedAbout;

  FinanceTransactionItem? get _transaction => widget.transaction;
  TransferItem? get _transfer => widget.transfer;
  /// What the money of a debt was, and in which wallet, is changed there.
  bool get _isLoan => _transaction?.isLoan ?? false;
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
      _initialAmount = amountText(transaction.amount);
    } else if (transfer != null) {
      _type = 'transfer';
      _fromId = transfer.fromWalletId;
      _toId = transfer.toWalletId;
      _note.text = transfer.notes ?? '';
      _occurredAt = transfer.occurredAt.toLocal();
      _initialAmount = amountText(transfer.amount);
    } else if (widget.draft case final draft?) {
      _type = draft.type;
      _note.text = draft.party;
      _occurredAt = draft.occurredAt ?? DateTime.now();
      _initialAmount = amountText(draft.amount);
    }
    _amount.text = _initialAmount;
    if (widget.draft != null) {
      _amount.addListener(_lookForDouble);
    }
  }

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

  /// The wallet that is taken when none is chosen. Money that was read from a
  /// picture can have gone through any of them.
  String? get _fallbackWalletId =>
      widget.draft == null ? _defaultWalletId : null;

  /// Warns of an entry with this amount in a chosen wallet on this day. True
  /// when that warning is new.
  Future<bool> _lookForDouble() async {
    final amount = parseAmount(_amount.text);
    final wallets = [
      if (_type != 'transfer') ?_walletId else ...[?_fromId, ?_toId],
    ];
    final day = DateUtils.dateOnly(_occurredAt);
    final about = '$_type $amount $wallets $day';
    if (about == _askedAbout) {
      return false;
    }
    _askedAbout = about;
    var found = false;
    if (amount != null && amount > 0) {
      for (final wallet in wallets) {
        found = found || await widget.controller.hasEntry(wallet, amount, day);
      }
    }
    if (!mounted || about != _askedAbout) {
      return false;
    }
    setState(
      () => _double = found
          ? tr(
              'An entry with this amount in this wallet is there on this day. '
                  'Save only when it is another one.',
              'Sudah ada catatan dengan jumlah ini di dompet ini pada hari itu. '
                  'Simpan hanya kalau ini yang lain.',
            )
          : null,
    );
    return found;
  }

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
      if (widget.draft != null) {
        await _lookForDouble();
      }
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
      return tr(
        'Enter an amount above zero, for example 45000 or 12.50.',
        'Isi jumlah lebih dari nol, misalnya 45.000 atau 12,50.',
      );
    }
    if (_transaction != null) {
      return _note.text.trim().isEmpty
          ? tr('Enter a description.', 'Isi keterangannya.')
          : null;
    }
    if (_type != 'transfer') {
      if (_walletById(_walletId ?? _fallbackWalletId) == null) {
        return tr('Choose a wallet.', 'Pilih dompet.');
      }
      return widget.draft != null && _categoryKey == null
          ? tr('Choose a category.', 'Pilih kategori.')
          : null;
    }
    final from = _walletById(_fromId ?? _fallbackWalletId);
    final to = _walletById(_toId);
    if (from == null || to == null) {
      return tr('Choose both wallets.', 'Pilih kedua dompet.');
    }
    if (from.id == to.id) {
      return tr(
        'Choose two different wallets.',
        'Pilih dua dompet yang berbeda.',
      );
    }
    if (from.currency != to.currency) {
      return tr(
        'Both wallets must use the same currency.',
        'Kedua dompet harus memakai mata uang yang sama.',
      );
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
    var categoryName = tr('Other', 'Lainnya');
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
      // The first press shows the warning, the next one records.
      if (widget.draft != null && await _lookForDouble()) {
        if (mounted) {
          setState(() => _saving = false);
        }
        return;
      }
      if (!mounted) {
        return;
      }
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
          transaction != null
              ? tr('Delete transaction?', 'Hapus transaksi?')
              : tr('Delete transfer?', 'Hapus transfer?'),
        ),
        content: Text(tr('This cannot be undone.', 'Tidak bisa dikembalikan.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('entry_delete_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(tr('Delete', 'Hapus')),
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
    return ChipLine(
      children: [
        for (final wallet in _selectableWallets(keepId))
          OptionChip(
            key: Key('${keyPrefix}_${wallet.id}'),
            label: wallet.name,
            icon: walletIconData(wallet.icon),
            iconColor: apiInk(context, wallet.color),
            selected: selectedId == wallet.id,
            onSelected: () {
              setState(() => onSelected(wallet.id));
              if (widget.draft != null) {
                _lookForDouble();
              }
            },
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

  /// Of the wallet that pays or receives.
  String get _currency =>
      _walletById(
        (_type == 'transfer' ? _fromId : _walletId) ?? _defaultWalletId,
      )?.currency ??
      widget.controller.defaultCurrency;

  Widget _buildSheet(BuildContext context) {
    final tokens = context.jarvis;
    final localizations = MaterialLocalizations.of(context);
    final isTransfer = _type == 'transfer';
    final controller = widget.controller;
    final types = [
      for (final type in _entryTypes.entries)
        if (_transaction == null || type.key != 'transfer') type,
    ];
    return SheetBody(
      title: _transaction != null
          ? tr('Edit transaction', 'Ubah transaksi')
          : _transfer != null
          ? tr('Edit transfer', 'Ubah transfer')
          : tr('Add transaction', 'Transaksi baru'),
      action: !_isEdit
          ? null
          : IconButton(
              key: const Key('entry_delete'),
              tooltip: tr('Delete', 'Hapus'),
              onPressed: _saving ? null : _delete,
              color: tokens.semanticDanger,
              icon: const Icon(LucideIcons.trash2, size: 20),
            ),
      error: _error,
      button: SaveButton(
        key: const Key('entry_save'),
        isSaving: _saving,
        onPressed: _save,
      ),
      children: [
        if (_double case final warning?) ErrorText(warning),
        if (_isLoan) ...[
          Text(
            formatMoney(_transaction!.amount, _transaction!.currency),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(
            tr(
              'This is the money of a debt. Change its amount in Debts and '
                  'bills.',
              'Ini uang sebuah utang. Ubah jumlahnya di Utang dan patungan.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ] else if (_transfer == null)
          SegmentBar(
            segments: [
              for (final type in types)
                (key: Key('entry_type_${type.key}'), label: type.value),
            ],
            selected: types.indexWhere((type) => type.key == _type),
            onSelect: (index) => _selectType(types[index].key),
          ),
        const SizedBox(height: 8),
        if (!_isLoan)
          AmountInput(
            fieldKey: const Key('entry_amount'),
            controller: _amount,
            currency: _currency,
            autofocus: !_isEdit && widget.draft == null,
          ),
        if (controller.activeWallets.isEmpty) ...[
          ErrorText(
            controller.errorMessage ??
                tr('Wallets are still loading.', 'Dompet masih dimuat.'),
          ),
          TextButton(
            onPressed: controller.isLoading ? null : controller.load,
            child: Text(tr('Reload wallets', 'Muat ulang dompet')),
          ),
        ],
        if (isTransfer) ...[
          FieldLabel(tr('From wallet', 'Dari dompet')),
          _walletChips(
            'entry_from',
            _fromId ?? _fallbackWalletId,
            (id) => _fromId = id,
            keepId: _transfer?.fromWalletId,
          ),
          FieldLabel(tr('To wallet', 'Ke dompet')),
          _walletChips(
            'entry_to',
            _toId,
            (id) => _toId = id,
            keepId: _transfer?.toWalletId,
          ),
        ] else if (!_isLoan) ...[
          FieldLabel(tr('Wallet', 'Dompet')),
          _walletChips(
            'entry_wallet',
            _walletId ?? _fallbackWalletId,
            (id) => _walletId = id,
            keepId: _transaction?.walletId,
          ),
          FieldLabel(tr('Category', 'Kategori')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final category in _categories)
                OptionChip(
                  key: Key('entry_category_${category.key}'),
                  label: category.name,
                  icon: categoryIconData(category.icon),
                  iconColor: apiInk(context, category.color),
                  selected: _categoryKey == category.key,
                  onSelected: () => setState(() => _categoryKey = category.key),
                ),
            ],
          ),
        ],
        const SizedBox(height: 20),
        TextField(
          key: const Key('entry_note'),
          controller: _note,
          textCapitalization: TextCapitalization.sentences,
          decoration: sheetInput(
            context,
            _transaction != null
                ? tr('Description', 'Keterangan')
                : tr('Note (optional)', 'Catatan (boleh kosong)'),
          ),
        ),
        const SizedBox(height: 12),
        AppCard(
          children: [
            ValueRow(
              icon: LucideIcons.calendar,
              label: tr('Date', 'Tanggal'),
              value: localizations.formatMediumDate(_occurredAt),
              onTap: _pickDate,
            ),
            ValueRow(
              icon: LucideIcons.clock,
              label: tr('Time', 'Jam'),
              value: localizations.formatTimeOfDay(
                TimeOfDay.fromDateTime(_occurredAt),
              ),
              onTap: _pickTime,
            ),
          ],
        ),
      ],
    );
  }
}
