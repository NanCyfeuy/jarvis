import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../core/utils/currency_formatter.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

enum _GoalAction { edit, pause, resume, delete }

const _statusOrder = <String>['active', 'paused', 'completed'];

bool _isOverdue(FinanceGoalItem goal) {
  final date = goal.targetDate;
  if (date == null || goal.status == 'completed') {
    return false;
  }
  return DateUtils.dateOnly(
    date.toLocal(),
  ).isBefore(DateUtils.dateOnly(DateTime.now()));
}

/// Shows the message on the screen below when the sheet can no longer do so.
bool _sheetIsGone(BuildContext context) =>
    !context.mounted || !(ModalRoute.of(context)?.isCurrent ?? false);

/// Savings goals with progress, money movements, and CRUD.
class GoalsScreen extends StatefulWidget {
  const GoalsScreen({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<GoalsScreen> createState() => _GoalsScreenState();
}

class _GoalsScreenState extends State<GoalsScreen> {
  List<FinanceGoalItem>? _goals;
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
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    List<FinanceGoalItem>? goals;
    String? failure;
    try {
      final decoded = await _controller.read('/goals', const {});
      if (decoded is Map<String, dynamic> && decoded['items'] is List) {
        goals = [
          for (final item in decoded['items'] as List)
            if (item is Map<String, dynamic>) FinanceGoalItem.fromJson(item),
        ];
      } else {
        failure = tr('Unexpected response from the server', 'Jawaban server tidak bisa dibaca');
      }
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = e.toString();
    }
    if (!mounted || generation != _generation) {
      return;
    }
    setState(() {
      _goals = goals ?? _goals;
      _loadError = failure;
      _loading = false;
    });
  }

  void _openForm([FinanceGoalItem? goal]) {
    showFinanceSheet<void>(
      context,
      (_) => GoalFormSheet(controller: _controller, goal: goal),
    );
  }

  void _openMoney(FinanceGoalItem goal) {
    showFinanceSheet<void>(
      context,
      (_) => GoalMoneySheet(controller: _controller, goal: goal),
    );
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

  Future<void> _delete(FinanceGoalItem goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.jarvis.bgSurface,
        title: Text(tr('Delete savings goal', 'Hapus target tabungan')),
        content: Text(tr('Delete the savings goal "${goal.name}"?', 'Hapus target tabungan "${goal.name}"?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: const Key('goal_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    await _run(() => _controller.deleteSavingsGoal(goal.id));
  }

  void _onAction(FinanceGoalItem goal, _GoalAction action) {
    switch (action) {
      case _GoalAction.edit:
        _openForm(goal);
      case _GoalAction.pause:
        _run(
          () => _controller.updateSavingsGoal(goal.id, {'status': 'paused'}),
        );
      case _GoalAction.resume:
        _run(
          () => _controller.updateSavingsGoal(goal.id, {'status': 'active'}),
        );
      case _GoalAction.delete:
        _delete(goal);
    }
  }

  PopupMenuItem<_GoalAction> _menuItem(
    FinanceGoalItem goal,
    _GoalAction action,
    String label,
  ) => PopupMenuItem<_GoalAction>(
    key: Key('goal_${action.name}_${goal.id}'),
    value: action,
    child: Text(label),
  );

  Widget _buildGoalCard(BuildContext context, FinanceGoalItem goal) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final percent = goal.percentSaved;
    final remaining = goal.targetAmount - goal.currentAmount;
    final isCompleted = goal.status == 'completed';
    final date = goal.targetDate;
    final secondary = textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final badges = <Widget>[
      if (isCompleted)
        _StateBadge(
          label: tr('Completed', 'Tercapai'),
          icon: LucideIcons.circleCheck,
          color: tokens.semanticSuccess,
        ),
      if (goal.status == 'paused')
        _StateBadge(
          label: tr('Paused', 'Dijeda'),
          icon: LucideIcons.circlePause,
          color: tokens.textSecondary,
        ),
      if (_isOverdue(goal))
        _StateBadge(
          label: tr('Overdue', 'Lewat tanggal'),
          icon: LucideIcons.triangleAlert,
          color: tokens.semanticWarning,
        ),
    ];

    return Container(
      key: Key('goal_row_${goal.id}'),
      margin: const EdgeInsets.only(bottom: JarvisSpacing.sectionGap),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  goal.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge,
                ),
              ),
              const SizedBox(width: JarvisSpacing.buttonGap),
              Text(
                '$percent%',
                style: textTheme.labelMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              PopupMenuButton<_GoalAction>(
                key: Key('goal_menu_${goal.id}'),
                tooltip: tr('Goal options', 'Pilihan target'),
                enabled: !_busy,
                onSelected: (action) => _onAction(goal, action),
                itemBuilder: (_) => [
                  _menuItem(goal, _GoalAction.edit, tr('Edit', 'Ubah')),
                  if (goal.status == 'active')
                    _menuItem(goal, _GoalAction.pause, tr('Pause', 'Jeda')),
                  if (goal.status == 'paused')
                    _menuItem(goal, _GoalAction.resume, tr('Resume', 'Lanjutkan')),
                  _menuItem(goal, _GoalAction.delete, tr('Delete', 'Hapus')),
                ],
              ),
            ],
          ),
          if (badges.isNotEmpty) ...[
            Wrap(
              spacing: JarvisSpacing.buttonGap,
              runSpacing: 4,
              children: badges,
            ),
            const SizedBox(height: JarvisSpacing.buttonGap),
          ],
          Text(
            tr('${formatMoney(goal.currentAmount, goal.currency)} of ${formatMoney(goal.targetAmount, goal.currency)}', '${formatMoney(goal.currentAmount, goal.currency)} dari ${formatMoney(goal.targetAmount, goal.currency)}'),
            style: textTheme.bodyMedium?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            remaining > 0
                ? tr('${formatMoney(remaining, goal.currency)} remaining', 'Kurang ${formatMoney(remaining, goal.currency)}')
                : tr('Target reached', 'Target tercapai'),
            style: secondary,
          ),
          if (date != null) ...[
            const SizedBox(height: 4),
            Text(
              tr('Target date: ${MaterialLocalizations.of(context).formatShortDate(date.toLocal())}', 'Tanggal target: ${MaterialLocalizations.of(context).formatShortDate(date.toLocal())}'),
              style: secondary,
            ),
          ],
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(JarvisRadii.pill),
            child: LinearProgressIndicator(
              value: percent / 100,
              minHeight: 6,
              backgroundColor: tokens.bgSurfaceRaised,
              valueColor: AlwaysStoppedAnimation<Color>(
                isCompleted ? tokens.semanticSuccess : tokens.brandAccent,
              ),
            ),
          ),
          const SizedBox(height: JarvisSpacing.buttonGap),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: OutlinedButton.icon(
              key: Key('goal_money_${goal.id}'),
              onPressed: _busy ? null : () => _openMoney(goal),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              icon: const Icon(LucideIcons.piggyBank, size: 18),
              label: Text(tr('Add or withdraw', 'Tambah atau ambil')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final goals = _goals;
    final ordered = <FinanceGoalItem>[
      for (final status in _statusOrder)
        ...?goals?.where((goal) => goal.status == status),
    ];

    return Scaffold(
      appBar: SubPageBar(title: tr('Savings goals', 'Target tabungan'),
        actions: [
          TextButton.icon(
            key: const Key('goals_add_btn'),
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
                retryKey: const Key('goals_retry'),
                onRetry: _load,
              )
            else if (_loading && goals == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (ordered.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  tr('No savings goals yet.', 'Belum ada target tabungan.'),
                  key: const Key('goals_empty'),
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else
              for (final goal in ordered) _buildGoalCard(context, goal),
          ],
        ),
      ),
    );
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

/// Creates or edits a savings goal. An edit sends only the changed fields.
class GoalFormSheet extends StatefulWidget {
  const GoalFormSheet({super.key, required this.controller, this.goal});

  final FinanceController controller;
  final FinanceGoalItem? goal;

  @override
  State<GoalFormSheet> createState() => _GoalFormSheetState();
}

class _GoalFormSheetState extends State<GoalFormSheet> {
  late final TextEditingController _name;
  late final TextEditingController _target;
  final TextEditingController _current = TextEditingController();
  DateTime? _originalDate;
  DateTime? _date;
  String? _currency;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final goal = widget.goal;
    _name = TextEditingController(text: goal?.name ?? '');
    _target = TextEditingController(
      text: goal == null ? '' : formatMoney(goal.targetAmount, ''),
    );
    final date = goal?.targetDate;
    _originalDate = date == null ? null : DateUtils.dateOnly(date.toLocal());
    _date = _originalDate;
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _current.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final initial = _date ?? DateUtils.dateOnly(DateTime.now());
    final first = DateTime(2000);
    final last = DateTime(2100);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: initial.isBefore(first) ? initial : first,
      lastDate: initial.isAfter(last) ? initial : last,
    );
    if (picked != null && mounted) {
      setState(() => _date = picked);
    }
  }

  /// Local noon keeps the calendar day the same after the change to UTC.
  String? _dateValue() {
    final date = _date;
    return date == null
        ? null
        : DateTime(
            date.year,
            date.month,
            date.day,
            12,
          ).toUtc().toIso8601String();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final goal = widget.goal;
    final name = _name.text.trim();
    final target = parseAmount(_target.text);
    final current = _current.text.trim().isEmpty
        ? 0.0
        : parseAmount(_current.text);
    String? invalid;
    if (name.isEmpty) {
      invalid = tr('Enter a name for the goal.', 'Isi nama target.');
    } else if (target == null || target <= 0) {
      invalid =
          tr('Enter a target amount above zero, for example 500000 or 250.50.', 'Isi target lebih dari nol, misalnya 500.000.');
    } else if (current == null || current < 0) {
      invalid = tr('Enter the amount saved so far as zero or more.', 'Isi jumlah yang sudah terkumpul, nol atau lebih.');
    } else if (goal == null && widget.controller.wallets.isEmpty) {
      invalid = tr('Wallets are not loaded yet. Try again in a moment.', 'Dompet belum dimuat. Coba sebentar lagi.');
    }
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }

    final Map<String, dynamic> body;
    if (goal == null) {
      body = {
        'name': name,
        'target_amount': target,
        'current_amount': current,
        'currency': _currency ?? widget.controller.defaultCurrency,
        if (_date != null) 'target_date': _dateValue(),
      };
    } else {
      body = {
        if (name != goal.name.trim()) 'name': name,
        if (target != goal.targetAmount) 'target_amount': target,
        if (_date != _originalDate) 'target_date': _dateValue(),
      };
      if (body.isEmpty) {
        Navigator.of(context).pop();
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = goal == null
        ? await widget.controller.createSavingsGoal(body)
        : await widget.controller.updateSavingsGoal(goal.id, body);
    if (!mounted || _sheetIsGone(context)) {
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

  List<String> get _currencies => <String>{
    widget.controller.defaultCurrency,
    for (final wallet in widget.controller.activeWallets) wallet.currency,
  }.toList();

  @override
  Widget build(BuildContext context) {
    final isNew = widget.goal == null;
    final date = _date;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final currencies = _currencies;
        final currency =
            widget.goal?.currency ??
            _currency ??
            widget.controller.defaultCurrency;
        return SheetBody(
          title: isNew ? tr('New savings goal', 'Target tabungan baru') : tr('Edit savings goal', 'Ubah target tabungan'),
          children: [
            TextField(
              key: const Key('goal_form_name'),
              controller: _name,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: tr('Name', 'Nama')),
            ),
            const SizedBox(height: JarvisSpacing.sectionGap),
            TextField(
              key: const Key('goal_form_target'),
              controller: _target,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr('Target amount ($currency)', 'Jumlah target ($currency)'),
                hintText: '500000',
              ),
            ),
            if (isNew) ...[
              const SizedBox(height: JarvisSpacing.sectionGap),
              TextField(
                key: const Key('goal_form_current'),
                controller: _current,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: tr('Saved so far ($currency)', 'Sudah terkumpul ($currency)'),
                  hintText: '0',
                ),
              ),
              if (currencies.length > 1) ...[
                FieldLabel(tr('Currency', 'Mata uang')),
                Wrap(
                  spacing: JarvisSpacing.buttonGap,
                  children: [
                    for (final code in currencies)
                      OptionChip(
                        key: Key('goal_form_currency_$code'),
                        label: code,
                        icon: code == currency ? LucideIcons.check : null,
                        selected: code == currency,
                        onSelected: () => setState(() => _currency = code),
                      ),
                  ],
                ),
              ],
            ],
            FieldLabel(tr('Target date (optional)', 'Tanggal target (boleh kosong)')),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('goal_form_date'),
                    onPressed: _saving ? null : _pickDate,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(LucideIcons.calendar, size: 18),
                    label: Text(
                      date == null
                          ? tr('Choose a date', 'Pilih tanggal')
                          : MaterialLocalizations.of(
                              context,
                            ).formatShortDate(date),
                    ),
                  ),
                ),
                if (date != null)
                  IconButton(
                    key: const Key('goal_form_date_clear'),
                    tooltip: tr('Clear target date', 'Hapus tanggal target'),
                    onPressed: _saving
                        ? null
                        : () => setState(() => _date = null),
                    icon: const Icon(LucideIcons.x),
                  ),
              ],
            ),
            ErrorText(_error),
            const SizedBox(height: JarvisSpacing.sectionGap),
            FilledButton(
              key: const Key('goal_form_save'),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? tr('Saving…', 'Menyimpan…') : tr('Save', 'Simpan')),
            ),
          ],
        );
      },
    );
  }
}

/// Adds money to a goal or withdraws it.
class GoalMoneySheet extends StatefulWidget {
  const GoalMoneySheet({
    super.key,
    required this.controller,
    required this.goal,
  });

  final FinanceController controller;
  final FinanceGoalItem goal;

  @override
  State<GoalMoneySheet> createState() => _GoalMoneySheetState();
}

class _GoalMoneySheetState extends State<GoalMoneySheet> {
  final TextEditingController _amount = TextEditingController();
  bool _withdraw = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final goal = widget.goal;
    final amount = parseAmount(_amount.text);
    if (amount == null || amount <= 0) {
      setState(
        () => _error =
            tr('Enter an amount above zero, for example 500000 or 250.50.', 'Isi jumlah lebih dari nol, misalnya 500.000.'),
      );
      return;
    }
    if (_withdraw &&
        (amount * 100).round() > (goal.currentAmount * 100).round()) {
      setState(
        () => _error =
            tr('You can withdraw at most ${formatMoney(goal.currentAmount, goal.currency)}.', 'Paling banyak ${formatMoney(goal.currentAmount, goal.currency)} yang bisa diambil.'),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await widget.controller.updateSavingsGoal(goal.id, {
      'add_amount': _withdraw ? -amount : amount,
    });
    if (!mounted || _sheetIsGone(context)) {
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

  Widget _modeChip(String id, String label, IconData icon, bool withdraw) {
    final selected = _withdraw == withdraw;
    return OptionChip(
      key: Key('goal_money_$id'),
      label: label,
      icon: selected ? LucideIcons.check : icon,
      selected: selected,
      onSelected: () => setState(() {
        _withdraw = withdraw;
        _error = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final goal = widget.goal;
    final secondary = textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );
    return SheetBody(
      title: goal.name,
      children: [
        Text(
          tr('Saved: ${formatMoney(goal.currentAmount, goal.currency)}', 'Terkumpul: ${formatMoney(goal.currentAmount, goal.currency)}'),
          style: secondary,
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            _modeChip('deposit', tr('Add', 'Tambah'), LucideIcons.plus, false),
            _modeChip('withdraw', tr('Withdraw', 'Ambil'), LucideIcons.minus, true),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        TextField(
          key: const Key('goal_money_amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: tr('Amount (${goal.currency})', 'Jumlah (${goal.currency})'),
            hintText: '500000',
          ),
        ),
        const SizedBox(height: JarvisSpacing.buttonGap),
        Text(
          tr('This only updates the goal. Wallet balances do not change.', 'Ini hanya mengubah target. Saldo dompet tidak berubah.'),
          style: secondary,
        ),
        ErrorText(_error),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('goal_money_save'),
          onPressed: _saving ? null : _save,
          child: Text(
            _saving
                ? tr('Saving…', 'Menyimpan…')
                : _withdraw
                ? tr('Withdraw money', 'Ambil uang')
                : tr('Add money', 'Tambah uang'),
          ),
        ),
      ],
    );
  }
}
