import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Asks before something is done. True when the user goes on.
Future<bool> askFirst(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool isLoss = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            key: const Key('confirm_cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('confirm_action'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: isLoss ? context.jarvis.semanticDanger : null,
            ),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
