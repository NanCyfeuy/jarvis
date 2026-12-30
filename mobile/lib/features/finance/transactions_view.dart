import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

Map<String, String> get _typeLabels => <String, String>{
  'all': tr('All', 'Semua'),
  'expense': tr('Expense', 'Pengeluaran'),
  'income': tr('Income', 'Pemasukan'),
  'transfer': tr('Transfer', 'Transfer'),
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
                tr('Searching all months', 'Mencari di semua bulan'),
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
                    hintText: tr('Search transactions', 'Cari transaksi'),
                    prefixIcon: const Icon(LucideIcons.search),
                    suffixIcon: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _search,
                      builder: (context, value, _) => value.text.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              tooltip: tr('Clear search', 'Hapus pencarian'),
                              onPressed: _clearSearch,
                              icon: const Icon(LucideIcons.x),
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
                icon: const Icon(LucideIcons.listFilter, size: 18),
                label: Text(filters == 0 ? tr('Filter', 'Saring') : tr('Filter ($filters)', 'Saring ($filters)')),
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
            tr('Showing the newest ${_list.shownTransactions} of $truncated', 'Menampilkan ${_list.shownTransactions} terbaru dari $truncated'),
          ),
        ),
      if (_list.hasEntries && entries.isEmpty)
        SliverToBoxAdapter(
          child: _Note(
            _list.type == 'transfer' && !_list.includesTransfers
                ? tr('Transfers cannot be searched by text or category.', 'Transfer tidak bisa dicari dengan teks atau kategori.')
                : tr('No transactions found.', 'Tidak ada transaksi.'),
            key: const Key('tx_empty'),
          ),
        ),
      _buildList(context, entries),
      // Space below the last row, clear of the add button.
      const SliverToBoxAdapter(child: SizedBox(height: 84)),
    ];
  }

  Widget _buildList(BuildContext context, List<ActivityEntry> entries) {
    final days = <List<ActivityEntry>>[];
    for (final entry in entries) {
      if (days.isEmpty ||
          !DateUtils.isSameDay(days.last.first.time, entry.time)) {
        days.add(<ActivityEntry>[]);
      }
      days.last.add(entry);
    }
    return SliverList.builder(
      itemCount: days.length,
      itemBuilder: (context, index) => _DayCard(
        entries: days[index],
        finance: widget.controller,
      ),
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

/// The entries of a day under its date and its net per currency; transfers do
/// not count.
class _DayCard extends StatelessWidget {
  _DayCard({required this.entries, required this.finance})
    : super(key: Key('tx_day_${dateParam(entries.first.time)}'));

  final List<ActivityEntry> entries;
  final FinanceController finance;

  @override
  Widget build(BuildContext context) {
    final nets = <String, double>{};
    for (final entry in entries) {
      final transaction = entry.transaction;
      if (transaction != null) {
        final sign = transaction.txType == 'income' ? 1 : -1;
        nets[transaction.currency] =
            (nets[transaction.currency] ?? 0) + sign * transaction.amount;
      }
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: AppCard(
        title: formatDay(DateUtils.dateOnly(entries.first.time)),
        trailing: nets.isEmpty
            ? null
            : Text(
                [
                  for (final net in nets.entries)
                    signedMoney(net.value, net.key),
                ].join(' · '),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
        children: [
          for (final entry in entries)
            EntryRow(
              key: Key(switch (entry.transaction) {
                final transaction? => 'tx_${transaction.id}',
                null => 'transfer_${entry.transfer!.id}',
              }),
              entry: entry,
              finance: finance,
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
      title: tr('Filter', 'Saring'),
      children: [
        FieldLabel(tr('Wallet', 'Dompet')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final wallet in widget.controller.wallets)
              OptionChip(
                key: Key('tx_filter_wallet_${wallet.id}'),
                label: wallet.isArchived
                    ? tr('${wallet.name} (archived)', '${wallet.name} (diarsipkan)')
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
        FieldLabel(tr('Category', 'Kategori')),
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
          child: Text(tr('Apply', 'Terapkan')),
        ),
        const SizedBox(height: JarvisSpacing.buttonGap),
        OutlinedButton(
          key: const Key('tx_filter_reset'),
          onPressed: () =>
              Navigator.of(context).pop<(String?, String?)>((null, null)),
          child: Text(tr('Reset', 'Atur ulang')),
        ),
      ],
    );
  }
}
