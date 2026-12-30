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
          _loadError = tr('Unexpected response from the server', 'Jawaban server tidak bisa dibaca');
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.jarvis.bgSurface,
        title: Text(tr('Delete budget', 'Hapus anggaran')),
        content: Text(tr('Delete the monthly budget for "$name"?', 'Hapus anggaran bulanan "$name"?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: const Key('budget_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Delete', 'Hapus')),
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
    final name = isOverall ? tr('Overall', 'Semua pengeluaran') : category!.name;
    final currency = budget.currency.isNotEmpty
        ? budget.currency
        : _controller.defaultCurrency;
    final overAmount = budget.spent - budget.monthlyLimit;

    return Container(
      key: Key('budget_row_${budget.rowKey}'),
      margin: const EdgeInsets.only(bottom: JarvisSpacing.sectionGap),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: budget.isOverBudget
            ? Border.all(color: tokens.semanticDangerBorder)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (category == null)
                const IconBubble(LucideIcons.wallet, JarvisHue.blue)
              else
                ApiBubble(categoryIconData(category.icon), category.color),
              const SizedBox(width: JarvisSpacing.sectionGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      budget.label(name),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyLarge,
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
                tooltip: tr('Budget options', 'Pilihan anggaran'),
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
            ],
          ),
          const SizedBox(height: 10),
          BudgetBar(budget: budget),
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
                    LucideIcons.triangleAlert,
                    size: 16,
                    color: tokens.semanticDanger,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      tr('Over budget · ${formatMoney(overAmount, currency)} over', 'Lewat anggaran · ${formatMoney(overAmount, currency)}'),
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
      appBar: SubPageBar(title: tr('Budgets', 'Anggaran'),
        actions: [
          TextButton.icon(
            key: const Key('budgets_add_btn'),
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
            Text(
              tr('Current month · $currency', 'Bulan ini · $currency'),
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
                  tr('No monthly budgets set yet.', 'Belum ada anggaran bulanan.'),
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
        () => _error =
            tr('Enter a monthly limit above zero, for example 500000 or 250.50.', 'Isi batas per bulan lebih dari nol, misalnya 500.000.'),
      );
      return;
    }
    if (widget.controller.wallets.isEmpty) {
      setState(
        () => _error = tr('Wallets are not loaded yet. Try again in a moment.', 'Dompet belum dimuat. Coba sebentar lagi.'),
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
    final tokens = context.jarvis;
    final isNew = widget.budget == null;
    final currency = _currency;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => SheetBody(
        title: isNew ? tr('New budget', 'Anggaran baru') : tr('Edit budget', 'Ubah anggaran'),
        children: [
          FieldLabel(tr('Category', 'Kategori')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              OptionChip(
                key: const Key('budget_form_category_overall'),
                label: tr('Overall', 'Semua pengeluaran'),
                icon: LucideIcons.wallet,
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
          FieldLabel(tr('Wallet', 'Dompet')),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              OptionChip(
                key: const Key('budget_form_wallet_all'),
                label: tr('All wallets', 'Semua dompet'),
                icon: LucideIcons.wallet,
                iconColor: tokens.brandAccent,
                selected: _walletId == null,
                onSelected: () => setState(() => _walletId = null),
              ),
              for (final wallet in widget.controller.activeWallets)
                OptionChip(
                  key: Key('budget_form_wallet_${wallet.id}'),
                  label: wallet.name,
                  icon: walletIconData(wallet.icon),
                  iconColor: apiColor(wallet.color, tokens.textSecondary),
                  selected: _walletId == wallet.id,
                  onSelected: () => setState(() => _walletId = wallet.id),
                ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          TextField(
            key: const Key('budget_form_limit'),
            controller: _limit,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr('Monthly limit ($currency)', 'Batas per bulan ($currency)'),
              hintText: '500000',
            ),
          ),
          ErrorText(_error),
          const SizedBox(height: JarvisSpacing.sectionGap),
          FilledButton(
            key: const Key('budget_form_save'),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? tr('Saving…', 'Menyimpan…') : tr('Save', 'Simpan')),
          ),
        ],
      ),
    );
  }
}
