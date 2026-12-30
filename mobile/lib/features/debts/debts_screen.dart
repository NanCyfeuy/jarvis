import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/debt_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/button_pair.dart';
import '../../shared/widgets/failure_card.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/activity_widgets.dart';
import '../finance/finance_ui.dart';
import 'debt_detail_screen.dart';
import 'debt_labels.dart';
import 'debt_sheets.dart';
import 'split_bill_sheet.dart';

/// Who owes whom, and the bills that were split.
class DebtsScreen extends StatefulWidget {
  const DebtsScreen({super.key, required this.tools});

  final DebtTools tools;

  @override
  State<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends State<DebtsScreen> {
  DebtTools get _tools => widget.tools;

  @override
  void initState() {
    super.initState();
    // Not while the page is built.
    Future.microtask(() {
      _tools.debts.load();
      if (!_tools.finance.hasLoaded && !_tools.finance.isLoading) {
        _tools.finance.load();
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_tools.debts, amountsHidden]),
    builder: (context, _) {
      final controller = _tools.debts;
      final debts = controller.debts;
      final error = controller.loadError;
      return Scaffold(
        appBar: SubPageBar(title: tr('Debts and bills', 'Utang dan patungan')),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: controller.load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(top: 8),
                    children: [
                      if (error != null)
                        PageItem(
                          child: FailureCard(
                            title: tr(
                              'The debts could not be loaded',
                              'Daftar utang gagal dimuat',
                            ),
                            message: error,
                            retryKey: const Key('debts_retry'),
                            isRetrying: controller.isLoading,
                            onRetry: controller.load,
                          ),
                        ),
                      if (debts == null && error == null)
                        const Padding(
                          padding: EdgeInsets.all(48),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      if (debts != null) ..._buildLists(context, debts),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: _buildButtons(context),
              ),
            ],
          ),
        ),
      );
    },
  );

  Widget _buildButtons(BuildContext context) => ButtonPair(
    other: (
      key: const Key('debts_split'),
      label: tr('Split a bill', 'Bagi tagihan'),
      onPressed: () =>
          showFinanceSheet<void>(context, (_) => SplitBillSheet(tools: _tools)),
    ),
    main: (
      key: const Key('debts_add'),
      label: tr('Add', 'Catat'),
      onPressed: () =>
          showFinanceSheet<void>(context, (_) => DebtSheet(tools: _tools)),
    ),
  );

  List<Widget> _buildLists(BuildContext context, Debts debts) {
    final open = [
      for (final debt in debts.items)
        if (!debt.isSettled) debt,
    ];
    final settled = [
      for (final debt in debts.items)
        if (debt.isSettled) debt,
    ];
    if (debts.items.isEmpty) {
      return [
        PageItem(
          child: Text(
            tr(
              'Nobody owes anything. Write down who borrowed money from you or '
                  'from whom you borrowed, or split a bill that you paid. '
                  '$assistantName sends no message to these people.',
              'Belum ada utang. Catat siapa yang meminjam uang Anda atau '
                  'kepada siapa Anda meminjam, atau bagi tagihan yang sudah '
                  'Anda bayar. $assistantName tidak mengirim pesan kepada mereka.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ];
    }
    final people = {for (final debt in open) debt.person.toLowerCase()};
    return [
      for (final (index, total) in debts.totals.indexed)
        PageItem(
          gap: 20,
          child: _Balance(total: total, isLead: index == 0),
        ),
      if (open.isEmpty)
        PageItem(
          gap: 20,
          child: Fact(
            tr('All paid', 'Semua lunas'),
            tr('Nobody owes anything now', 'Tidak ada utang yang tersisa'),
            isLead: true,
          ),
        )
      else
        PageItem(
          child: AppCard(
            isPlain: true,
            title: tr('Still open', 'Belum lunas'),
            trailing: MutedText(peopleCount(people.length)),
            children: [
              for (final debt in open) DebtRow(tools: _tools, debt: debt),
            ],
          ),
        ),
      if (debts.bills.isNotEmpty)
        PageItem(
          child: AppCard(
            isPlain: true,
            title: tr('Last split bill', 'Patungan terakhir'),
            trailing: debts.bills.length == 1
                ? null
                : TextButton(
                    key: const Key('debts_bills'),
                    onPressed: () =>
                        _open(_DebtListPage(tools: _tools, isBills: true)),
                    child: Text(
                      tr(
                        'All ${debts.bills.length}',
                        'Semua ${debts.bills.length}',
                      ),
                    ),
                  ),
            children: [_BillCard(tools: _tools, bill: debts.bills.first)],
          ),
        ),
      if (settled.isNotEmpty)
        PageItem(
          child: AppCard(
            children: [
              ValueRow(
                key: const Key('debts_settled'),
                icon: LucideIcons.circleCheck,
                label: tr('Paid', 'Sudah lunas'),
                value: '${settled.length}',
                onTap: () =>
                    _open(_DebtListPage(tools: _tools, isBills: false)),
              ),
            ],
          ),
        ),
    ];
  }

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
}

/// The difference between what comes back and what is owed, and both of them.
class _Balance extends StatelessWidget {
  const _Balance({required this.total, required this.isLead});

  final DebtTotal total;
  final bool isLead;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final net = total.lent - total.borrowed;
    final style = isLead ? textTheme.displaySmall : textTheme.headlineSmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MergeSemantics(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isLead
                    ? tr('Difference', 'Selisih')
                    : tr(
                        'Difference in ${total.currency}',
                        'Selisih dalam ${total.currency}',
                      ),
                style: textTheme.bodySmall,
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  signedMoney(net, total.currency),
                  key: Key('debts_net_${total.currency}'),
                  style: style?.copyWith(
                    color: net > 0 ? tokens.semanticSuccess : null,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (!amountsHidden.value)
                Text(
                  net > 0
                      ? tr(
                          'You will get more than you pay',
                          'Anda akan menerima lebih banyak daripada membayar',
                        )
                      : net < 0
                      ? tr(
                          'You will pay more than you get',
                          'Anda akan membayar lebih banyak daripada menerima',
                        )
                      : tr(
                          'You get as much as you pay',
                          'Yang diterima sama dengan yang dibayar',
                        ),
                  style: textTheme.bodySmall,
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              _part(tr('Lent', 'Dipinjam orang'), total.lent),
              _part(tr('Borrowed', 'Saya pinjam'), total.borrowed),
            ],
          ),
        ),
      ],
    );
  }

  Widget _part(String label, double amount) => Expanded(
    child: Builder(
      builder: (context) => MergeSemantics(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.jarvis.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  shownMoney(amount, total.currency),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// A person with what is still open, or `Paid`.
class DebtRow extends StatelessWidget {
  const DebtRow({super.key, required this.tools, required this.debt});

  final DebtTools tools;
  final DebtItem debt;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final today = tools.debts.today;
    final isLate =
        !debt.isSettled && (debt.promisedOn?.isBefore(today) ?? false);
    return AppRow(
      key: Key('debt_${debt.id}'),
      leading: PersonMark(debt.person),
      title: debt.person,
      subtitleWidget: Text(
        describeDebt(debt, today),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: isLate ? tokens.semanticWarning : null,
        ),
      ),
      trailing: debt.isSettled
          ? MutedText(tr('Paid', 'Lunas'), color: tokens.semanticSuccess)
          : Text(
              signedMoney(
                debt.isLent ? debt.remaining : -debt.remaining,
                debt.currency,
              ),
              style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: debt.isLent
                    ? tokens.semanticSuccess
                    : tokens.semanticDanger,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DebtDetailScreen(tools: tools, debtId: debt.id),
        ),
      ),
    );
  }
}

/// A split bill with how many have paid.
class _BillCard extends StatelessWidget {
  const _BillCard({required this.tools, required this.bill});

  final DebtTools tools;
  final BillItem bill;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final shares = tools.debts.debts?.sharesOf(bill.id) ?? const <DebtItem>[];
    final paid = shares.where((debt) => debt.isSettled).length;
    return AppRow(
      key: Key('bill_${bill.id}'),
      leading: const IconBubble(LucideIcons.users, JarvisHue.blue),
      title: bill.title,
      subtitleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            describeBill(bill, shares),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          QuietBar(
            part: shares.isEmpty ? 1 : paid / shares.length,
            color: tokens.semanticSuccess,
          ),
        ],
      ),
      trailing: MutedText(
        paid == shares.length
            ? tr('All paid', 'Lunas semua')
            : tr(
                '$paid of ${shares.length} paid',
                '$paid dari ${shares.length} lunas',
              ),
        color: paid == 0 ? null : tokens.semanticSuccess,
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BillScreen(tools: tools, billId: bill.id),
        ),
      ),
    );
  }
}

/// All split bills, or the debts that were paid.
class _DebtListPage extends StatelessWidget {
  const _DebtListPage({required this.tools, required this.isBills});

  final DebtTools tools;
  final bool isBills;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([tools.debts, amountsHidden]),
    builder: (context, _) {
      final debts = tools.debts.debts;
      final rows = <Widget>[
        if (isBills)
          for (final bill in debts?.bills ?? const <BillItem>[])
            _BillCard(tools: tools, bill: bill)
        else
          for (final debt in debts?.items ?? const <DebtItem>[])
            if (debt.isSettled) DebtRow(tools: tools, debt: debt),
      ];
      return Scaffold(
        appBar: SubPageBar(
          title: isBills
              ? tr('Split bills', 'Patungan')
              : tr('Paid', 'Sudah lunas'),
        ),
        body: ListView.builder(
          padding: const EdgeInsets.only(top: 8, bottom: 24),
          itemCount: rows.length,
          itemBuilder: (context, index) => rows[index],
        ),
      );
    },
  );
}
