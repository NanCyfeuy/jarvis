import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/new_id.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart';
import '../finance/wallet_choice.dart';
import 'debt_labels.dart';
import 'debt_sheets.dart';

/// Currencies that are not split below one unit, as on the server.
const _wholeCurrencies = {'IDR', 'JPY', 'KRW', 'VND'};

/// What each of [people] pays, the user among them, and what the user pays.
/// The others pay the same, rounded down; the user carries the rest.
({double each, double own}) splitEvenly(
  double total,
  int people,
  String currency,
) {
  final unit = _wholeCurrencies.contains(currency) ? 1 : 100;
  final cents = (total * 100).round();
  final each = cents * unit ~/ (people * 100) * (100 ~/ unit);
  return (each: each / 100, own: (cents - each * (people - 1)) / 100);
}

/// Splits a bill that the user paid. The parts of the others become debts.
class SplitBillSheet extends StatefulWidget {
  const SplitBillSheet({super.key, required this.tools});

  final DebtTools tools;

  @override
  State<SplitBillSheet> createState() => _SplitBillSheetState();
}

class _Share {
  _Share(this.name);

  final String name;
  final TextEditingController amount = TextEditingController();
}

class _SplitBillSheetState extends State<SplitBillSheet> {
  static const _maxPeople = 50;

  final TextEditingController _total = TextEditingController();
  final TextEditingController _title = TextEditingController();
  final TextEditingController _name = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  final RequestId _requestId = RequestId();
  final List<_Share> _shares = [];

  /// Shares that were taken away. Their fields may still be on the screen.
  final List<_Share> _removed = [];
  bool _isEven = true;
  late DateTime _day = _today;
  String? _walletId;
  String? _error;
  bool _isSaving = false;

  DateTime get _today => widget.tools.debts.today;

  @override
  void dispose() {
    _total.dispose();
    _title.dispose();
    _name.dispose();
    _nameFocus.dispose();
    for (final share in [..._shares, ..._removed]) {
      share.amount.dispose();
    }
    super.dispose();
  }

  String get _currency =>
      widget.tools.finance.wallets
          .where((wallet) => wallet.id == _walletId)
          .firstOrNull
          ?.currency ??
      widget.tools.finance.defaultCurrency;

  bool _isListed(String name) =>
      _shares.any((share) => share.name.toLowerCase() == name.toLowerCase());

  /// False when the name in the field cannot be added.
  bool _add(String text) {
    final name = text.trim();
    if (name.isEmpty) {
      return true;
    }
    final problem = _isListed(name)
        ? tr('$name is already in.', '$name sudah ada di daftar.')
        : _shares.length >= _maxPeople
        ? tr(
            'A bill can be split with $_maxPeople people at most.',
            'Tagihan bisa dibagi dengan paling banyak $_maxPeople orang.',
          )
        : null;
    setState(() {
      _error = problem;
      if (problem == null) {
        _shares.add(_Share(name));
        _name.clear();
      }
    });
    return problem == null;
  }

  void _remove(_Share share) => setState(() {
    _shares.remove(share);
    _removed.add(share);
  });

  /// What is left for the user when everybody has an own amount. Null while an
  /// amount cannot be read.
  double? _ownPart(double total) {
    var cents = (total * 100).round();
    for (final share in _shares) {
      final amount = parseAmount(share.amount.text);
      if (amount == null || amount <= 0) {
        return null;
      }
      cents -= (amount * 100).round();
    }
    return cents / 100;
  }

  Future<void> _save() async {
    if (_isSaving || !_add(_name.text)) {
      return;
    }
    final total = parseAmount(_total.text);
    final title = _title.text.trim();
    final own = total == null || _isEven ? null : _ownPart(total);
    final problem = total == null || total <= 0
        ? tr('Enter the whole bill.', 'Isi jumlah seluruh tagihannya.')
        : title.isEmpty
        ? tr('Write what the bill is for.', 'Tulis tagihan apa ini.')
        : _shares.isEmpty
        ? tr('Add who shares the bill.', 'Tambahkan siapa yang ikut.')
        : _isEven && splitEvenly(total, _shares.length + 1, _currency).each <= 0
        ? tr(
            'The bill is too small for so many people.',
            'Tagihannya terlalu kecil untuk orang sebanyak ini.',
          )
        : _isEven
        ? null
        : own == null
        ? tr('Enter the amount of everybody.', 'Isi bagian setiap orang.')
        : own < 0
        ? tr(
            'The parts are ${formatMoney(-own, _currency)} more than the bill.',
            'Jumlah bagiannya ${formatMoney(-own, _currency)} lebih dari '
                'tagihannya.',
          )
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final fields = <String, dynamic>{
      'title': title,
      'total': total,
      'shares': [
        for (final share in _shares)
          {
            'person': share.name,
            if (!_isEven) 'amount': parseAmount(share.amount.text),
          },
      ],
      if (!_isEven) 'own_amount': own,
      'occurred_on': dateOnly(_day),
      'wallet_id': _walletId,
    };
    fields['id'] = _requestId.of(fields);
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final isSaved = await widget.tools.debts.splitBill(fields);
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.tools.finance,
      _total,
      for (final share in _shares) share.amount,
    ]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final tokens = context.jarvis;
    final names = widget.tools.debts.people
        .where((name) => !_isListed(name))
        .take(8)
        .toList();
    return SheetBody(
      title: tr('Split a bill', 'Bagi tagihan'),
      error: _error,
      button: SaveButton(
        key: const Key('bill_save'),
        isSaving: _isSaving,
        onPressed: _save,
      ),
      children: [
        AmountInput(
          fieldKey: const Key('bill_total'),
          controller: _total,
          currency: _currency,
          label: tr(
            'The whole bill, paid by you',
            'Seluruh tagihan, Anda yang bayar',
          ),
          autofocus: true,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('bill_title'),
          controller: _title,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: sheetInput(context, tr('What for', 'Untuk apa')),
        ),
        FieldLabel(tr('Split with', 'Dibagi dengan')),
        for (final share in _shares) _buildShare(context, share),
        TextField(
          key: const Key('bill_name'),
          controller: _name,
          focusNode: _nameFocus,
          maxLength: 100,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: sheetInput(context, tr('Name', 'Nama')).copyWith(
            suffixIcon: IconButton(
              key: const Key('bill_add'),
              tooltip: tr('Add', 'Tambah'),
              onPressed: () => _add(_name.text),
              icon: Icon(LucideIcons.plus, color: tokens.brandAccent),
            ),
          ),
          onSubmitted: (text) {
            if (_add(text)) {
              _nameFocus.requestFocus();
            }
          },
        ),
        if (names.isNotEmpty) ...[
          const SizedBox(height: 4),
          ChipLine(
            children: [
              for (final name in names)
                OptionChip(
                  key: Key('bill_person_$name'),
                  label: name,
                  selected: false,
                  onSelected: () => _add(name),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        SegmentBar(
          segments: [
            (
              key: const Key('bill_even'),
              label: tr('Equal parts', 'Sama rata'),
            ),
            (
              key: const Key('bill_uneven'),
              label: tr('Own amounts', 'Beda-beda'),
            ),
          ],
          selected: _isEven ? 0 : 1,
          onSelect: (index) => setState(() => _isEven = index == 0),
        ),
        const SizedBox(height: 10),
        Text(_describeParts(), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        AppCard(
          children: [
            ValueRow(
              key: const Key('bill_day'),
              icon: LucideIcons.calendar,
              label: tr('Date', 'Tanggal'),
              value: formatDay(_day, now: _today),
              onTap: () async {
                final picked = await pickDebtDay(context, _day, last: _today);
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
          subtitle: tr(
            'The whole bill goes out of it. Only your part counts as spending',
            'Seluruh tagihan keluar. Hanya bagian Anda yang dihitung '
                'pengeluaran',
          ),
          onChanged: (id) => setState(() => _walletId = id),
        ),
      ],
    );
  }

  Widget _buildShare(BuildContext context, _Share share) => Padding(
    key: ObjectKey(share),
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      spacing: 12,
      children: [
        PersonMark(share.name),
        Expanded(
          child: Text(
            share.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        ),
        if (!_isEven)
          Expanded(
            child: TextField(
              key: Key('bill_amount_${share.name}'),
              controller: share.amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [AmountFormatter(_currency)],
              decoration: sheetInput(context, tr('Amount', 'Jumlah')),
            ),
          ),
        IconButton(
          key: Key('bill_remove_${share.name}'),
          tooltip: tr('Remove ${share.name}', 'Keluarkan ${share.name}'),
          onPressed: () => _remove(share),
          icon: const Icon(LucideIcons.x, size: 18),
        ),
      ],
    ),
  );

  /// Who pays how much, and who carries what cannot be divided.
  String _describeParts() {
    final total = parseAmount(_total.text);
    if (total == null || total <= 0 || _shares.isEmpty) {
      return _isEven
          ? tr(
              'Everybody pays the same, you too. What cannot be divided is '
                  'yours.',
              'Semua membayar sama, termasuk Anda. Sisa yang tidak habis '
                  'dibagi menjadi bagian Anda.',
            )
          : tr(
              'Enter the part of each person. The rest is yours.',
              'Isi bagian setiap orang. Sisanya bagian Anda.',
            );
    }
    String money(double amount) => formatMoney(amount, _currency);
    if (!_isEven) {
      final own = _ownPart(total);
      return own == null
          ? tr(
              'Enter the part of each person. The rest is yours.',
              'Isi bagian setiap orang. Sisanya bagian Anda.',
            )
          : own < 0
          ? tr(
              'The parts are ${money(-own)} more than the bill.',
              'Jumlah bagiannya ${money(-own)} lebih dari tagihannya.',
            )
          : tr('Your part is ${money(own)}.', 'Bagian Anda ${money(own)}.');
    }
    final parts = splitEvenly(total, _shares.length + 1, _currency);
    final rest = parts.own - parts.each;
    return rest < 0.005
        ? tr(
            '${money(parts.each)} each, you too.',
            '${money(parts.each)} seorang, termasuk Anda.',
          )
        : tr(
            '${money(parts.each)} each. Your part is ${money(parts.own)}, as '
                '${money(rest)} cannot be divided.',
            '${money(parts.each)} seorang. Bagian Anda ${money(parts.own)}, '
                'karena ${money(rest)} tidak habis dibagi.',
          );
  }
}
