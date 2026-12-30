import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/subscription_models.dart';
import '../../core/utils/new_id.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../finance/activity_widgets.dart';
import '../finance/finance_controller.dart';
import '../finance/finance_ui.dart';
import '../finance/wallet_choice.dart';
import 'subscription_labels.dart';
import 'subscriptions_controller.dart';

/// What the pages of the subscriptions work with.
typedef SubscriptionTools = ({
  SubscriptionsController subscriptions,
  FinanceController finance,
});

/// Writes a subscription down, or edits [item].
class SubscriptionSheet extends StatefulWidget {
  const SubscriptionSheet({super.key, required this.tools, this.item});

  final SubscriptionTools tools;
  final SubscriptionItem? item;

  @override
  State<SubscriptionSheet> createState() => _SubscriptionSheetState();
}

class _SubscriptionSheetState extends State<SubscriptionSheet> {
  late final TextEditingController _amount = TextEditingController(
    text: _item == null ? '' : amountText(_item!.amount),
  );
  late final TextEditingController _name = TextEditingController(
    text: _item?.name ?? '',
  );
  late final TextEditingController _interval = TextEditingController(
    text: '${_item?.interval ?? 1}',
  );
  final RequestId _requestId = RequestId();
  late String _frequency = _item?.frequency ?? 'monthly';
  late DateTime _day = _item?.nextDueOn ?? _today;
  late int? _remindDays = _item == null ? 1 : _item!.remindDays;
  late String _category = _item?.category ?? 'bills';
  late String? _walletId = _item?.walletId;
  String? _error;
  bool _isSaving = false;

  SubscriptionItem? get _item => widget.item;
  SubscriptionsController get _controller => widget.tools.subscriptions;
  FinanceController get _finance => widget.tools.finance;
  DateTime get _today => _controller.today;

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final first = DateTime(_today.year - 1, _today.month, _today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(first) ? first : _day,
      firstDate: first,
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() => _day = picked);
    }
  }

  Future<void> _pickRemind() async {
    final picked = await pickOption(context, remindChoices, _remindDays ?? -1);
    if (picked != null && mounted) {
      setState(() => _remindDays = picked < 0 ? null : picked);
    }
  }

  Future<void> _pickCategory() async {
    final picked = await pickOption(context, {
      for (final category in _finance.categories)
        if (category.kind != 'income') category.key: category.name,
    }, _category);
    if (picked != null && mounted) {
      setState(() => _category = picked);
    }
  }

  Future<void> _save() async {
    if (_isSaving) {
      return;
    }
    final item = _item;
    final kept = item != null && _amount.text == amountText(item.amount);
    final amount = kept ? item.amount : parseAmount(_amount.text);
    final name = _name.text.trim();
    final interval = int.tryParse(_interval.text) ?? 0;
    final problem = amount == null || amount <= 0
        ? tr(
            'Enter an amount above zero, for example 45000 or 12.50.',
            'Isi jumlah lebih dari nol, misalnya 45.000 atau 12,50.',
          )
        : name.isEmpty
        ? tr('Write what it is.', 'Tulis nama langganannya.')
        : interval < 1 || interval > 365
        ? tr(
            'The number of periods must be from 1 to 365.',
            'Jarak pengulangannya harus 1 sampai 365.',
          )
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final walletId = _walletId ?? firstWalletId(_finance);
    final fields = <String, dynamic>{
      if (item == null || name != item.name) 'name': name,
      if (!kept) 'amount': amount,
      if (_frequency != item?.frequency) 'frequency': _frequency,
      if (interval != item?.interval) 'interval': interval,
      // Without a change the day stays that of the 31st in a short month.
      if (item?.nextDueOn != _day) 'next_due_on': dateOnly(_day),
      if (walletId != null && walletId != item?.walletId) 'wallet_id': walletId,
      if (_category != item?.category) 'category': _category,
      if (item == null || _remindDays != item.remindDays)
        'remind_days': _remindDays,
    };
    if (item == null) {
      fields['id'] = _requestId.of(fields);
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final isSaved =
        fields.isEmpty || await _controller.save(fields, id: item?.id);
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
      _error = _controller.errorMessage;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _finance,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final walletId = _walletId ?? firstWalletId(_finance);
    return SheetBody(
      title: _item == null
          ? tr('New subscription', 'Langganan baru')
          : tr('Edit subscription', 'Ubah langganan'),
      error: _error,
      button: SaveButton(
        key: const Key('subscription_save'),
        isSaving: _isSaving,
        onPressed: _save,
      ),
      children: [
        AmountInput(
          fieldKey: const Key('subscription_amount'),
          controller: _amount,
          currency:
              _finance.walletById(walletId)?.currency ??
              _item?.currency ??
              _finance.defaultCurrency,
          autofocus: _item == null,
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('subscription_name'),
          controller: _name,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: sheetInput(context, tr('Name', 'Nama')),
        ),
        FieldLabel(tr('How often', 'Seberapa sering')),
        ChipLine(
          children: [
            for (final (key, label) in [
              ('monthly', tr('Monthly', 'Bulanan')),
              ('yearly', tr('Yearly', 'Tahunan')),
              ('weekly', tr('Weekly', 'Mingguan')),
              ('daily', tr('Daily', 'Harian')),
            ])
              OptionChip(
                key: Key('subscription_$key'),
                label: label,
                selected: _frequency == key,
                onSelected: () => setState(() => _frequency = key),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('subscription_interval'),
          controller: _interval,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          decoration:
              sheetInput(
                context,
                tr('Repeat every', 'Ulangi setiap'),
                hint: '1',
              ).copyWith(
                suffixText: switch (_frequency) {
                  'daily' => tr('days', 'hari'),
                  'weekly' => tr('weeks', 'minggu'),
                  'yearly' => tr('years', 'tahun'),
                  _ => tr('months', 'bulan'),
                },
              ),
        ),
        const SizedBox(height: 12),
        AppCard(
          children: [
            ValueRow(
              key: const Key('subscription_day'),
              icon: LucideIcons.calendar,
              label: tr('Next date', 'Tanggal berikutnya'),
              value: formatDay(_day, now: _today),
              onTap: _pickDay,
            ),
            ValueRow(
              key: const Key('subscription_remind'),
              icon: LucideIcons.bell,
              label: tr('Reminder', 'Pengingat'),
              value: remindLabel(_remindDays),
              onTap: _pickRemind,
            ),
            ValueRow(
              key: const Key('subscription_category'),
              icon: LucideIcons.shapes,
              label: tr('Category', 'Kategori'),
              value: categoryFor(_finance.categories, _category).name,
              onTap: _finance.categories.isEmpty ? null : _pickCategory,
            ),
          ],
        ),
        FieldLabel(tr('Paid from', 'Dibayar dari')),
        WalletChips(
          controller: _finance,
          selectedId: walletId,
          onSelected: (id) => setState(() => _walletId = id),
        ),
      ],
    );
  }
}
