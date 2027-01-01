import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Asks what becomes of the [count] steps when the task [name] is deleted.
/// True deletes them too, false keeps them, and null deletes nothing.
Future<bool?> confirmDeleteWithSteps(
  BuildContext context, {
  required String name,
  required int count,
}) => showDialog<bool>(
  context: context,
  builder: (context) {
    final danger = TextButton.styleFrom(
      foregroundColor: context.jarvis.semanticDanger,
    );
    return AlertDialog(
      title: Text(tr('Delete task?', 'Hapus tugas?')),
      content: SingleChildScrollView(
        child: Text(
          tr(
            '“$name” has $count ${count == 1 ? 'step' : 'steps'}. Kept steps become tasks of their own. This cannot be undone.',
            '“$name” punya $count langkah. Langkah yang disimpan menjadi tugas sendiri. Ini tidak bisa dikembalikan.',
          ),
        ),
      ),
      actionsOverflowButtonSpacing: 4,
      actions: [
        TextButton(
          key: const Key('confirm_delete_cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel', 'Batal')),
        ),
        TextButton(
          key: const Key('confirm_delete_keep_steps'),
          onPressed: () => Navigator.of(context).pop(false),
          style: danger,
          child: Text(tr('Delete, keep steps', 'Hapus, simpan langkahnya')),
        ),
        TextButton(
          key: const Key('confirm_delete_with_steps'),
          onPressed: () => Navigator.of(context).pop(true),
          style: danger,
          child: Text(tr('Delete with steps', 'Hapus beserta langkahnya')),
        ),
      ],
    );
  },
);

/// Asks before deleting; [kind] is what the item is, [name] its title.
Future<bool> confirmDelete(
  BuildContext context, {
  required String kind,
  required String name,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(tr('Delete $kind?', 'Hapus $kind?')),
      content: Text(
        tr(
          '“$name” will be deleted. This cannot be undone.',
          '“$name” akan dihapus dan tidak bisa dikembalikan.',
        ),
        maxLines: 5,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        TextButton(
          key: const Key('confirm_delete_cancel'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(tr('Cancel', 'Batal')),
        ),
        TextButton(
          key: const Key('confirm_delete_button'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: dialogContext.jarvis.semanticDanger,
          ),
          child: Text(tr('Delete', 'Hapus')),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
