import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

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
                'in your wallets. Keep ${transactions == 1 ? 'it' : 'them'} and the balance stays as it '
                'is. Delete ${transactions == 1 ? 'it' : 'them'} too and the balance goes back, as if '
                'the money had never moved.', 'Ada $transactions transaksi di dompet untuk ini. Kalau '
                'dibiarkan, saldo tetap seperti sekarang. Kalau ikut dihapus, saldo kembali seolah '
                'uangnya tidak pernah berpindah.')}',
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
          child: Text(tr('Keep them, balance stays', 'Biarkan, saldo tetap')),
        ),
      TextButton(
        key: const Key('delete_everything'),
        onPressed: () => Navigator.of(context).pop(transactions > 0),
        style: TextButton.styleFrom(
          foregroundColor: context.jarvis.semanticDanger,
        ),
        child: Text(
          transactions > 0
              ? tr('Delete them, balance goes back', 'Hapus juga, saldo kembali')
              : tr('Delete', 'Hapus'),
        ),
      ),
    ],
  ),
);
