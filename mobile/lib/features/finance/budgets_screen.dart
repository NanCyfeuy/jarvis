import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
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
          _loadError = 'Unexpected response from the server';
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
      return 'Overall';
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
    final name = _categoryName(budget.category);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.jarvis.bgSurface,
        title: const Text('Delete budget'),
        content: Text('Delete the monthly budget for "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('budget_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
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

  Widget _buildBudgetCard(BuildContext context, FinanceBudgetStatusItem budget) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isOverall = budget.category == 'overall';
    final category = isOverall
        ? null
        : categoryFor(_controller.categories, budget.category);
    final name = isOverall ? 'Overall' : category!.name;
    final icon = isOverall
        ? Icons.account_balance_wallet_outlined
        : categoryIconData(category!.icon);
    final iconBg = isOverall
        ? tokens.brandAccentContainer
        : apiColor(category!.color, tokens.bgSurfaceRaised);
    final iconFg = isOverall
        ? tokens.brandOnAccentContainer
        : onApiColor(iconBg);
    final currency = budget.currency.isNotEmpty
        ? budget.currency
        : _controller.defaultCurrency;
    final isWarning = !budget.isOverBudget && budget.percentUsed >= 80;
    final barColor = budget.isOverBudget
        ? tokens.semanticDanger
        : isWarning
        ? tokens.semanticWarning
        : tokens.brandAccent;
    final progress = (budget.percentUsed / 100.0).clamp(0.0, 1.0);
    final overAmount = budget.spent - budget.monthlyLimit;

    return Container(
      key: Key('budget_row_${budget.category}'),
      margin: const EdgeInsets.only(bottom: JarvisSpacing.sectionGap),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(
          color: budget.isOverBudget
              ? tokens.semanticDangerBorder
              : tokens.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: iconBg,
                child: Icon(icon, size: 18, color: iconFg),
              ),
              const SizedBox(width: JarvisSpacing.sectionGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${formatMoney(budget.spent, currency)} / ${formatMoney(budget.monthlyLimit, currency)}',
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Text(
                '${budget.percentUsed.round()}%',
                style: textTheme.labelMedium?.copyWith(
                  color: budget.isOverBudget
                      ? tokens.semanticDanger
                      : tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              PopupMenuButton<_BudgetAction>(
                key: Key('budget_menu_${budget.id}'),
                tooltip: 'Budget options',
                enabled: !_busy,
                onSelected: (action) => _onAction(budget, action),
                itemBuilder: (_) => [
                  PopupMenuItem<_BudgetAction>(
                    key: Key('budget_edit_${budget.id}'),
                    value: _BudgetAction.edit,
                    child: const Text('Edit'),
                  ),
                  PopupMenuItem<_BudgetAction>(
                    key: Key('budget_delete_${budget.id}'),
                    value: _BudgetAction.delete,
                    child: const Text('Delete'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(JarvisRadii.pill),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: tokens.bgSurfaceRaised,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          if (budget.isOverBudget) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: tokens.semanticDangerSurface,
                borderRadius: BorderRadius.circular(JarvisRadii.pill),
                border: Border.all(color: tokens.semanticDangerBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: tokens.semanticDanger,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Over budget · ${formatMoney(overAmount, currency)} over',
                      style: textTheme.labelSmall?.copyWith(
                        color: tokens.semanticDanger,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final budgets = _summary?.budgets ?? const <FinanceBudgetStatusItem>[];
    final currency = _controller.defaultCurrency;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Budgets'),
        actions: [
          TextButton.icon(
            key: const Key('budgets_add_btn'),
            onPressed: _busy ? null : () => _openForm(),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add'),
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
            Text(
              'Current month · $currency',
              style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: JarvisSpacing.sectionGap),
            if (_actionError != null) ...[
              ErrorText(_actionError),
              const SizedBox(height: JarvisSpacing.sectionGap),
            ],
            if (_loadError != null)
              RetryMessage(
                message: _loadError!,
                retryKey: const Key('budgets_retry'),
                onRetry: _load,
              )
            else if (_loading && _summary == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (budgets.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No monthly budgets set yet.',
                  key: const Key('budgets_empty'),
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else
              for (final budget in budgets) _buildBudgetCard(context, budget),
          ],
        ),
      ),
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
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final budget = widget.budget;
    _categoryKey = budget?.category ?? 'overall';
    _limit = TextEditingController(
      text: budget == null ? '' : _plainAmount(budget.monthlyLimit),
    );
  }

  static String _plainAmount(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(2);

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

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final amount = parseAmount(_limit.text);
    if (amount == null || amount <= 0) {
      setState(
        () => _error =
            'Enter a monthly limit above zero, for example 500000 or 250.50.',
      );
      return;
    }
    if (widget.controller.wallets.isEmpty) {
      setState(
        () => _error = 'Wallets are not loaded yet. Try again in a moment.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await widget.controller.upsertBudget(
      category: _categoryKey,
      monthlyLimit: amount,
      currency: widget.controller.defaultCurrency,
    );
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
    final isNew = widget.budget == null;
    final currency = widget.controller.defaultCurrency;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => SheetBody(
        title: isNew ? 'New budget' : 'Edit budget',
        children: [
          const FieldLabel('Category'),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              OptionChip(
                key: const Key('budget_form_category_overall'),
                label: 'Overall',
                icon: Icons.account_balance_wallet_outlined,
                iconColor: tokens.brandAccent,
                selected: _categoryKey == 'overall',
                onSelected: () => setState(() => _categoryKey = 'overall'),
              ),
              for (final category in _selectableCategories)
                OptionChip(
                  key: Key('budget_form_category_${category.key}'),
                  label: category.name,
                  icon: categoryIconData(category.icon),
                  iconColor: apiColor(category.color, tokens.textSecondary),
                  selected: _categoryKey == category.key,
                  onSelected: () =>
                      setState(() => _categoryKey = category.key),
                ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('budget_form_limit'),
            controller: _limit,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Monthly limit ($currency)',
              hintText: '500000',
            ),
          ),
          ErrorText(_error),
          const SizedBox(height: JarvisSpacing.sectionGap),
          FilledButton(
            key: const Key('budget_form_save'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
