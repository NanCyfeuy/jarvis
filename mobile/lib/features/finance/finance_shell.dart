import 'package:flutter/material.dart';

import '../../core/theme.dart';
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
import 'transactions_view.dart';
import 'wallets_view.dart';

enum FinanceEntryPoint { transactions, addSheet, budgets, goals }

enum _FinanceMenuAction { categories, budgets, goals, recurring, exportCsv }

/// Full-screen Finance section with its own bottom menu.
class FinanceShell extends StatefulWidget {
  const FinanceShell({
    super.key,
    required this.controller,
    this.initialEntry = FinanceEntryPoint.transactions,
    this.shareCsvFile,
  });

  final FinanceController controller;
  final FinanceEntryPoint initialEntry;
  final CsvShareCallback? shareCsvFile;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  int _view = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.load();
    if (widget.initialEntry == FinanceEntryPoint.addSheet) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openAddSheet();
        }
      });
    } else if (widget.initialEntry == FinanceEntryPoint.budgets) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openMenuAction(_FinanceMenuAction.budgets);
        }
      });
    } else if (widget.initialEntry == FinanceEntryPoint.goals) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openMenuAction(_FinanceMenuAction.goals);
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

  void _openAddSheet() {
    showFinanceSheet<void>(
      context,
      (_) => AddEntrySheet(controller: widget.controller),
    );
  }

  void _openMenuAction(_FinanceMenuAction action) {
    final Widget screen = switch (action) {
      _FinanceMenuAction.categories => CategoriesScreen(
        controller: widget.controller,
      ),
      _FinanceMenuAction.budgets => BudgetsScreen(
        controller: widget.controller,
      ),
      _FinanceMenuAction.goals => GoalsScreen(controller: widget.controller),
      _FinanceMenuAction.recurring => RecurringScreen(
        controller: widget.controller,
      ),
      _FinanceMenuAction.exportCsv => ExportCsvScreen(
        controller: widget.controller,
        shareFile: widget.shareCsvFile,
      ),
    };
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Finance'),
        actions: [
          PopupMenuButton<_FinanceMenuAction>(
            key: const Key('finance_menu'),
            tooltip: 'More Finance options',
            onSelected: _openMenuAction,
            itemBuilder: (_) => const [
              PopupMenuItem<_FinanceMenuAction>(
                key: Key('finance_menu_categories'),
                value: _FinanceMenuAction.categories,
                child: Text('Categories'),
              ),
              PopupMenuItem<_FinanceMenuAction>(
                key: Key('finance_menu_budgets'),
                value: _FinanceMenuAction.budgets,
                child: Text('Budgets'),
              ),
              PopupMenuItem<_FinanceMenuAction>(
                key: Key('finance_menu_goals'),
                value: _FinanceMenuAction.goals,
                child: Text('Savings goals'),
              ),
              PopupMenuItem<_FinanceMenuAction>(
                key: Key('finance_menu_recurring'),
                value: _FinanceMenuAction.recurring,
                child: Text('Recurring'),
              ),
              PopupMenuItem<_FinanceMenuAction>(
                key: Key('finance_menu_export'),
                value: _FinanceMenuAction.exportCsv,
                child: Text('Export CSV'),
              ),
            ],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => _buildBody(context),
      ),
      bottomNavigationBar: _FinanceNavBar(
        selected: _view,
        onSelected: (view) => setState(() => _view = view),
        onAdd: _openAddSheet,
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
          child: _LoadError(message: error, onRetry: controller.load),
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
            child: _LoadError(message: error, onRetry: controller.load),
          ),
        Expanded(
          child: IndexedStack(
            index: _view,
            sizing: StackFit.expand,
            children: [
              TransactionsView(
                key: ValueKey(('transactions', controller)),
                controller: controller,
              ),
              CalendarView(
                key: ValueKey(('calendar', controller)),
                controller: controller,
              ),
              StatisticsView(
                key: ValueKey(('statistics', controller)),
                controller: controller,
              ),
              WalletsView(controller: controller),
            ],
          ),
        ),
      ],
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ErrorText(message),
        const SizedBox(height: JarvisSpacing.buttonGap),
        OutlinedButton(
          key: const Key('finance_retry'),
          onPressed: onRetry,
          child: const Text('Try again'),
        ),
      ],
    );
  }
}

class _FinanceNavBar extends StatelessWidget {
  const _FinanceNavBar({
    required this.selected,
    required this.onSelected,
    required this.onAdd,
  });

  static const double _raise = 16;
  static const double _addSize = 56;

  final int selected;
  final ValueChanged<int> onSelected;
  final VoidCallback onAdd;

  Widget _item(int view, String id, String label, IconData icon) {
    return Expanded(
      child: _NavItem(
        key: Key('finance_nav_$id'),
        label: label,
        icon: icon,
        selected: selected == view,
        onTap: () => onSelected(view),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return SizedBox(
      height: JarvisSpacing.navBarHeight + _raise + bottomInset,
      child: Stack(
        children: [
          Positioned.fill(
            top: _raise,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.bgNav,
                border: Border(top: BorderSide(color: tokens.borderSubtle)),
              ),
            ),
          ),
          Positioned.fill(
            top: _raise,
            bottom: bottomInset,
            child: Material(
              type: MaterialType.transparency,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _item(
                    0,
                    'transactions',
                    'Transactions',
                    Icons.receipt_long_outlined,
                  ),
                  _item(
                    1,
                    'calendar',
                    'Calendar',
                    Icons.calendar_month_outlined,
                  ),
                  const Expanded(child: SizedBox.shrink()),
                  _item(2, 'statistics', 'Statistics', Icons.pie_chart_outline),
                  _item(
                    3,
                    'wallets',
                    'Wallets',
                    Icons.account_balance_wallet_outlined,
                  ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox.square(
              dimension: _addSize,
              child: IconButton.filled(
                key: const Key('finance_nav_add'),
                tooltip: 'Add transaction',
                onPressed: onAdd,
                style: IconButton.styleFrom(
                  backgroundColor: tokens.brandAccent,
                  foregroundColor: tokens.brandOnAccent,
                ),
                icon: const Icon(Icons.add, size: 28),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 30,
              decoration: BoxDecoration(
                color: selected ? tokens.brandAccentContainer : null,
                borderRadius: BorderRadius.circular(JarvisRadii.pill),
              ),
              child: Icon(
                icon,
                size: 20,
                color: selected
                    ? tokens.brandOnAccentContainer
                    : tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
