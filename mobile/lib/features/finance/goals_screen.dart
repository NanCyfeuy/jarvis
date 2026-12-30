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
        failure = tr(
          'Unexpected response from the server',
          'Jawaban server tidak bisa dibaca',
        );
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
    final confirmed = await confirmDelete(
      context,
      title: tr('Delete savings goal', 'Hapus target tabungan'),
      message: tr(
        'Delete the savings goal "${goal.name}"?',
        'Hapus target tabungan "${goal.name}"?',
      ),
      confirmKey: const Key('goal_delete_confirm'),
    );
    if (!confirmed || !mounted) {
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
    final isPaused = goal.status == 'paused';
    final date = goal.targetDate?.toLocal();
    final day = date == null
        ? null
        : MaterialLocalizations.of(context).formatShortDate(date);
    final small = textTheme.bodySmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final saved = formatMoney(goal.currentAmount, goal.currency);
    final target = formatMoney(goal.targetAmount, goal.currency);
    final left = formatMoney(remaining, goal.currency);
    return Padding(
      key: Key('goal_row_${goal.id}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: AppCard(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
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
                        style: textTheme.titleSmall,
                      ),
                    ),
                    PopupMenuButton<_GoalAction>(
                      key: Key('goal_menu_${goal.id}'),
                      tooltip: tr('Goal options', 'Pilihan target'),
                      icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
                      enabled: !_busy,
                      onSelected: (action) => _onAction(goal, action),
                      itemBuilder: (_) => [
                        _menuItem(goal, _GoalAction.edit, tr('Edit', 'Ubah')),
                        if (goal.status == 'active')
                          _menuItem(
                            goal,
                            _GoalAction.pause,
                            tr('Pause', 'Jeda'),
                          ),
                        if (isPaused)
                          _menuItem(
                            goal,
                            _GoalAction.resume,
                            tr('Resume', 'Lanjutkan'),
                          ),
                        _menuItem(
                          goal,
                          _GoalAction.delete,
                          tr('Delete', 'Hapus'),
                        ),
                      ],
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text.rich(
                        TextSpan(
                          text: saved,
                          children: [
                            TextSpan(
                              text: tr(' of $target', ' dari $target'),
                              style: small,
                            ),
                          ],
                        ),
                        style: textTheme.titleLarge?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 10),
                      QuietBar(
                        part: percent / 100,
                        height: 8,
                        color: isCompleted
                            ? tokens.semanticSuccess
                            : isPaused
                            ? tokens.borderStrong
                            : null,
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 2,
                        children: [
                          Text('$percent%', style: small),
                          Text(
                            remaining > 0
                                ? tr('$left remaining', 'Kurang $left')
                                : tr('Target reached', 'Target tercapai'),
                            style: small,
                          ),
                        ],
                      ),
                      if (day != null)
                        Text(
                          tr('Target date: $day', 'Tanggal target: $day'),
                          style: small,
                        ),
                      if (isCompleted)
                        _StateBadge(
                          label: tr('Completed', 'Tercapai'),
                          icon: LucideIcons.circleCheck,
                          color: tokens.semanticSuccess,
                        ),
                      if (isPaused)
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
                    ],
                  ),
                ),
              ],
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: TextButton(
                key: Key('goal_money_${goal.id}'),
                onPressed: _busy ? null : () => _openMoney(goal),
                child: Text(tr('Add or withdraw', 'Tambah atau ambil')),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final goals = _goals;
    final ordered = <FinanceGoalItem>[
      for (final status in _statusOrder)
        ...?goals?.where((goal) => goal.status == status),
    ];
    return FinanceListPage(
      title: tr('Savings goals', 'Target tabungan'),
      id: 'goals',
      addLabel: tr('Add savings goal', 'Tambah target tabungan'),
      onAdd: _openForm,
      onRefresh: () => Future.wait([_controller.load(), _load()]),
      isBusy: _busy,
      actionError: _actionError,
      loadError: _loadError,
      onRetry: _load,
      isLoading: _loading && goals == null,
      emptyText: ordered.isEmpty
          ? tr(
              'No savings goals yet. Add something that you save for, and see how far you are.',
              'Belum ada target tabungan. Tambahkan sesuatu yang sedang Anda tabung untuk melihat kemajuannya.',
            )
          : null,
      children: [for (final goal in ordered) _buildGoalCard(context, goal)],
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
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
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
      invalid = tr(
        'Enter a target amount above zero, for example 500000 or 250.50.',
        'Isi target lebih dari nol, misalnya 500.000.',
      );
    } else if (current == null || current < 0) {
      invalid = tr(
        'Enter the amount saved so far as zero or more.',
        'Isi jumlah yang sudah terkumpul, nol atau lebih.',
      );
    } else if (goal == null && widget.controller.wallets.isEmpty) {
      invalid = tr(
        'Wallets are not loaded yet. Try again in a moment.',
        'Dompet belum dimuat. Coba sebentar lagi.',
      );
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
          title: isNew
              ? tr('New savings goal', 'Target tabungan baru')
              : tr('Edit savings goal', 'Ubah target tabungan'),
          error: _error,
          button: SaveButton(
            key: const Key('goal_form_save'),
            isSaving: _saving,
            onPressed: _save,
          ),
          children: [
            AmountInput(
              fieldKey: const Key('goal_form_target'),
              controller: _target,
              currency: currency,
              label: tr('Target amount', 'Jumlah target'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('goal_form_name'),
              controller: _name,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: sheetInput(context, tr('Name', 'Nama')),
            ),
            if (isNew) ...[
              const SizedBox(height: 12),
              TextField(
                key: const Key('goal_form_current'),
                controller: _current,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [AmountFormatter(currency)],
                decoration: sheetInput(
                  context,
                  tr('Saved so far ($currency)', 'Terkumpul ($currency)'),
                  hint: '0',
                ),
              ),
              if (currencies.length > 1) ...[
                FieldLabel(tr('Currency', 'Mata uang')),
                ChipLine(
                  children: [
                    for (final code in currencies)
                      OptionChip(
                        key: Key('goal_form_currency_$code'),
                        label: code,
                        selected: code == currency,
                        onSelected: () => setState(() => _currency = code),
                      ),
                  ],
                ),
              ],
            ],
            FieldLabel(
              tr('Target date (optional)', 'Tanggal target (boleh kosong)'),
            ),
            const SizedBox(height: 4),
            TargetDateField(
              keyName: 'goal_form_date',
              date: date,
              onChanged: _saving
                  ? null
                  : (date) => setState(() => _date = date),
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
        () => _error = tr(
          'Enter an amount above zero, for example 500000 or 250.50.',
          'Isi jumlah lebih dari nol, misalnya 500.000.',
        ),
      );
      return;
    }
    if (_withdraw &&
        (amount * 100).round() > (goal.currentAmount * 100).round()) {
      setState(
        () => _error = tr(
          'You can withdraw at most ${formatMoney(goal.currentAmount, goal.currency)}.',
          'Paling banyak ${formatMoney(goal.currentAmount, goal.currency)} yang bisa diambil.',
        ),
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

  @override
  Widget build(BuildContext context) {
    final goal = widget.goal;
    final small = Theme.of(context).textTheme.bodySmall;
    final saved = formatMoney(goal.currentAmount, goal.currency);
    return SheetBody(
      title: goal.name,
      error: _error,
      button: SaveButton(
        key: const Key('goal_money_save'),
        isSaving: _saving,
        label: _withdraw
            ? tr('Withdraw money', 'Ambil uang')
            : tr('Add money', 'Tambah uang'),
        onPressed: _save,
      ),
      children: [
        Text(tr('Saved: $saved', 'Terkumpul: $saved'), style: small),
        const SizedBox(height: 12),
        SegmentBar(
          segments: [
            (key: const Key('goal_money_deposit'), label: tr('Add', 'Tambah')),
            (
              key: const Key('goal_money_withdraw'),
              label: tr('Withdraw', 'Ambil'),
            ),
          ],
          selected: _withdraw ? 1 : 0,
          onSelect: (index) => setState(() {
            _withdraw = index == 1;
            _error = null;
          }),
        ),
        const SizedBox(height: 8),
        AmountInput(
          fieldKey: const Key('goal_money_amount'),
          controller: _amount,
          currency: goal.currency,
          autofocus: true,
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            'This only updates the goal. Wallet balances do not change.',
            'Ini hanya mengubah target. Saldo dompet tidak berubah.',
          ),
          style: small,
        ),
      ],
    );
  }
}
