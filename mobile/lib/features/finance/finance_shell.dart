import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'add_entry_sheet.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';
import 'wallets_view.dart';

/// Full-screen Finance section with its own bottom menu.
class FinanceShell extends StatefulWidget {
  const FinanceShell({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<FinanceShell> createState() => _FinanceShellState();
}

class _FinanceShellState extends State<FinanceShell> {
  int _view = 0;

  @override
  void initState() {
    super.initState();
    widget.controller.load();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Finance')),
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
              const _ComingView(
                icon: Icons.receipt_long_outlined,
                title: 'Transactions',
                message:
                    'Your expenses, income, and transfers will be listed '
                    'here.',
              ),
              const _ComingView(
                icon: Icons.calendar_month_outlined,
                title: 'Calendar',
                message:
                    'Daily income and spending will appear here, month '
                    'by month.',
              ),
              const _ComingView(
                icon: Icons.pie_chart_outline,
                title: 'Statistics',
                message:
                    'Spending by category and trends over time will '
                    'appear here.',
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

class _ComingView extends StatelessWidget {
  const _ComingView({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(JarvisSpacing.topBarHorizontal),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: tokens.textMuted),
            const SizedBox(height: JarvisSpacing.sectionGap),
            Text(title, style: textTheme.titleMedium),
            const SizedBox(height: JarvisSpacing.buttonGap),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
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
