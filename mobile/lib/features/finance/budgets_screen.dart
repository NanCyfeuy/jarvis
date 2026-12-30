import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../core/utils/currency_formatter.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

enum _BudgetAction { edit, delete }

/// Current-month budgets with spent progress, overall budget, and CRUD.
class BudgetsScreen extends StatefulWidget {
  const BudgetsScreen({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<BudgetsScreen> createState() => _BudgetsScreenState();
}

class _BudgetsScreenState extends State<BudgetsScreen> {
  FinanceSummaryItem? _summary;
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
      final decoded = await _controller.read('/summary', const {});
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
      setState(() {
        _summary = FinanceSummaryItem.fromJson(decoded);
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

  String _categoryName(String key) {
    if (key == 'overall') {
      return tr('Overall', 'Semua pengeluaran');
    }
    return categoryFor(_controller.categories, key).name;
  }

  void _openForm([FinanceBudgetStatusItem? budget]) {
    showFinanceSheet<void>(
      context,
      (_) => BudgetFormSheet(controller: _controller, budget: budget),
    );
  }

  Future<void> _delete(FinanceBudgetStatusItem budget) async {
    final name = budget.label(_categoryName(budget.category));
    final confirmed = await confirmDelete(
      context,
      title: tr('Delete budget', 'Hapus anggaran'),
      message: tr(
        'Delete the monthly budget for "$name"?',
        'Hapus anggaran bulanan "$name"?',
      ),
      confirmKey: const Key('budget_delete_confirm'),
    );
    if (!confirmed || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _actionError = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await _controller.deleteBudget(budget.id);
    if (mounted) {
      setState(() {
        _busy = false;
        _actionError = error;
      });
    } else if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
  }

  void _onAction(FinanceBudgetStatusItem budget, _BudgetAction action) {
    switch (action) {
      case _BudgetAction.edit:
        _openForm(budget);
      case _BudgetAction.delete:
        _delete(budget);
    }
  }

  Widget _buildRow(BuildContext context, FinanceBudgetStatusItem budget) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final category = budget.category == 'overall'
        ? null
        : categoryFor(_controller.categories, budget.category);
    final currency = budget.currency.isNotEmpty
        ? budget.currency
        : _controller.defaultCurrency;
    final spent = formatMoney(budget.spent, currency);
    final limit = formatMoney(budget.monthlyLimit, currency);
    final difference = formatMoney(
      (budget.monthlyLimit - budget.spent).abs(),
      currency,
    );
    final value = textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return MeterRow(
      key: Key('budget_row_${budget.rowKey}'),
      onTap: _busy ? null : () => _openForm(budget),
      leading: category == null
          ? const IconBubble(LucideIcons.wallet, JarvisHue.grey)
          : ApiBubble(categoryIconData(category.icon), category.color),
      title: budget.label(_categoryName(budget.category)),
      value: budget.isOverBudget
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.triangleAlert,
                  size: 16,
                  color: tokens.semanticDanger,
                ),
                const SizedBox(width: 6),
                Text(
                  tr('Over budget $difference', 'Lewat $difference'),
                  style: value?.copyWith(color: tokens.semanticDanger),
                ),
              ],
            )
          : Text(tr('$difference left', 'Sisa $difference'), style: value),
      bar: BudgetBar(budget: budget),
      detail: tr('$spent of $limit', '$spent dari $limit'),
      detailEnd: '${budget.percentUsed.round()}%',
      trailing: PopupMenuButton<_BudgetAction>(
        key: Key('budget_menu_${budget.id}'),
        tooltip: tr('Budget options', 'Pilihan anggaran'),
        icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
        enabled: !_busy,
        onSelected: (action) => _onAction(budget, action),
        itemBuilder: (_) => [
          PopupMenuItem<_BudgetAction>(
            key: Key('budget_edit_${budget.id}'),
            value: _BudgetAction.edit,
            child: Text(tr('Edit', 'Ubah')),
          ),
          PopupMenuItem<_BudgetAction>(
            key: Key('budget_delete_${budget.id}'),
            value: _BudgetAction.delete,
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
  }

  /// What can still be spent this month.
  Widget _buildLead(BuildContext context, double? left, String currency) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            left == null
                ? tr('Current month · $currency', 'Bulan ini · $currency')
                : left < 0
                ? tr(
                    'Spent above the limit this month',
                    'Lebih dari batas bulan ini',
                  )
                : tr('Left to spend this month', 'Sisa bulan ini'),
            style: textTheme.bodySmall,
          ),
          if (left != null) ...[
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatMoney(left.abs(), currency),
                style: textTheme.displaySmall?.copyWith(
                  color: left < 0 ? context.jarvis.semanticDanger : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final budgets = summary?.budgets ?? const <FinanceBudgetStatusItem>[];
    final currency = _controller.defaultCurrency;
    return FinanceListPage(
      title: tr('Budgets', 'Anggaran'),
      id: 'budgets',
      addLabel: tr('Add budget', 'Tambah anggaran'),
      onAdd: _openForm,
      onRefresh: () => Future.wait([_controller.load(), _load()]),
      isBusy: _busy,
      actionError: _actionError,
      loadError: _loadError,
      onRetry: _load,
      isLoading: _loading && summary == null,
      emptyText: budgets.isEmpty
          ? tr(
              'No monthly budgets set yet. Set how much you want to spend in a month, in all or for one category.',
              'Belum ada anggaran bulanan. Tentukan berapa yang ingin Anda belanjakan dalam sebulan, untuk semua atau satu kategori.',
            )
          : null,
      children: [
        _buildLead(context, budgetLeft(budgets, currency), currency),
        for (final budget in budgets) _buildRow(context, budget),
      ],
    );
  }
}

/// Creates or edits a monthly budget. Category is always picked from the list.
class BudgetFormSheet extends StatefulWidget {
  const BudgetFormSheet({super.key, required this.controller, this.budget});

  final FinanceController controller;
  final FinanceBudgetStatusItem? budget;

  @override
  State<BudgetFormSheet> createState() => _BudgetFormSheetState();
}

class _BudgetFormSheetState extends State<BudgetFormSheet> {
  late final TextEditingController _limit;
  late String _categoryKey;
  String? _walletId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final budget = widget.budget;
    _categoryKey = budget?.category ?? 'overall';
    _walletId = budget?.walletId;
    _limit = TextEditingController(
      text: budget == null ? '' : amountText(budget.monthlyLimit),
    );
  }

  @override
  void dispose() {
    _limit.dispose();
    super.dispose();
  }

  List<FinanceCategoryItem> get _selectableCategories {
    final all = widget.controller.categories;
    final list = <FinanceCategoryItem>[
      for (final c in all)
        if (c.appliesTo('expense')) c,
    ];
    if (_categoryKey != 'overall' && !list.any((c) => c.key == _categoryKey)) {
      list.add(categoryFor(all, _categoryKey, kind: 'expense'));
    }
    return list;
  }

  String get _currency =>
      widget.controller.walletById(_walletId)?.currency ??
      widget.controller.defaultCurrency;

  Future<String?> _send(double limit) async {
    final controller = widget.controller;
    final error = await controller.upsertBudget(
      category: _categoryKey,
      monthlyLimit: limit,
      currency: _currency,
      walletId: _walletId,
    );
    final old = widget.budget;
    final isMoved =
        old != null &&
        (old.category != _categoryKey || old.walletId != _walletId);
    // The server finds a budget by its category and wallet.
    return error == null && isMoved ? controller.deleteBudget(old.id) : error;
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final amount = parseAmount(_limit.text);
    if (amount == null || amount <= 0) {
      setState(
        () => _error = tr(
          'Enter a monthly limit above zero, for example 500000 or 250.50.',
          'Isi batas per bulan lebih dari nol, misalnya 500.000.',
        ),
      );
      return;
    }
    if (widget.controller.wallets.isEmpty) {
      setState(
        () => _error = tr(
          'Wallets are not loaded yet. Try again in a moment.',
          'Dompet belum dimuat. Coba sebentar lagi.',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await _send(amount);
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
    final isNew = widget.budget == null;
    final currency = _currency;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => SheetBody(
        title: isNew
            ? tr('New budget', 'Anggaran baru')
            : tr('Edit budget', 'Ubah anggaran'),
        error: _error,
        button: SaveButton(
          key: const Key('budget_form_save'),
          isSaving: _saving,
          onPressed: _save,
        ),
        children: [
          AmountInput(
            fieldKey: const Key('budget_form_limit'),
            controller: _limit,
            currency: currency,
            label: tr('Monthly limit', 'Batas per bulan'),
          ),
          FieldLabel(tr('Wallet', 'Dompet')),
          ChipLine(
            children: [
              OptionChip(
                key: const Key('budget_form_wallet_all'),
                label: tr('All wallets', 'Semua dompet'),
                selected: _walletId == null,
                onSelected: () => setState(() => _walletId = null),
              ),
              for (final wallet in widget.controller.activeWallets)
                OptionChip(
                  key: Key('budget_form_wallet_${wallet.id}'),
                  label: wallet.name,
                  icon: walletIconData(wallet.icon),
                  iconColor: apiInk(context, wallet.color),
                  selected: _walletId == wallet.id,
                  onSelected: () => setState(() => _walletId = wallet.id),
                ),
            ],
          ),
          FieldLabel(tr('Category', 'Kategori')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              OptionChip(
                key: const Key('budget_form_category_overall'),
                label: tr('Overall', 'Semua pengeluaran'),
                selected: _categoryKey == 'overall',
                onSelected: () => setState(() => _categoryKey = 'overall'),
              ),
              for (final category in _selectableCategories)
                OptionChip(
                  key: Key('budget_form_category_${category.key}'),
                  label: category.name,
                  icon: categoryIconData(category.icon),
                  iconColor: apiInk(context, category.color),
                  selected: _categoryKey == category.key,
                  onSelected: () => setState(() => _categoryKey = category.key),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
