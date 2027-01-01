import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/debt_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/ask_to_delete.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/finance_ui.dart';
import 'debt_labels.dart';
import 'debt_sheets.dart';
import 'debts_controller.dart';
import 'debts_screen.dart';

/// `Rp180.000 split by 4, Rp45.000 each`.
String describeBill(BillItem bill, List<DebtItem> shares) {
  final amounts = {for (final share in shares) share.amount};
  final people = shares.length + 1;
  final total = shownMoney(bill.total, bill.currency);
  if (amounts.length != 1) {
    return tr('$total split by $people', '$total dibagi $people');
  }
  final each = shownMoney(amounts.first, bill.currency);
  return tr(
    '$total split by $people, $each each',
    '$total dibagi $people, $each seorang',
  );
}

void _say(BuildContext context, String? message) {
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

Widget _gonePage(String text) => SubPage(
  title: tr('Debts and bills', 'Utang dan patungan'),
  children: [EmptyText(text)],
);

List<Widget> _barButtons({
  VoidCallback? onEdit,
  required VoidCallback? onDelete,
}) => [
  if (onEdit != null)
    IconButton(
      key: const Key('debt_edit'),
      tooltip: tr('Edit', 'Ubah'),
      onPressed: onEdit,
      icon: const Icon(LucideIcons.pencil, size: 22),
    ),
  if (onDelete != null)
    IconButton(
      key: const Key('debt_delete'),
      tooltip: tr('Delete', 'Hapus'),
      onPressed: onDelete,
      icon: const Icon(LucideIcons.trash2, size: 22),
    ),
  const SizedBox(width: 4),
];

/// One debt with everything that was paid back.
class DebtDetailScreen extends StatefulWidget {
  const DebtDetailScreen({
    super.key,
    required this.tools,
    required this.debtId,
  });

  final DebtTools tools;
  final String debtId;

  @override
  State<DebtDetailScreen> createState() => _DebtDetailScreenState();
}

class _DebtDetailScreenState extends State<DebtDetailScreen> {
  DebtsController get _controller => widget.tools.debts;

  Future<void> _delete(DebtItem debt) async {
    final amount = shownMoney(debt.amount, debt.currency);
    final withTransactions = await askToDelete(
      context,
      title: tr('Delete this debt?', 'Hapus utang ini?'),
      message: tr(
        '“${debt.person}, $amount” and its payments cannot be brought back.',
        '“${debt.person}, $amount” dan pembayarannya tidak bisa dikembalikan.',
      ),
      transactions:
          (debt.hasTransaction ? 1 : 0) +
          debt.payments.where((payment) => payment.hasTransaction).length,
    );
    if (withTransactions == null || !mounted) {
      return;
    }
    if (await _controller.remove(debt.id, withTransactions: withTransactions)) {
      if (mounted) {
        Navigator.of(context).pop();
      }
    } else if (mounted) {
      _say(context, _controller.errorMessage);
    }
  }

  Future<void> _deletePayment(DebtItem debt, DebtPayment payment) async {
    final amount = formatMoney(payment.amount, debt.currency);
    final isSure = await askToDelete(
      context,
      title: tr('Delete this payment?', 'Hapus pembayaran ini?'),
      message: payment.hasTransaction
          ? tr(
              '$amount is open again. Its transaction in the wallet is deleted '
                  'as well.',
              '$amount kembali belum lunas. Transaksinya di dompet ikut '
                  'dihapus.',
            )
          : tr('$amount is open again.', '$amount kembali belum lunas.'),
      transactions: 0,
    );
    if (isSure != null &&
        mounted &&
        !await _controller.removePayment(debt.id, payment.id) &&
        mounted) {
      _say(context, _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _controller,
      widget.tools.tasks,
      amountsHidden,
    ]),
    builder: (context, _) {
      final debt = _controller.debtById(widget.debtId);
      if (debt == null) {
        return _gonePage(
          tr('This debt no longer exists.', 'Utang ini sudah tidak ada.'),
        );
      }
      final bill = debt.billId == null
          ? null
          : _controller.billById(debt.billId!);
      final reminder = widget.tools.tasks.reminderOfDebt(debt.id);
      final promised = debt.promisedOn;
      final today = _controller.today;
      String money(double amount) => shownMoney(amount, debt.currency);
      return ListPage(
        title: debt.person,
        actions: _barButtons(
          onEdit: () => showFinanceSheet<void>(
            context,
            (_) => DebtSheet(tools: widget.tools, debt: debt),
          ),
          // A part of a bill goes with the bill.
          onDelete: bill != null || _controller.isSaving
              ? null
              : () => _delete(debt),
        ),
        button: debt.isSettled
            ? null
            : MainButton(
                key: const Key('debt_pay'),
                label: debt.isLent
                    ? tr('Record what was paid back', 'Catat pembayaran')
                    : tr('Record what I paid back', 'Catat pembayaran saya'),
                onPressed: () => showFinanceSheet<void>(
                  context,
                  (_) => PaymentSheet(tools: widget.tools, debt: debt),
                ),
              ),
        children: [
          Fact(
            debt.isSettled ? tr('Paid', 'Lunas') : money(debt.remaining),
            debt.isSettled
                ? tr(
                    '${money(debt.amount)} in all',
                    'Semuanya ${money(debt.amount)}',
                  )
                : debt.isLent
                ? tr(
                    'still to come back, of ${money(debt.amount)}',
                    'belum kembali, dari ${money(debt.amount)}',
                  )
                : tr(
                    'still to pay back, of ${money(debt.amount)}',
                    'belum Anda bayar, dari ${money(debt.amount)}',
                  ),
            isLead: true,
          ),
          if (debt.paid > 0)
            QuietBar(
              part: debt.paid / debt.amount,
              color: context.jarvis.semanticSuccess,
            ),
          AppCard(
            children: [
              if (bill != null)
                ValueRow(
                  key: const Key('debt_bill'),
                  icon: LucideIcons.users,
                  label: tr('Bill', 'Patungan'),
                  value: bill.title,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          BillScreen(tools: widget.tools, billId: bill.id),
                    ),
                  ),
                )
              else if (debt.note.isNotEmpty)
                ValueRow(
                  icon: LucideIcons.textAlignStart,
                  label: tr('What for', 'Untuk'),
                  value: debt.note,
                ),
              ValueRow(
                icon: LucideIcons.calendar,
                label: tr('Date', 'Tanggal'),
                value: formatDay(debt.occurredOn, now: today),
              ),
              if (promised != null)
                ValueRow(
                  icon: LucideIcons.handshake,
                  label: tr('Promised for', 'Janji kembali'),
                  value: formatDay(promised, now: today),
                  valueColor: !debt.isSettled && promised.isBefore(today)
                      ? context.jarvis.semanticWarning
                      : null,
                ),
              if (reminder != null)
                ValueRow(
                  icon: LucideIcons.bell,
                  label: tr('Reminder', 'Pengingat'),
                  value:
                      '${formatShortDay(reminder.nextTime.toLocal())}, '
                      '${formatTime(reminder.nextTime)}',
                ),
              ValueRow(
                icon: LucideIcons.wallet,
                label: tr('In a wallet', 'Di dompet'),
                value: debt.hasTransaction
                    ? tr('Recorded', 'Tercatat')
                    : tr('Not recorded', 'Tidak dicatat'),
              ),
            ],
          ),
          if (debt.payments.isNotEmpty)
            AppCard(
              isPlain: true,
              title: tr('Paid back', 'Pembayaran'),
              trailing: MutedText(money(debt.paid)),
              children: [
                for (final payment in debt.payments)
                  AppRow(
                    key: Key('payment_${payment.id}'),
                    padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                    title: money(payment.amount),
                    subtitle: [
                      daysAgo(today, payment.paidOn),
                      if (payment.hasTransaction)
                        tr('in a wallet', 'tercatat di dompet'),
                    ].join(' · '),
                    keepsTrailing: true,
                    trailing: IconButton(
                      key: Key('payment_delete_${payment.id}'),
                      tooltip: tr('Delete payment', 'Hapus pembayaran'),
                      onPressed: _controller.isSaving
                          ? null
                          : () => _deletePayment(debt, payment),
                      icon: const Icon(LucideIcons.trash2, size: 18),
                    ),
                  ),
              ],
            ),
        ],
      );
    },
  );
}

/// A split bill with the part of everybody.
class BillScreen extends StatefulWidget {
  const BillScreen({super.key, required this.tools, required this.billId});

  final DebtTools tools;
  final String billId;

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  DebtsController get _controller => widget.tools.debts;

  Future<void> _delete(BillItem bill, List<DebtItem> shares) async {
    var transactions = bill.hasTransaction ? 1 : 0;
    for (final share in shares) {
      transactions += share.hasTransaction ? 1 : 0;
      transactions += share.payments
          .where((payment) => payment.hasTransaction)
          .length;
    }
    final withTransactions = await askToDelete(
      context,
      title: tr('Delete this bill?', 'Hapus patungan ini?'),
      message: tr(
        '“${bill.title}” with the parts of everybody and what they paid '
            'cannot be brought back.',
        '“${bill.title}” beserta bagian semua orang dan pembayarannya tidak '
            'bisa dikembalikan.',
      ),
      transactions: transactions,
    );
    if (withTransactions == null || !mounted) {
      return;
    }
    if (await _controller.removeBill(
      bill.id,
      withTransactions: withTransactions,
    )) {
      if (mounted) {
        Navigator.of(context).pop();
      }
    } else if (mounted) {
      _say(context, _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_controller, amountsHidden]),
    builder: (context, _) {
      final bill = _controller.billById(widget.billId);
      if (bill == null) {
        return _gonePage(
          tr('This bill no longer exists.', 'Patungan ini sudah tidak ada.'),
        );
      }
      final shares = _controller.debts!.sharesOf(bill.id);
      return ListPage(
        title: bill.title,
        actions: _barButtons(
          onDelete: _controller.isSaving ? null : () => _delete(bill, shares),
        ),
        children: [
          Fact(
            shownMoney(bill.total, bill.currency),
            '${tr('paid by you', 'Anda yang membayar')} · '
            '${formatDay(bill.occurredOn, now: _controller.today)}',
            isLead: true,
          ),
          AppCard(
            isPlain: true,
            title: tr('Parts', 'Bagian'),
            children: [
              AppRow(
                leading: PersonMark(tr('You', 'Anda')),
                title: tr('You', 'Anda'),
                subtitle: bill.hasTransaction
                    ? tr('counts as spending', 'dihitung pengeluaran')
                    : null,
                trailing: MutedText(shownMoney(bill.ownAmount, bill.currency)),
              ),
              for (final share in shares)
                DebtRow(tools: widget.tools, debt: share),
            ],
          ),
        ],
      );
    },
  );
}
