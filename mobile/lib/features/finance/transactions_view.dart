import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

const _typeLabels = <String, String>{
  'all': 'All',
  'expense': 'Expense',
  'income': 'Income',
  'transfer': 'Transfer',
};

class TransactionsView extends StatefulWidget {
  const TransactionsView({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<TransactionsView> createState() => _TransactionsViewState();
}

class _TransactionsViewState extends State<TransactionsView> {
  late final TransactionsController _list = TransactionsController(
    widget.controller,
  );
  final _search = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _list.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 400),
      () => _list.setSearch(text),
    );
  }

  void _clearSearch() {
    _debounce?.cancel();
    _search.clear();
    _list.setSearch('');
  }

  Future<void> _openFilters() async {
    final filters = await showFinanceSheet<(String?, String?)>(
      context,
      (_) => _FilterSheet(
        controller: widget.controller,
        walletId: _list.walletId,
        category: _list.category,
      ),
    );
    if (filters != null && mounted) {
      _list.setFilters(walletId: filters.$1, category: filters.$2);
    }
  }

  Future<void> _refresh() async {
    await Future.wait([widget.controller.load(), _list.reload()]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _list,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _buildControls(context)),
            ..._buildResults(context),
          ],
        ),
      ),
    );
  }

  Widget _buildControls(BuildContext context) {
    final tokens = context.jarvis;
    final filters = _list.activeFilters;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: JarvisSpacing.screenHorizontal,
        vertical: JarvisSpacing.buttonGap,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_list.isSearching)
            Container(
              constraints: const BoxConstraints(
                minHeight: JarvisSpacing.minTouchTarget,
              ),
              alignment: Alignment.center,
              child: Text(
                'Searching all months',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            )
          else
            MonthBar(
              keyPrefix: 'tx',
              month: _list.month,
              onShift: _list.shiftMonth,
            ),
          const SizedBox(height: JarvisSpacing.buttonGap),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('tx_search'),
                  controller: _search,
                  onChanged: _onSearchChanged,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search transactions',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _search,
                      builder: (context, value, _) => value.text.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: _clearSearch,
                              icon: const Icon(Icons.close),
                            ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: JarvisSpacing.buttonGap),
              OutlinedButton.icon(
                key: const Key('tx_filter_btn'),
                onPressed: _openFilters,
                style: filters == 0
                    ? null
                    : OutlinedButton.styleFrom(
                        backgroundColor: tokens.brandAccentContainer,
                        foregroundColor: tokens.brandOnAccentContainer,
                        side: BorderSide(color: tokens.brandAccent),
                      ),
                icon: const Icon(Icons.filter_list, size: 18),
                label: Text(filters == 0 ? 'Filter' : 'Filter ($filters)'),
              ),
            ],
          ),
          const SizedBox(height: JarvisSpacing.buttonGap),
          Wrap(
            spacing: JarvisSpacing.buttonGap,
            children: [
              for (final type in _typeLabels.entries)
                OptionChip(
                  key: Key('tx_type_${type.key}'),
                  label: type.value,
                  selected: _list.type == type.key,
                  onSelected: () => _list.setType(type.key),
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildResults(BuildContext context) {
    final error = _list.errorMessage;
    final entries = _list.entries;
    final truncated = _list.truncatedTotal;
    return [
      if (error != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
            child: RetryMessage(
              message: error,
              retryKey: const Key('tx_retry'),
              onRetry: _list.reload,
            ),
          ),
        ),
      if (!_list.hasEntries && _list.isLoading)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(JarvisSpacing.screenHorizontal),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      if (truncated != null)
        SliverToBoxAdapter(
          child: _Note(
            'Showing the newest ${_list.shownTransactions} of $truncated',
          ),
        ),
      if (_list.hasEntries && entries.isEmpty)
        SliverToBoxAdapter(
          child: _Note(
            _list.type == 'transfer' && !_list.includesTransfers
                ? 'Transfers cannot be searched by text or category.'
                : 'No transactions found.',
            key: const Key('tx_empty'),
          ),
        ),
      _buildList(context, entries),
      // Space below the last row, clear of the raised add button.
      const SliverToBoxAdapter(
        child: SizedBox(height: JarvisSpacing.sectionGap),
      ),
    ];
  }

  Widget _buildList(BuildContext context, List<ActivityEntry> entries) {
    // Each item is a day header (the day's entries) or a single entry.
    final items = <Object>[];
    List<ActivityEntry>? day;
    for (final entry in entries) {
      if (day == null || !DateUtils.isSameDay(day.first.time, entry.time)) {
        day = <ActivityEntry>[];
        items.add(day);
      }
      day.add(entry);
      items.add(entry);
    }
    return SliverList.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        if (item is ActivityEntry) {
          final transaction = item.transaction;
          return EntryRow(
            key: Key(
              transaction != null
                  ? 'tx_${transaction.id}'
                  : 'transfer_${item.transfer!.id}',
            ),
            entry: item,
            finance: widget.controller,
          );
        }
        return _DayHeader(
          entries: item as List<ActivityEntry>,
          showYear: _list.isSearching,
        );
      },
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(JarvisSpacing.screenHorizontal),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: context.jarvis.textSecondary),
      ),
    );
  }
}

/// A day's date and its net per currency; transfers do not count.
class _DayHeader extends StatelessWidget {
  _DayHeader({required this.entries, required this.showYear})
    : super(key: Key('tx_day_${dateParam(entries.first.time)}'));

  final List<ActivityEntry> entries;
  final bool showYear;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final localizations = MaterialLocalizations.of(context);
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: tokens.textSecondary,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final nets = <String, double>{};
    for (final entry in entries) {
      final transaction = entry.transaction;
      if (transaction != null) {
        final sign = transaction.txType == 'income' ? 1 : -1;
        nets[transaction.currency] =
            (nets[transaction.currency] ?? 0) + sign * transaction.amount;
      }
    }
    final date = entries.first.time;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        JarvisSpacing.screenHorizontal,
        JarvisSpacing.sectionGap,
        JarvisSpacing.screenHorizontal,
        4,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: JarvisSpacing.sectionGap,
        children: [
          Text(
            showYear
                ? localizations.formatShortDate(date)
                : localizations.formatMediumDate(date),
            style: style,
          ),
          if (nets.isNotEmpty)
            Text(
              [
                for (final net in nets.entries) signedMoney(net.value, net.key),
              ].join(' · '),
              style: style,
            ),
        ],
      ),
    );
  }
}

/// Wallet and category filters. Pops with `(walletId, category)`.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.controller,
    required this.walletId,
    required this.category,
  });

  final FinanceController controller;
  final String? walletId;
  final String? category;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late String? _walletId = widget.walletId;
  late String? _category = widget.category;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return SheetBody(
      title: 'Filter',
      children: [
        const FieldLabel('Wallet'),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final wallet in widget.controller.wallets)
              OptionChip(
                key: Key('tx_filter_wallet_${wallet.id}'),
                label: wallet.isArchived
                    ? '${wallet.name} (archived)'
                    : wallet.name,
                icon: walletIconData(wallet.icon),
                iconColor: apiColor(wallet.color, tokens.brandAccent),
                selected: _walletId == wallet.id,
                onSelected: () => setState(
                  () => _walletId = _walletId == wallet.id ? null : wallet.id,
                ),
              ),
          ],
        ),
        const FieldLabel('Category'),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final category in widget.controller.categories)
              OptionChip(
                key: Key('tx_filter_category_${category.key}'),
                label: category.name,
                icon: categoryIconData(category.icon),
                iconColor: apiColor(category.color, tokens.textSecondary),
                selected: _category == category.key,
                onSelected: () => setState(
                  () => _category = _category == category.key
                      ? null
                      : category.key,
                ),
              ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('tx_filter_apply'),
          onPressed: () => Navigator.of(context).pop((_walletId, _category)),
          child: const Text('Apply'),
        ),
        const SizedBox(height: JarvisSpacing.buttonGap),
        OutlinedButton(
          key: const Key('tx_filter_reset'),
          onPressed: () =>
              Navigator.of(context).pop<(String?, String?)>((null, null)),
          child: const Text('Reset'),
        ),
      ],
    );
  }
}
