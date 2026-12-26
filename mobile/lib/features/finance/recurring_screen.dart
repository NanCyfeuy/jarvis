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

Map<String, String> get _txTypes => <String, String>{'expense': tr('Expense', 'Pengeluaran'), 'income': tr('Income', 'Pemasukan')};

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
          _loadError = tr('Unexpected response from the server', 'Jawaban server tidak bisa dibaca');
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.jarvis.bgSurface,
        title: Text(tr('Delete recurring rule', 'Hapus transaksi rutin')),
        content: Text(
          tr('Delete "${rule.description}"? Transactions already created will remain.', 'Hapus "${rule.description}"? Transaksi yang sudah tercatat tetap ada.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: const Key('recurring_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(() => _controller.deleteRecurringRule(rule.id));
    }
  }

  void _onAction(RecurringRuleItem rule, _RecurringAction action) {
    switch (action) {
      case _RecurringAction.edit:
        _openForm(rule);
      case _RecurringAction.pause:
        _run(() => _controller.updateRecurringRule(rule.id, {'is_active': false}));
      case _RecurringAction.resume:
        _run(() => _controller.updateRecurringRule(rule.id, {'is_active': true}));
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

  Widget _buildRuleCard(BuildContext context, RecurringRuleItem rule) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final category = categoryFor(_controller.categories, rule.category);
    final isIncome = rule.txType == 'income';
    final amountText = signedMoney(
      isIncome ? rule.amount : -rule.amount,
      rule.currency,
    );
    final freqText = formatRecurrence(rule.frequency, rule.interval);

    return Container(
      key: Key('recurring_row_${rule.id}'),
      margin: const EdgeInsets.only(bottom: JarvisSpacing.sectionGap),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ApiBubble(categoryIconData(category.icon), category.color),
          const SizedBox(width: JarvisSpacing.sectionGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rule.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge,
                ),
                const SizedBox(height: 2),
                Text(
                  '$freqText · ${_walletName(rule.walletId)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      amountText,
                      style: textTheme.bodyMedium?.copyWith(
                        color: isIncome
                            ? tokens.semanticSuccess
                            : tokens.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (rule.isActive && rule.nextDueDate != null)
                      Text(
                        tr('Next: ${rule.nextDueDate}', 'Berikutnya: ${rule.nextDueDate}'),
                        style: textTheme.labelSmall?.copyWith(
                          color: tokens.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    if (rule.isPaused)
                      _StatePill(
                        label: tr('Paused', 'Dijeda'),
                        icon: LucideIcons.circlePause,
                        fg: tokens.semanticWarning,
                        bg: tokens.semanticWarningSurface,
                        border: tokens.semanticWarningBorder,
                      )
                    else if (rule.isEnded)
                      _StatePill(
                        label: tr('Ended', 'Berakhir'),
                        icon: LucideIcons.calendarX,
                        fg: tokens.textSecondary,
                        bg: tokens.bgSurfaceRaised,
                        border: tokens.borderStrong,
                      ),
                  ],
                ),
              ],
            ),
          ),
          PopupMenuButton<_RecurringAction>(
            key: Key('recurring_menu_${rule.id}'),
            tooltip: tr('Recurring rule options', 'Pilihan transaksi rutin'),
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
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final rules = _rules;

    return Scaffold(
      appBar: SubPageBar(title: tr('Recurring', 'Transaksi rutin'),
        actions: [
          TextButton.icon(
            key: const Key('recurring_add_btn'),
            onPressed: _busy ? null : () => _openForm(),
            icon: const Icon(LucideIcons.plus, size: 18),
            label: Text(tr('Add', 'Tambah')),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: tokens.brandAccent,
        onRefresh: () async {
          await Future.wait([_controller.load(), _load()]);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
          children: [
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            if (_actionError != null) ...[
              ErrorText(_actionError),
              const SizedBox(height: JarvisSpacing.sectionGap),
            ],
            if (_loadError != null)
              RetryMessage(
                message: _loadError!,
                retryKey: const Key('recurring_retry'),
                onRetry: _load,
              )
            else if (_loading && rules == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (rules == null || rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  tr('No recurring rules yet.', 'Belum ada transaksi rutin.'),
                  key: const Key('recurring_empty'),
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else
              for (final rule in rules) _buildRuleCard(context, rule),
          ],
        ),
      ),
    );
  }
}

class _StatePill extends StatelessWidget {
  const _StatePill({
    required this.label,
    required this.icon,
    required this.fg,
    required this.bg,
    required this.border,
  });

  final String label;
  final IconData icon;
  final Color fg;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
          ),
        ],
      ),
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
      text: rule == null ? '' : _plainAmount(rule.amount),
    );
    _description = TextEditingController(text: rule?.description ?? '');
    _interval = TextEditingController(text: '${rule?.interval ?? 1}');
    _notes = TextEditingController(text: rule?.notes ?? '');
  }

  static String _plainAmount(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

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
      _error = tr('Rule saved, but due transactions could not be created: $runError', 'Aturan tersimpan, tetapi transaksi yang jatuh tempo belum tercatat: $runError');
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
        () => _error = tr('Enter an amount above zero, for example 350000.', 'Isi jumlah lebih dari nol, misalnya 350.000.'),
      );
      return;
    }
    if (description.isEmpty) {
      setState(() => _error = tr('Enter a description.', 'Isi keterangannya.'));
      return;
    }
    if (interval == null || interval < 1 || interval > 365) {
      setState(() => _error = tr('Enter an interval between 1 and 365.', 'Isi jarak antara 1 dan 365.'));
      return;
    }
    if (walletId == null) {
      setState(() => _error = tr('Choose a wallet.', 'Pilih dompet.'));
      return;
    }
    if (_endDate != null && _endDate!.compareTo(_startDate) < 0) {
      setState(() => _error = tr('End date must be on or after the start date.', 'Tanggal akhir tidak boleh sebelum tanggal mulai.'));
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
          ? tr('Too many past dates would be created. Choose a more recent start date.', 'Terlalu banyak tanggal lampau yang akan dicatat. Pilih tanggal mulai yang lebih baru.')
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
    final tokens = context.jarvis;
    final isNew = widget.rule == null;
    final selectedWallet = _walletId ?? _defaultWalletId;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => SheetBody(
        title: isNew ? tr('New recurring rule', 'Transaksi rutin baru') : tr('Edit recurring rule', 'Ubah transaksi rutin'),
        children: [
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final entry in _txTypes.entries)
                OptionChip(
                  key: Key('recurring_form_type_${entry.key}'),
                  label: entry.value,
                  selected: _txType == entry.key,
                  onSelected: () => setState(() {
                    _txType = entry.key;
                    if (!_selectableCategories.any(
                      (c) => c.key == _categoryKey,
                    )) {
                      _categoryKey = null;
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('recurring_form_amount'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('Amount', 'Jumlah')),
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('recurring_form_description'),
            controller: _description,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Description', 'Keterangan')),
          ),
          FieldLabel(tr('Wallet', 'Dompet')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final wallet in _selectableWallets)
                OptionChip(
                  key: Key('recurring_form_wallet_${wallet.id}'),
                  label: wallet.name,
                  icon: walletIconData(wallet.icon),
                  iconColor: apiColor(wallet.color, tokens.brandAccent),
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
                  iconColor: apiColor(category.color, tokens.textSecondary),
                  selected: (_categoryKey ?? 'other') == category.key,
                  onSelected: () =>
                      setState(() => _categoryKey = category.key),
                ),
            ],
          ),
          FieldLabel(tr('Frequency', 'Seberapa sering')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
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
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('recurring_form_interval'),
            controller: _interval,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              labelText: tr('Repeat every', 'Ulangi setiap'),
              hintText: '1',
            ),
          ),
          FieldLabel(tr('Dates', 'Tanggal')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            runSpacing: JarvisSpacing.buttonGap,
            children: [
              OutlinedButton.icon(
                key: const Key('recurring_form_start_date'),
                onPressed: _saving ? null : _pickStartDate,
                icon: const Icon(LucideIcons.calendar, size: 18),
                label: Text(tr('Start: $_startDate', 'Mulai: $_startDate')),
              ),
              OutlinedButton.icon(
                key: const Key('recurring_form_end_date'),
                onPressed: _saving ? null : _pickEndDate,
                icon: const Icon(LucideIcons.calendar, size: 18),
                label: Text(
                  _endDate == null ? tr('End: None', 'Berakhir: tidak ada') : tr('End: $_endDate', 'Berakhir: $_endDate'),
                ),
              ),
              if (_endDate != null)
                TextButton.icon(
                  key: const Key('recurring_form_clear_end_date'),
                  onPressed: _saving
                      ? null
                      : () => setState(() => _endDate = null),
                  icon: const Icon(LucideIcons.x, size: 18),
                  label: Text(tr('Remove end date', 'Hapus tanggal akhir')),
                ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('recurring_form_notes'),
            controller: _notes,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: tr('Notes (optional)', 'Catatan (boleh kosong)')),
          ),
          ErrorText(_error),
          const SizedBox(height: JarvisSpacing.sectionGap),
          FilledButton(
            key: const Key('recurring_form_save'),
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? tr('Saving…', 'Menyimpan…')
                  : _pendingRunDue
                  ? tr('Retry due transactions', 'Catat ulang yang jatuh tempo')
                  : tr('Save', 'Simpan'),
            ),
          ),
        ],
      ),
    );
  }
}
