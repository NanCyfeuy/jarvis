import '../l10n.dart';
import 'currency_formatter.dart';
import 'moods.dart';

String _text(Object? value) => value?.toString().trim() ?? '';

String _day(Object? value) {
  final day = DateTime.tryParse(_text(value));
  return day == null ? '' : formatShortDay(day);
}

/// What the assistant did, or wants to do, in the words of the feature. Null
/// for other actions.
String? featureActionTitle(String actionType, Map<String, dynamic> payload) {
  final currency = _text(payload['currency']);
  String money(String key) => formatFinanceNumber(payload[key], currency);
  final person = _text(payload['debt_person'] ?? payload['person']);
  final isBorrowed =
      (payload['debt_direction'] ?? payload['direction']) == 'borrowed';
  switch (actionType) {
    case 'create_debt':
      return isBorrowed
          ? tr(
              'You owe $person ${money('amount')}',
              'Anda berutang ${money('amount')} ke $person',
            )
          : tr(
              '$person owes you ${money('amount')}',
              '$person berutang ${money('amount')} ke Anda',
            );
    case 'record_debt_payment':
      return isBorrowed
          ? tr(
              'You paid $person back ${money('amount')}',
              'Anda membayar ${money('amount')} ke $person',
            )
          : tr(
              '$person paid back ${money('amount')}',
              '$person membayar ${money('amount')}',
            );
    case 'split_bill':
      final shares = payload['shares'];
      final people = (shares is List ? shares.length : 0) + 1;
      final title = _text(payload['title']);
      return tr(
        '$title, ${money('total')} split by $people',
        '$title, ${money('total')} dibagi $people',
      );
    case 'delete_debt':
      return tr('Delete the debt of $person', 'Hapus utang $person');
    case 'log_water':
      final glasses = (payload['glasses'] as num?)?.toInt() ?? 1;
      return tr(
        '$glasses ${glasses == 1 ? 'glass' : 'glasses'} of water',
        '$glasses gelas air',
      );
    case 'log_sleep':
      return tr(
        'Asleep ${_text(payload['start'])} – ${_text(payload['end'])}',
        'Tidur ${_text(payload['start'])} – ${_text(payload['end'])}'
            .replaceAll(':', '.'),
      );
    case 'log_weight':
      return tr(
        'Weight ${_text(payload['kg'])} kg',
        'Berat ${_text(payload['kg']).replaceFirst('.', ',')} kg',
      );
    case 'write_journal':
      final day = _day(payload['day']);
      return day.isEmpty
          ? tr('Journal of today', 'Jurnal hari ini')
          : tr('Journal of $day', 'Jurnal $day');
    case 'create_subscription':
      final name = _text(payload['name']);
      return tr(
        '$name, ${money('amount')}',
        '$name, ${money('amount')}',
      );
    case 'mark_subscription':
      final name = _text(payload['subscription_name']);
      return switch (payload['action']) {
        'paid' => tr(
          '$name paid, ${money('amount')}',
          '$name dibayar, ${money('amount')}',
        ),
        'skipped' => tr('Skip $name once', 'Lewati $name sekali'),
        'paused' => tr('Pause $name', 'Jeda $name'),
        'resumed' => tr('Continue $name', 'Lanjutkan $name'),
        _ => tr('$name is still used', '$name masih dipakai'),
      };
  }
  return null;
}

/// What the card of such an action says below its title. Null for others.
String? featureActionDetail(String actionType, Map<String, dynamic> payload) {
  final currency = _text(payload['currency']);
  final wallet = _text(payload['wallet_name']);
  final parts = switch (actionType) {
    'create_debt' || 'record_debt_payment' || 'split_bill' => [
      _text(payload['note']),
      if (payload['shares'] case final List shares)
        [
          for (final share in shares.whereType<Map>())
            [
              _text(share['person']),
              if (share['amount'] != null)
                formatFinanceNumber(share['amount'], currency),
            ].join(' '),
        ].join(', '),
      if (_day(payload['promised_on']) case final day when day.isNotEmpty)
        tr('promised for $day', 'janji $day'),
      if (wallet.isNotEmpty) tr('recorded in $wallet', 'dicatat di $wallet'),
    ],
    'log_sleep' || 'log_weight' => [_day(payload['day'])],
    'write_journal' => [
      if (payload['mood'] case final int mood) moodLabel(mood),
      _text(payload['text']),
    ],
    'create_subscription' => [
      everyPeriod(
        _text(payload['frequency']),
        (payload['interval'] as num?)?.toInt() ?? 1,
      ),
      if (_day(payload['next_due_on']) case final day when day.isNotEmpty)
        tr('next on $day', 'berikutnya $day'),
      if (wallet.isNotEmpty) tr('from $wallet', 'dari $wallet'),
    ],
    'mark_subscription' => [
      if (payload['action'] == 'paid' || payload['action'] == 'skipped')
        if (_day(payload['due_on']) case final day when day.isNotEmpty)
          tr('the one of $day', 'tagihan $day'),
    ],
    'delete_debt' => [
      if (payload['debt_remaining'] case final num left)
        left > 0
            ? tr(
                '${formatFinanceNumber(left, currency)} is still open',
                '${formatFinanceNumber(left, currency)} belum lunas',
              )
            : tr('it is paid', 'sudah lunas'),
      if (payload['transaction_count'] case final int count when count > 0)
        payload['delete_transactions'] == true
            ? tr(
                'its $count transactions in the wallets go too',
                '$count transaksinya di dompet ikut dihapus',
              )
            : tr(
                'its $count transactions in the wallets stay',
                '$count transaksinya di dompet dibiarkan',
              ),
      _text(payload['reason']),
    ],
    _ => null,
  };
  final text = parts?.where((part) => part.isNotEmpty).join(' · ');
  return text == null || text.isEmpty ? null : text;
}
