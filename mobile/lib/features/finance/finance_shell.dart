import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_widgets.dart';
import 'add_entry_sheet.dart';
import 'budgets_screen.dart';
import 'calendar_view.dart';
import 'categories_screen.dart';
import 'export_csv_screen.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'goals_screen.dart';
import 'recurring_screen.dart';
import 'statistics_view.dart';
import 'summary_view.dart';
import 'transactions_view.dart';
import 'wallets_view.dart';

enum FinanceEntryPoint { summary, transactions, addSheet, budgets, goals }

enum _FinanceView { summary, transactions, statistics, wallets }

enum _FinancePage { calendar, categories, budgets, goals, recurring, exportCsv }

/// The Money page of the main menu.
class FinanceShell extends StatefulWidget {
  const FinanceShell({
    super.key,
    required this.controller,
    this.initialEntry = FinanceEntryPoint.transactions,
    this.shareCsvFile,
    this.onHideAmounts,
  });

  final FinanceController controller;
  final FinanceEntryPoint initialEntry;
  final CsvShareCallback? shareCsvFile;

  /// Keeps whether amounts are shown as dots; without it there is no switch.
  final ValueChanged<bool>? onHideAmounts;

  @override
  State<FinanceShell> createState() => FinanceShellState();
}

class FinanceShellState extends State<FinanceShell> {
  _FinanceView _view = _FinanceView.summary;

  /// Views load when they are first shown, and are then kept.
  final Set<_FinanceView> _visited = <_FinanceView>{};

  @override
  void initState() {
    super.initState();
    // Not while the page is built: a page above may show the same money.
    Future.microtask(widget.controller.load);
    if (widget.initialEntry == FinanceEntryPoint.transactions) {
      _view = _FinanceView.transactions;
    } else if (widget.initialEntry != FinanceEntryPoint.summary) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          open(widget.initialEntry);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant FinanceShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      widget.controller.load();
    }
  }

  /// Shows a part of the page, or opens what belongs to it.
  void open(FinanceEntryPoint entry) {
    switch (entry) {
      case FinanceEntryPoint.summary:
        _show(_FinanceView.summary);
      case FinanceEntryPoint.transactions:
        _show(_FinanceView.transactions);
      case FinanceEntryPoint.addSheet:
        _openAddSheet();
      case FinanceEntryPoint.budgets:
        _openPage(_FinancePage.budgets);
      case FinanceEntryPoint.goals:
        _openPage(_FinancePage.goals);
    }
  }

  void _show(_FinanceView view) => setState(() => _view = view);

  void _openAddSheet() {
    showFinanceSheet<void>(
      context,
      (_) => AddEntrySheet(controller: widget.controller),
    );
  }

  void _openPage(_FinancePage page) {
    final controller = widget.controller;
    final Widget screen = switch (page) {
      _FinancePage.calendar => Scaffold(
        appBar: SubPageBar(title: tr('Money calendar', 'Kalender keuangan')),
        body: CalendarView(controller: controller),
      ),
      _FinancePage.categories => CategoriesScreen(controller: controller),
      _FinancePage.budgets => BudgetsScreen(controller: controller),
      _FinancePage.goals => GoalsScreen(controller: controller),
      _FinancePage.recurring => RecurringScreen(controller: controller),
      _FinancePage.exportCsv => ExportCsvScreen(
        controller: controller,
        shareFile: widget.shareCsvFile,
      ),
    };
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    _visited.add(_view);
    return AddButtonScope(
      page: _view,
      builder: (context, isShown) => Scaffold(
        floatingActionButton: AddButton(
          key: const Key('finance_nav_add'),
          isShown: isShown,
          tooltip: tr('Add transaction', 'Tambah transaksi'),
          onPressed: _openAddSheet,
        ),
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageTitle(
                tr('Money', 'Keuangan'),
                actions: [
                  if (widget.onHideAmounts case final hide?)
                    ValueListenableBuilder(
                      valueListenable: amountsHidden,
                      builder: (context, isHidden, _) => IconButton(
                        key: const Key('finance_hide_amounts'),
                        tooltip: isHidden
                            ? tr('Show amounts', 'Tampilkan jumlah uang')
                            : tr('Hide amounts', 'Sembunyikan jumlah uang'),
                        onPressed: () => hide(!isHidden),
                        icon: Icon(
                          isHidden ? LucideIcons.eyeOff : LucideIcons.eye,
                          size: 22,
                        ),
                      ),
                    ),
                  IconButton(
                    key: const Key('finance_nav_calendar'),
                    tooltip: tr('Calendar', 'Kalender'),
                    onPressed: () => _openPage(_FinancePage.calendar),
                    icon: const Icon(LucideIcons.calendarDays, size: 22),
                  ),
                  PopupMenuButton<_FinancePage>(
                    key: const Key('finance_menu'),
                    tooltip: tr('More', 'Lainnya'),
                    icon: const Icon(LucideIcons.ellipsisVertical, size: 22),
                    onSelected: _openPage,
                    itemBuilder: (_) => [
                      for (final (id, page, label) in [
                        (
                          'budgets',
                          _FinancePage.budgets,
                          tr('Budgets', 'Anggaran'),
                        ),
                        (
                          'goals',
                          _FinancePage.goals,
                          tr('Savings goals', 'Target tabungan'),
                        ),
                        (
                          'recurring',
                          _FinancePage.recurring,
                          tr('Recurring', 'Transaksi rutin'),
                        ),
                        (
                          'categories',
                          _FinancePage.categories,
                          tr('Categories', 'Kategori'),
                        ),
                        (
                          'export',
                          _FinancePage.exportCsv,
                          tr('Export CSV', 'Ekspor CSV'),
                        ),
                      ])
                        PopupMenuItem<_FinancePage>(
                          key: Key('finance_menu_$id'),
                          value: page,
                          child: Text(label),
                        ),
                    ],
                  ),
                ],
              ),
              PageTabs(
                tabs: [
                  (
                    key: const Key('finance_nav_summary'),
                    label: tr('Summary', 'Ringkasan'),
                  ),
                  (
                    key: const Key('finance_nav_transactions'),
                    label: tr('Transactions', 'Transaksi'),
                  ),
                  (
                    key: const Key('finance_nav_statistics'),
                    label: tr('Charts', 'Grafik'),
                  ),
                  (
                    key: const Key('finance_nav_wallets'),
                    label: tr('Wallets', 'Dompet'),
                  ),
                ],
                selected: _view.index,
                onSelect: (index) => _show(_FinanceView.values[index]),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => _buildBody(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final controller = widget.controller;
    final error = controller.errorMessage;
    if (!controller.hasLoaded) {
      if (error == null) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
          child: RetryMessage(
            message: error,
            retryKey: const Key('finance_retry'),
            onRetry: controller.load,
          ),
        ),
      );
    }
    return Column(
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: JarvisSpacing.screenHorizontal,
            ),
            child: RetryMessage(
              message: error,
              retryKey: const Key('finance_retry'),
              onRetry: controller.load,
            ),
          ),
        Expanded(
          child: IndexedStack(
            index: _view.index,
            sizing: StackFit.expand,
            children: [
              for (final view in _FinanceView.values)
                _visited.contains(view)
                    ? KeyedSubtree(
                        key: ValueKey((view, controller)),
                        child: _buildView(view),
                      )
                    : const SizedBox.shrink(),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildView(_FinanceView view) => switch (view) {
    _FinanceView.summary => SummaryView(
      controller: widget.controller,
      onOpenBudgets: () => _openPage(_FinancePage.budgets),
      onOpenTransactions: () => _show(_FinanceView.transactions),
    ),
    _FinanceView.transactions => TransactionsView(
      controller: widget.controller,
    ),
    _FinanceView.statistics => StatisticsView(controller: widget.controller),
    _FinanceView.wallets => WalletsView(controller: widget.controller),
  };
}
