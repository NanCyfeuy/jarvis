import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import 'activity_controllers.dart';
import 'activity_widgets.dart';
import 'finance_controller.dart';

/// The transactions of one category in the period of the statistics.
class CategorySheet extends StatefulWidget {
  const CategorySheet({
    super.key,
    required this.finance,
    required this.category,
    required this.txType,
    required this.start,
    required this.end,
    required this.currency,
    required this.walletId,
  });

  final FinanceController finance;
  final StatsCategory category;
  final String txType;
  final DateTime start;
  final DateTime end;
  final String currency;
  final String? walletId;

  @override
  State<CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<CategorySheet> {
  late final CategoryEntriesController _list = CategoryEntriesController(
    widget.finance,
    category: widget.category.key,
    txType: widget.txType,
    start: widget.start,
    end: widget.end,
    currency: widget.currency,
    walletId: widget.walletId,
  );

  @override
  void dispose() {
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: ListenableBuilder(
        listenable: Listenable.merge([_list, widget.finance]),
        builder: (context, _) {
          final entries = _list.entries;
          final error = _list.errorMessage;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        widget.category.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${localizations.formatShortDate(widget.start)} – '
                      '${localizations.formatShortDate(widget.end)}',
                      style: textTheme.bodySmall,
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: RetryMessage(
                          message: error,
                          retryKey: const Key('stats_sheet_retry'),
                          onRetry: _list.reload,
                        ),
                      ),
                    if (entries == null && _list.isLoading)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (entries != null && entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          tr(
                            'No transactions in this period.',
                            'Tidak ada transaksi di periode ini.',
                          ),
                          style: textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: entries?.length ?? 0,
                  itemBuilder: (context, index) => EntryRow(
                    key: Key('stats_tx_${entries![index].transaction!.id}'),
                    entry: entries[index],
                    finance: widget.finance,
                    showDate: true,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
