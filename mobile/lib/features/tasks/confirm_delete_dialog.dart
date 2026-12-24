import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Asks before deleting; [kind] is what the item is, [name] its title.
Future<bool> confirmDelete(
  BuildContext context, {
  required String kind,
  required String name,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Delete $kind?'),
      content: Text(
        '"$name" will be deleted. This cannot be undone.',
        maxLines: 5,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        TextButton(
          key: const Key('confirm_delete_cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          key: const Key('confirm_delete_button'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: dialogContext.jarvis.semanticDanger,
          ),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
