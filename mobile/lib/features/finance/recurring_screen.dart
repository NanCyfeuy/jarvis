import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

enum _RecurringAction { edit, pause, resume, delete }

Map<String, String> get _frequencies => <String, String>{
  'daily': tr('Daily', 'Harian'),
  'weekly': tr('Weekly', 'Mingguan'),
  'monthly': tr('Monthly', 'Bulanan'),
  'yearly': tr('Yearly', 'Tahunan'),
};

Map<String, String> get _txTypes => <String, String>{
  'expense': tr('Expense', 'Pengeluaran'),
  'income': tr('Income', 'Pemasukan'),
};

/// Human-readable recurrence frequency, e.g. `Monthly` or `Every 2 weeks`.
String formatRecurrence(String frequency, int interval) {
  if (interval <= 1) {
    return _frequencies[frequency] ?? frequency;
  }
  final unit = switch (frequency) {
    'daily' => tr('days', 'hari'),
    'weekly' => tr('weeks', 'minggu'),
    'monthly' => tr('months', 'bulan'),
    'yearly' => tr('years', 'tahun'),
    _ => frequency,
  };
  return tr('Every $interval $unit', 'Setiap $interval $unit');
}

DateTime _parseLocalDate(String ymd) {
  final parts = ymd.split('-');
  if (parts.length == 3) {
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime(y, m, d);
    }
  }
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

/// Lists recurring transaction rules with create, edit, pause, resume, and delete.
class RecurringScreen extends StatefulWidget {
  const RecurringScreen({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<RecurringScreen> createState() => _RecurringScreenState();
}

class _RecurringScreenState extends State<RecurringScreen> {
  List<RecurringRuleItem>? _rules;
  bool _loading = false;
  bool _busy = false;
  String? _loadError;
  String? _actionError;
  int _generation = 0;
  int _seenRevision = 0;

  FinanceController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenRevision = _controller.revision;
    _controller.addListener(_onFinanceChanged);
    _load();
  }

  @override
  void dispose() {
    _controller.removeListener(_onFinanceChanged);
    super.dispose();
  }

  void _onFinanceChanged() {
    if (_controller.revision != _seenRevision) {
      _seenRevision = _controller.revision;
      _load();
    } else {
      // Wallets and categories may arrive after this screen's own data.
      setState(() {});
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final decoded = await _controller.read('/recurring', const {});
      if (!mounted || generation != _generation) {
        return;
      }
      if (decoded is! Map<String, dynamic>) {
        setState(() {
          _loading = false;
          _loadError = tr(
            'Unexpected response from the server',
            'Jawaban server tidak bisa dibaca',
          );
        });
        return;
      }
      final rawItems = decoded['items'];
      final items = rawItems is List
          ? rawItems
                .whereType<Map>()
                .map(
                  (e) => RecurringRuleItem.fromJson(
                    e.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                )
                .toList()
          : const <RecurringRuleItem>[];
      setState(() {
        _rules = items;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    } catch (e) {
      if (!mounted || generation != _generation) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  Future<void> _run(Future<String?> Function() write) async {
    setState(() {
      _busy = true;
      _actionError = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await write();
    if (mounted) {
      setState(() {
        _busy = false;
        _actionError = error;
      });
    } else if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
  }

  void _openForm([RecurringRuleItem? rule]) {
    showFinanceSheet<void>(
      context,
      (_) => RecurringFormSheet(controller: _controller, rule: rule),
    );
  }

  Future<void> _delete(RecurringRuleItem rule) async {
    final confirmed = await confirmDelete(
      context,
      title: tr('Delete recurring rule', 'Hapus transaksi rutin'),
      message: tr(
        'Delete "${rule.description}"? Transactions already created will remain.',
        'Hapus "${rule.description}"? Transaksi yang sudah tercatat tetap ada.',
      ),
      confirmKey: const Key('recurring_delete_confirm'),
    );
    if (confirmed && mounted) {
      await _run(() => _controller.deleteRecurringRule(rule.id));
    }
  }

  void _onAction(RecurringRuleItem rule, _RecurringAction action) {
    switch (action) {
      case _RecurringAction.edit:
        _openForm(rule);
      case _RecurringAction.pause:
        _run(
          () => _controller.updateRecurringRule(rule.id, {'is_active': false}),
        );
      case _RecurringAction.resume:
        _run(
          () => _controller.updateRecurringRule(rule.id, {'is_active': true}),
        );
      case _RecurringAction.delete:
        _delete(rule);
    }
  }

  String _walletName(String id) {
    for (final w in _controller.wallets) {
      if (w.id == id) {
        return w.name;
      }
    }
    return tr('Unknown wallet', 'Dompet tidak dikenal');
  }

  Widget _buildRule(BuildContext context, RecurringRuleItem rule) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final category = categoryFor(_controller.categories, rule.category);
    final isIncome = rule.txType == 'income';
    final small = textTheme.bodySmall;
    final next = rule.isActive ? rule.nextDueDate : null;
    final nextDay = next == null ? null : formatDay(_parseLocalDate(next));
    return AppRow(
      key: Key('recurring_row_${rule.id}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
      onTap: _busy ? null : () => _openForm(rule),
      leading: ApiBubble(categoryIconData(category.icon), category.color),
      title: rule.description,
      subtitleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatRecurrence(rule.frequency, rule.interval)} · ${_walletName(rule.walletId)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
          if (nextDay != null)
            Text(tr('Next: $nextDay', 'Berikutnya: $nextDay'), style: small),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                signedMoney(
                  isIncome ? rule.amount : -rule.amount,
                  rule.currency,
                ),
                style: textTheme.bodyLarge?.copyWith(
                  color: !rule.isActive
                      ? tokens.textSecondary
                      : isIncome
                      ? tokens.semanticSuccess
                      : null,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          PopupMenuButton<_RecurringAction>(
            key: Key('recurring_menu_${rule.id}'),
            tooltip: tr('Recurring rule options', 'Pilihan transaksi rutin'),
            icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
            enabled: !_busy,
            onSelected: (action) => _onAction(rule, action),
            itemBuilder: (_) => [
              PopupMenuItem<_RecurringAction>(
                key: Key('recurring_edit_${rule.id}'),
                value: _RecurringAction.edit,
                child: Text(tr('Edit', 'Ubah')),
              ),
              if (rule.isActive)
                PopupMenuItem<_RecurringAction>(
                  key: Key('recurring_pause_${rule.id}'),
                  value: _RecurringAction.pause,
                  child: Text(tr('Pause', 'Jeda')),
                )
              else if (rule.isPaused)
                PopupMenuItem<_RecurringAction>(
                  key: Key('recurring_resume_${rule.id}'),
                  value: _RecurringAction.resume,
                  child: Text(tr('Resume', 'Lanjutkan')),
                ),
              PopupMenuItem<_RecurringAction>(
                key: Key('recurring_delete_${rule.id}'),
                value: _RecurringAction.delete,
                child: Text(tr('Delete', 'Hapus')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rules = _rules ?? const <RecurringRuleItem>[];
    // The next one first.
    final active = rules.where((rule) => rule.isActive).toList()
      ..sort((a, b) => (a.nextDueDate ?? '9').compareTo(b.nextDueDate ?? '9'));
    final paused = rules.where((rule) => rule.isPaused);
    final ended = rules.where((rule) => !rule.isActive && !rule.isPaused);
    return FinanceListPage(
      title: tr('Recurring', 'Transaksi rutin'),
      id: 'recurring',
      addLabel: tr('Add recurring rule', 'Tambah transaksi rutin'),
      onAdd: _openForm,
      onRefresh: () => Future.wait([_controller.load(), _load()]),
      isBusy: _busy,
      actionError: _actionError,
      loadError: _loadError,
      onRetry: _load,
      isLoading: _loading && _rules == null,
      emptyText: rules.isEmpty
          ? tr(
              'No recurring rules yet. Add what comes back, such as rent or a salary, and it is recorded on its day.',
              'Belum ada transaksi rutin. Tambahkan yang selalu berulang, seperti sewa atau gaji, agar tercatat sendiri pada harinya.',
            )
          : null,
      children: [
        for (final (title, group) in [
          (
            paused.isEmpty && ended.isEmpty ? null : tr('Active', 'Aktif'),
            active,
          ),
          (tr('Paused', 'Dijeda'), paused),
          (tr('Ended', 'Berakhir'), ended),
        ])
          if (group.isNotEmpty)
            PageItem(
              child: AppCard(
                isPlain: true,
                title: title,
                children: [for (final rule in group) _buildRule(context, rule)],
              ),
            ),
      ],
    );
  }
}

/// Creates a recurring rule, or edits [rule] when given.
class RecurringFormSheet extends StatefulWidget {
  const RecurringFormSheet({super.key, required this.controller, this.rule});

  final FinanceController controller;
  final RecurringRuleItem? rule;

  @override
  State<RecurringFormSheet> createState() => _RecurringFormSheetState();
}

class _RecurringFormSheetState extends State<RecurringFormSheet> {
  late final TextEditingController _amount;
  late final TextEditingController _description;
  late final TextEditingController _interval;
  late final TextEditingController _notes;
  late String _txType;
  String? _walletId;
  String? _categoryKey;
  late String _frequency;
  late String _startDate;
  String? _endDate;
  bool _saving = false;
  bool _pendingRunDue = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final rule = widget.rule;
    final now = DateTime.now();
    _txType = rule?.txType ?? 'expense';
    _walletId = rule?.walletId;
    _categoryKey = rule?.category;
    _frequency = rule?.frequency ?? 'monthly';
    _startDate = rule?.startDate ?? dateParam(now);
    _endDate = rule?.endDate;
    _amount = TextEditingController(
      text: rule == null ? '' : amountText(rule.amount),
    );
    _description = TextEditingController(text: rule?.description ?? '');
    _interval = TextEditingController(text: '${rule?.interval ?? 1}');
    _notes = TextEditingController(text: rule?.notes ?? '');
  }

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _interval.dispose();
    _notes.dispose();
    super.dispose();
  }

  String? get _defaultWalletId {
    for (final w in widget.controller.activeWallets) {
      if (w.isDefault) {
        return w.id;
      }
    }
    if (widget.controller.activeWallets.isNotEmpty) {
      return widget.controller.activeWallets.first.id;
    }
    return null;
  }

  List<WalletItem> get _selectableWallets => widget.controller.wallets
      .where((w) => !w.isArchived || w.id == widget.rule?.walletId)
      .toList();

  List<FinanceCategoryItem> get _selectableCategories {
    final all = widget.controller.categories;
    final own = widget.rule != null && _txType == widget.rule!.txType
        ? widget.rule!.category
        : null;
    return [
      for (final c in all)
        if (c.appliesTo(_txType) || c.key == own) c,
      if (own != null && !all.any((c) => c.key == own))
        categoryFor(all, own, kind: _txType),
    ];
  }

  Future<void> _pickStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _parseLocalDate(_startDate),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _startDate = dateParam(picked));
    }
  }

  Future<void> _pickEndDate() async {
    final initial = _endDate != null
        ? _parseLocalDate(_endDate!)
        : _parseLocalDate(_startDate);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _endDate = dateParam(picked));
    }
  }

  Future<void> _runDueAndFinish(ScaffoldMessengerState messenger) async {
    final runError = await widget.controller.runDueRecurring();
    if (!mounted) {
      if (runError != null) {
        messenger.showSnackBar(SnackBar(content: Text(runError)));
      }
      return;
    }
    if (runError == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      _pendingRunDue = true;
      _error = tr(
        'Rule saved, but due transactions could not be created: $runError',
        'Aturan tersimpan, tetapi transaksi yang jatuh tempo belum tercatat: $runError',
      );
    });
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (_pendingRunDue) {
      setState(() {
        _saving = true;
        _error = null;
      });
      await _runDueAndFinish(messenger);
      return;
    }

    final amount = parseAmount(_amount.text);
    final description = _description.text.trim();
    final interval = int.tryParse(_interval.text.trim());
    final walletId = _walletId ?? _defaultWalletId;
    if (amount == null || amount <= 0) {
      setState(
        () => _error = tr(
          'Enter an amount above zero, for example 350000.',
          'Isi jumlah lebih dari nol, misalnya 350.000.',
        ),
      );
      return;
    }
    if (description.isEmpty) {
      setState(() => _error = tr('Enter a description.', 'Isi keterangannya.'));
      return;
    }
    if (interval == null || interval < 1 || interval > 365) {
      setState(
        () => _error = tr(
          'Enter an interval between 1 and 365.',
          'Isi jarak antara 1 dan 365.',
        ),
      );
      return;
    }
    if (walletId == null) {
      setState(() => _error = tr('Choose a wallet.', 'Pilih dompet.'));
      return;
    }
    if (_endDate != null && _endDate!.compareTo(_startDate) < 0) {
      setState(
        () => _error = tr(
          'End date must be on or after the start date.',
          'Tanggal akhir tidak boleh sebelum tanggal mulai.',
        ),
      );
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final rule = widget.rule;
    final notes = _notes.text.trim();
    final categoryKey = _categoryKey ?? 'other';
    final String? error;
    if (rule == null) {
      error = await widget.controller.createRecurringRule({
        'tx_type': _txType,
        'amount': amount,
        'description': description,
        'frequency': _frequency,
        'interval': interval,
        'start_date': _startDate,
        if (_endDate != null) 'end_date': _endDate,
        'wallet_id': walletId,
        'category': categoryKey,
        if (notes.isNotEmpty) 'notes': notes,
      });
    } else {
      final changes = <String, dynamic>{
        if (_txType != rule.txType) 'tx_type': _txType,
        if (amount != rule.amount) 'amount': amount,
        if (description != rule.description) 'description': description,
        if (_frequency != rule.frequency) 'frequency': _frequency,
        if (interval != rule.interval) 'interval': interval,
        if (_startDate != rule.startDate) 'start_date': _startDate,
        if (_endDate != rule.endDate) 'end_date': _endDate,
        if (walletId != rule.walletId) 'wallet_id': walletId,
        if (categoryKey != rule.category) 'category': categoryKey,
        if (notes != (rule.notes ?? '').trim())
          'notes': notes.isEmpty ? null : notes,
      };
      error = changes.isEmpty
          ? null
          : await widget.controller.updateRecurringRule(rule.id, changes);
    }

    if (!mounted) {
      if (error != null) {
        messenger.showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    if (error != null) {
      final friendly = widget.controller.lastErrorCode == 'TOO_MANY_PAST_DATES'
          ? tr(
              'Too many past dates would be created. Choose a more recent start date.',
              'Terlalu banyak tanggal lampau yang akan dicatat. Pilih tanggal mulai yang lebih baru.',
            )
          : error;
      setState(() {
        _saving = false;
        _error = friendly;
      });
      return;
    }

    final today = dateParam(DateTime.now());
    final isActive = rule == null || rule.isActive;
    if (isActive && _startDate.compareTo(today) <= 0) {
      await _runDueAndFinish(messenger);
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final selectedWallet = _walletId ?? _defaultWalletId;
    final controller = widget.controller;
    final endDate = _endDate;
    final types = _txTypes.entries.toList();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => SheetBody(
        title: widget.rule == null
            ? tr('New recurring rule', 'Transaksi rutin baru')
            : tr('Edit recurring rule', 'Ubah transaksi rutin'),
        error: _error,
        button: SaveButton(
          key: const Key('recurring_form_save'),
          isSaving: _saving,
          label: _pendingRunDue
              ? tr('Retry due transactions', 'Catat ulang yang jatuh tempo')
              : null,
          onPressed: _save,
        ),
        children: [
          SegmentBar(
            segments: [
              for (final type in types)
                (
                  key: Key('recurring_form_type_${type.key}'),
                  label: type.value,
                ),
            ],
            selected: types.indexWhere((type) => type.key == _txType),
            onSelect: (index) => setState(() {
              _txType = types[index].key;
              if (!_selectableCategories.any((c) => c.key == _categoryKey)) {
                _categoryKey = null;
              }
            }),
          ),
          const SizedBox(height: 8),
          AmountInput(
            fieldKey: const Key('recurring_form_amount'),
            controller: _amount,
            currency:
                controller.walletById(selectedWallet)?.currency ??
                controller.defaultCurrency,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('recurring_form_description'),
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: sheetInput(context, tr('Description', 'Keterangan')),
          ),
          FieldLabel(tr('Wallet', 'Dompet')),
          ChipLine(
            children: [
              for (final wallet in _selectableWallets)
                OptionChip(
                  key: Key('recurring_form_wallet_${wallet.id}'),
                  label: wallet.name,
                  icon: walletIconData(wallet.icon),
                  iconColor: apiInk(context, wallet.color),
                  selected: selectedWallet == wallet.id,
                  onSelected: () => setState(() => _walletId = wallet.id),
                ),
            ],
          ),
          FieldLabel(tr('Category', 'Kategori')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final category in _selectableCategories)
                OptionChip(
                  key: Key('recurring_form_category_${category.key}'),
                  label: category.name,
                  icon: categoryIconData(category.icon),
                  iconColor: apiInk(context, category.color),
                  selected: (_categoryKey ?? 'other') == category.key,
                  onSelected: () => setState(() => _categoryKey = category.key),
                ),
            ],
          ),
          FieldLabel(tr('Frequency', 'Seberapa sering')),
          ChipLine(
            children: [
              for (final entry in _frequencies.entries)
                OptionChip(
                  key: Key('recurring_form_freq_${entry.key}'),
                  label: entry.value,
                  selected: _frequency == entry.key,
                  onSelected: () => setState(() => _frequency = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('recurring_form_interval'),
            controller: _interval,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: sheetInput(
              context,
              tr('Repeat every', 'Ulangi setiap'),
              hint: '1',
            ).copyWith(suffixText: _intervalUnit),
          ),
          const SizedBox(height: 12),
          AppCard(
            children: [
              ValueRow(
                key: const Key('recurring_form_start_date'),
                icon: LucideIcons.calendar,
                label: tr('Start', 'Mulai'),
                value: formatDay(_parseLocalDate(_startDate)),
                onTap: _saving ? null : _pickStartDate,
              ),
              AppRow(
                key: const Key('recurring_form_end_date'),
                minHeight: 52,
                padding: EdgeInsets.fromLTRB(
                  16,
                  2,
                  endDate == null ? 16 : 4,
                  2,
                ),
                leading: Icon(
                  LucideIcons.calendarX,
                  size: 22,
                  color: context.jarvis.textPrimary,
                ),
                title: tr('End', 'Berakhir'),
                onTap: _saving ? null : _pickEndDate,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: MutedText(
                        endDate == null
                            ? tr('None', 'Tidak ada')
                            : formatDay(_parseLocalDate(endDate)),
                      ),
                    ),
                    if (endDate == null) ...[
                      const SizedBox(width: 4),
                      Icon(
                        LucideIcons.chevronRight,
                        size: 18,
                        color: context.jarvis.textSecondary,
                      ),
                    ] else
                      IconButton(
                        key: const Key('recurring_form_clear_end_date'),
                        tooltip: tr('Remove end date', 'Hapus tanggal akhir'),
                        onPressed: _saving
                            ? null
                            : () => setState(() => _endDate = null),
                        icon: const Icon(LucideIcons.x, size: 18),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('recurring_form_notes'),
            controller: _notes,
            textCapitalization: TextCapitalization.sentences,
            decoration: sheetInput(
              context,
              tr('Notes (optional)', 'Catatan (boleh kosong)'),
            ),
          ),
        ],
      ),
    );
  }

  String get _intervalUnit => switch (_frequency) {
    'daily' => tr('days', 'hari'),
    'weekly' => tr('weeks', 'minggu'),
    'monthly' => tr('months', 'bulan'),
    _ => tr('years', 'tahun'),
  };
}
