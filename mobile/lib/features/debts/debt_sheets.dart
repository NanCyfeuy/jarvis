import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/debt_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/new_id.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_controller.dart';
import '../finance/finance_ui.dart';
import '../finance/wallet_choice.dart';
import '../profile/settings_page.dart';
import '../tasks/tasks_controller.dart';
import 'debts_controller.dart';

/// What the sheets of the debts work with.
typedef DebtTools = ({
  DebtsController debts,
  FinanceController finance,
  TasksController tasks,
});

String get _amountHint => tr(
  'Enter an amount above zero, for example 45000 or 12.50.',
  'Isi jumlah lebih dari nol, misalnya 45.000 atau 12,50.',
);

/// Null while nothing was picked.
Future<DateTime?> pickDebtDay(
  BuildContext context,
  DateTime initial, {
  DateTime? first,
  DateTime? last,
}) {
  final from = first ?? DateTime(2000);
  final until = last ?? DateTime(2100);
  return showDatePicker(
    context: context,
    initialDate: initial.isBefore(from)
        ? from
        : initial.isAfter(until)
        ? until
        : initial,
    firstDate: from,
    lastDate: until,
  );
}

/// The time on the promised day at which the reminder rings.
DateTime promiseAlarm(DateTime day) =>
    DateTime(day.year, day.month, day.day, 9);

/// Writes a debt down, or edits [debt].
class DebtSheet extends StatefulWidget {
  const DebtSheet({super.key, required this.tools, this.debt});

  final DebtTools tools;
  final DebtItem? debt;

  @override
  State<DebtSheet> createState() => _DebtSheetState();
}

class _DebtSheetState extends State<DebtSheet> {
  late final TextEditingController _amount;
  late final TextEditingController _person;
  late final TextEditingController _note;
  final RequestId _requestId = RequestId();
  late bool _isLent = _debt?.isLent ?? true;
  late DateTime _day;
  late DateTime? _promised = _debt?.promisedOn;

  /// Whether the phone rings on the promised day.
  late bool _reminds;
  String? _walletId;
  String? _error;
  bool _isSaving = false;

  DebtItem? get _debt => widget.debt;
  DebtsController get _debts => widget.tools.debts;
  TasksController get _tasks => widget.tools.tasks;

  @override
  void initState() {
    super.initState();
    final debt = _debt;
    _amount = TextEditingController(
      text: debt == null ? '' : amountText(debt.amount),
    );
    _person = TextEditingController(text: debt?.person ?? '');
    _note = TextEditingController(text: debt?.note ?? '');
    _day = debt?.occurredOn ?? _today;
    _reminds =
        debt?.promisedOn == null || _tasks.reminderOfDebt(debt!.id) != null;
  }

  DateTime get _today => _debts.today;

  @override
  void dispose() {
    _amount.dispose();
    _person.dispose();
    _note.dispose();
    super.dispose();
  }

  String get _currency {
    final wallet = widget.tools.finance.wallets
        .where((wallet) => wallet.id == _walletId)
        .firstOrNull;
    return _debt?.currency ??
        wallet?.currency ??
        widget.tools.finance.defaultCurrency;
  }

  bool get _canRemind {
    final promised = _promised;
    return promised != null && promiseAlarm(promised).isAfter(DateTime.now());
  }

  Future<void> _pickDay() async {
    final picked = await pickDebtDay(context, _day, last: _today);
    if (picked != null && mounted) {
      setState(() => _day = picked);
    }
  }

  Future<void> _pickPromise() async {
    final picked = await pickDebtDay(context, _promised ?? _today, first: _day);
    if (picked != null && mounted) {
      setState(() => _promised = picked);
    }
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final debt = _debt;
    final kept = debt != null && _amount.text == amountText(debt.amount);
    final amount = kept ? debt.amount : parseAmount(_amount.text);
    final person = _person.text.trim();
    final promised = _promised;
    final problem = amount == null || amount <= 0
        ? _amountHint
        : person.isEmpty
        ? tr('Write who it is.', 'Tulis siapa orangnya.')
        : promised != null && promised.isBefore(_day)
        ? tr(
            'The promised day is before the day of the debt.',
            'Hari yang dijanjikan ada sebelum hari utangnya.',
          )
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final fields = <String, dynamic>{
      'person': person,
      if (!kept) 'amount': amount,
      'note': _note.text.trim(),
      'occurred_on': dateOnly(_day),
      'promised_on': promised == null ? null : dateOnly(promised),
      if (debt == null) ...{
        'direction': _isLent ? 'lent' : 'borrowed',
        'wallet_id': _walletId,
      },
    };
    if (debt == null) {
      fields['id'] = _requestId.of(fields);
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final saved = await _debts.save(fields, id: debt?.id);
    if (saved == null) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = _debts.errorMessage;
        });
      }
      return;
    }
    final isReminded = await _setReminder(saved);
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      navigator.pop();
    }
    if (!isReminded) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'Saved, but the reminder was not set.',
              'Tersimpan, tetapi pengingatnya belum terpasang.',
            ),
          ),
        ),
      );
    }
  }

  /// Makes the reminder fit the promised day. False when that failed.
  Future<bool> _setReminder(DebtItem debt) async {
    final reminder = _tasks.reminderOfDebt(debt.id);
    if (!_canRemind || !_reminds || debt.isSettled) {
      return reminder == null || await _tasks.deleteReminder(reminder.id);
    }
    final time = promiseAlarm(debt.promisedOn!);
    // Without the amount, as notifications can be read by others.
    final title = debt.isLent
        ? tr(
            '${debt.person} promised to pay back today',
            '${debt.person} janji membayar hari ini',
          )
        : tr(
            'Pay back ${debt.person} today',
            'Bayar utang ke ${debt.person} hari ini',
          );
    if (reminder == null) {
      return await _tasks.createReminder(
            title: title,
            remindAt: time,
            debtId: debt.id,
          ) !=
          null;
    }
    if (reminder.title == title && reminder.nextTime.isAtSameMomentAs(time)) {
      return true;
    }
    return await _tasks.updateReminder(reminder.id, {
          'title': title,
          'remind_at': time.toUtc().toIso8601String(),
        }) !=
        null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tools.finance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final debt = _debt;
    final promised = _promised;
    final typed = _person.text.trim().toLowerCase();
    final people = _debts.people
        .where((name) => name.toLowerCase() != typed)
        .take(8)
        .toList();
    return SheetBody(
      title: debt == null
          ? tr('New debt', 'Catat utang')
          : tr('Edit debt', 'Ubah utang'),
      error: _error,
      button: SaveButton(
        key: const Key('debt_save'),
        isSaving: _isSaving,
        onPressed: _save,
      ),
      children: [
        if (debt == null) ...[
          SegmentBar(
            segments: [
              (
                key: const Key('debt_lent'),
                label: tr('I lent money', 'Dipinjam orang'),
              ),
              (
                key: const Key('debt_borrowed'),
                label: tr('I borrowed', 'Saya pinjam'),
              ),
            ],
            selected: _isLent ? 0 : 1,
            onSelect: (index) => setState(() => _isLent = index == 0),
          ),
          const SizedBox(height: 8),
        ],
        if (debt?.billId == null)
          AmountInput(
            fieldKey: const Key('debt_amount'),
            controller: _amount,
            currency: _currency,
            autofocus: debt == null,
          ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('debt_person'),
          controller: _person,
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          decoration: sheetInput(context, tr('Who', 'Siapa')),
          onChanged: (_) => setState(() {}),
        ),
        if (debt == null && people.isNotEmpty) ...[
          const SizedBox(height: 4),
          ChipLine(
            children: [
              for (final name in people)
                OptionChip(
                  key: Key('debt_person_$name'),
                  label: name,
                  selected: false,
                  onSelected: () => setState(() => _person.text = name),
                ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const Key('debt_note'),
          controller: _note,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          decoration: sheetInput(
            context,
            tr('What for (optional)', 'Untuk apa (boleh kosong)'),
          ),
        ),
        const SizedBox(height: 12),
        AppCard(
          children: [
            ValueRow(
              key: const Key('debt_day'),
              icon: LucideIcons.calendar,
              label: tr('Date', 'Tanggal'),
              value: formatDay(_day, now: _today),
              onTap: _pickDay,
            ),
            ValueRow(
              key: const Key('debt_promised'),
              icon: LucideIcons.handshake,
              label: tr('Promised for', 'Janji kembali'),
              value: promised == null
                  ? tr('No day', 'Tanpa hari')
                  : formatDay(promised, now: _today),
              onTap: _pickPromise,
              onClear: promised == null
                  ? null
                  : () => setState(() => _promised = null),
            ),
            if (_canRemind)
              SwitchRow(
                switchKey: const Key('debt_reminds'),
                title: tr('Remind me that day', 'Ingatkan hari itu'),
                subtitle: tr('At 9:00', 'Pukul 09.00'),
                value: _reminds,
                onChanged: (value) => setState(() => _reminds = value),
              ),
          ],
        ),
        if (debt == null) ...[
          const SizedBox(height: 12),
          WalletSwitch(
            controller: widget.tools.finance,
            walletId: _walletId,
            subtitle: _isLent
                ? tr(
                    'The money goes out of it, not as spending',
                    'Uangnya keluar, tidak dihitung pengeluaran',
                  )
                : tr(
                    'The money comes into it, not as income',
                    'Uangnya masuk, tidak dihitung pemasukan',
                  ),
            onChanged: (id) => setState(() => _walletId = id),
          ),
        ],
      ],
    );
  }
}

/// Writes down that a debt, or a part of it, was given back.
class PaymentSheet extends StatefulWidget {
  const PaymentSheet({super.key, required this.tools, required this.debt});

  final DebtTools tools;
  final DebtItem debt;

  @override
  State<PaymentSheet> createState() => _PaymentSheetState();
}

class _PaymentSheetState extends State<PaymentSheet> {
  late final String _all = amountText(widget.debt.remaining);
  late final TextEditingController _amount = TextEditingController(text: _all);
  final RequestId _requestId = RequestId();
  late DateTime _day = _today;
  String? _walletId;
  String? _error;
  bool _isSaving = false;

  DateTime get _today => widget.tools.debts.today;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final debt = widget.debt;
    final isAll = _amount.text == _all;
    final amount = isAll ? debt.remaining : parseAmount(_amount.text);
    if (amount == null || amount <= 0 || amount > debt.remaining) {
      setState(
        () => _error = amount != null && amount > debt.remaining
            ? tr(
                'Only ${formatMoney(debt.remaining, debt.currency)} is left.',
                'Sisanya tinggal '
                    '${formatMoney(debt.remaining, debt.currency)}.',
              )
            : _amountHint,
      );
      return;
    }
    final fields = <String, dynamic>{
      'amount': amount,
      'paid_on': dateOnly(_day),
      'wallet_id': _walletId,
    };
    fields['id'] = _requestId.of(fields);
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final isSaved = await widget.tools.debts.pay(debt.id, fields);
    if (!mounted) {
      return;
    }
    if (isSaved) {
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop();
      }
      return;
    }
    setState(() {
      _isSaving = false;
      _error = widget.tools.debts.errorMessage;
    });
  }

  @override
  Widget build(BuildContext context) {
    final debt = widget.debt;
    return SheetBody(
      title: debt.isLent
          ? tr('${debt.person} paid back', '${debt.person} membayar')
          : tr('Pay ${debt.person} back', 'Bayar ke ${debt.person}'),
      error: _error,
      button: SaveButton(
        key: const Key('payment_save'),
        isSaving: _isSaving,
        onPressed: _save,
      ),
      children: [
        AmountInput(
          fieldKey: const Key('payment_amount'),
          controller: _amount,
          currency: debt.currency,
        ),
        Text(
          tr(
            '${formatMoney(debt.remaining, debt.currency)} is left. '
                'A part of it is fine too.',
            'Sisanya ${formatMoney(debt.remaining, debt.currency)}. '
                'Sebagian juga boleh.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        AppCard(
          children: [
            ValueRow(
              key: const Key('payment_day'),
              icon: LucideIcons.calendar,
              label: tr('Date', 'Tanggal'),
              value: formatDay(_day, now: _today),
              onTap: () async {
                final picked = await pickDebtDay(
                  context,
                  _day,
                  first: debt.occurredOn,
                  last: _today,
                );
                if (picked != null && mounted) {
                  setState(() => _day = picked);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 12),
        WalletSwitch(
          controller: widget.tools.finance,
          walletId: _walletId,
          currency: debt.currency,
          subtitle: debt.isLent
              ? tr(
                  'The money comes into it, not as income',
                  'Uangnya masuk, tidak dihitung pemasukan',
                )
              : tr(
                  'The money goes out of it, not as spending',
                  'Uangnya keluar, tidak dihitung pengeluaran',
                ),
          onChanged: (id) => setState(() => _walletId = id),
        ),
      ],
    );
  }
}

/// Asks before something is deleted, and what happens with its [transactions].
/// Null when it stays; otherwise whether the transactions go too.
Future<bool?> askToDelete(
  BuildContext context, {
  required String title,
  required String message,
  required int transactions,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(title),
    content: Text(
      transactions == 0
          ? message
          : '$message ${tr('It has ${transactions == 1 ? 'a transaction' : '$transactions transactions'} '
                'in your wallets. Deleting ${transactions == 1 ? 'it' : 'them'} too '
                'changes the balance.', 'Ada $transactions transaksi di dompet untuk ini. Kalau ikut '
                'dihapus, saldonya berubah.')}',
    ),
    actionsOverflowDirection: VerticalDirection.down,
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('Cancel', 'Batal')),
      ),
      if (transactions > 0)
        TextButton(
          key: const Key('delete_keep_transactions'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr('Keep the transactions', 'Biarkan transaksinya')),
        ),
      TextButton(
        key: const Key('delete_everything'),
        onPressed: () => Navigator.of(context).pop(transactions > 0),
        style: TextButton.styleFrom(
          foregroundColor: context.jarvis.semanticDanger,
        ),
        child: Text(
          transactions > 0
              ? tr('Delete all of it', 'Hapus semuanya')
              : tr('Delete', 'Hapus'),
        ),
      ),
    ],
  ),
);
