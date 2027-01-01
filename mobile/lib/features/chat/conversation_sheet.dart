import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'chat_controller.dart';

/// A conversation has the title of the server until its first message names it.
String? conversationTitle(ConversationSummary? conversation) =>
    conversation?.title == 'New Conversation'
    ? tr('New conversation', 'Percakapan baru')
    : conversation?.title;

/// The conversations by age, to open, find, rename or delete one.
Future<void> showConversationSheet(
  BuildContext context,
  ChatController controller,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(child: _ConversationSheet(controller: controller)),
  ),
);

class _ConversationSheet extends StatefulWidget {
  const _ConversationSheet({required this.controller});

  final ChatController controller;

  @override
  State<_ConversationSheet> createState() => _ConversationSheetState();
}

class _ConversationSheetState extends State<_ConversationSheet> {
  final _words = TextEditingController();
  Timer? _wait;

  /// Counts the searches, so that a late answer does not replace a newer one.
  int _search = 0;
  List<ConversationSummary>? _found;
  bool _hasFailed = false;

  bool get _isSearching => _words.text.trim().isNotEmpty;

  @override
  void dispose() {
    _wait?.cancel();
    _words.dispose();
    super.dispose();
  }

  void _onWords(String _) {
    _wait?.cancel();
    _search++;
    setState(() {
      _found = null;
      _hasFailed = false;
    });
    if (_isSearching) {
      _wait = Timer(const Duration(milliseconds: 300), _find);
    }
  }

  Future<void> _find() async {
    final search = ++_search;
    List<ConversationSummary>? found;
    try {
      found = await widget.controller.searchConversations(_words.text.trim());
    } catch (_) {
      // Told below.
    }
    if (mounted && search == _search) {
      setState(() {
        _found = found;
        _hasFailed = found == null;
      });
    }
  }

  Future<void> _rename(ConversationSummary item) async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(title: conversationTitle(item)!),
    );
    if (title != null) {
      await widget.controller.renameConversation(item.id, title);
      if (_isSearching && mounted) {
        await _find();
      }
    }
  }

  Future<void> _delete(ConversationSummary item) async {
    if (await confirmDelete(
      context,
      kind: tr('conversation', 'percakapan'),
      name: conversationTitle(item)!,
    )) {
      await widget.controller.deleteConversation(item.id);
      if (_isSearching && mounted) {
        await _find();
      }
    }
  }

  static String _ageOf(ConversationSummary item) {
    final used = (item.lastMessageAt ?? item.createdAt).toLocal();
    final now = DateTime.now();
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(used.year, used.month, used.day)).inDays;
    return switch (days) {
      <= 0 => tr('Today', 'Hari ini'),
      1 => tr('Yesterday', 'Kemarin'),
      < 7 => tr('Last 7 days', '7 hari terakhir'),
      < 30 => tr('Last 30 days', '30 hari terakhir'),
      _ => tr('Older', 'Lebih lama'),
    };
  }

  Widget _row(ConversationSummary item) {
    final tokens = context.jarvis;
    final isOpen = item.id == widget.controller.activeConversation?.id;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: isOpen,
      title: Text(
        conversationTitle(item)!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
          color: isOpen ? tokens.brandAccent : tokens.textPrimary,
        ),
      ),
      trailing: PopupMenuButton<Future<void> Function(ConversationSummary)>(
        key: Key('conversation_menu_${item.id}'),
        tooltip: tr('Options', 'Pilihan'),
        icon: Icon(
          LucideIcons.ellipsisVertical,
          size: 20,
          color: tokens.textMuted,
        ),
        onSelected: (act) => act(item),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _rename,
            child: Text(tr('Rename', 'Ganti nama')),
          ),
          PopupMenuItem(value: _delete, child: Text(tr('Delete', 'Hapus'))),
        ],
      ),
      onTap: () {
        Navigator.of(context).pop();
        widget.controller.selectConversation(item.id);
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final textTheme = Theme.of(context).textTheme;
      final muted = textTheme.bodySmall?.copyWith(
        color: context.jarvis.textMuted,
      );
      final shown = _isSearching ? _found : controller.conversations;
      final isLoading = _isSearching
          ? _found == null && !_hasFailed
          : controller.isLoadingConversations &&
                controller.conversations.isEmpty;
      final hasMore = !_isSearching && controller.hasMoreConversations;
      String? age;
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    tr('Conversations', 'Percakapan'),
                    textScaler: MediaQuery.textScalerOf(
                      context,
                    ).clamp(maxScaleFactor: 1.3),
                    style: textTheme.titleLarge,
                  ),
                ),
              ),
              TextButton(
                onPressed: controller.isReplying
                    ? null
                    : () {
                        Navigator.of(context).pop();
                        controller.createNewConversation();
                      },
                child: Text(tr('New', 'Buat baru')),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('conversation_search'),
            controller: _words,
            onChanged: _onWords,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(LucideIcons.search, size: 20),
              hintText: tr('Search conversations', 'Cari percakapan'),
            ),
          ),
          const SizedBox(height: 8),
          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
            )
          else if (_isSearching && _hasFailed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                tr(
                  'The search failed. Try again.',
                  'Pencarian gagal. Coba lagi.',
                ),
                style: muted,
              ),
            )
          else if (shown!.isEmpty && !hasMore)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                _isSearching
                    ? tr('Nothing found.', 'Tidak ditemukan.')
                    : tr(
                        'No conversations yet. Start a new chat.',
                        'Belum ada percakapan.',
                      ),
                style: muted,
              ),
            )
          else
            for (final item in shown) ...[
              if (_ageOf(item) case final its when its != age) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(age = its, style: muted),
                ),
              ],
              _row(item),
            ],
          if (hasMore) ...[
            if (controller.moreConversationsError case final error?)
              Text(error, style: muted),
            TextButton(
              key: const Key('conversations_load_more'),
              onPressed: controller.isLoadingMoreConversations
                  ? null
                  : controller.loadMoreConversations,
              child: Text(tr('Show more', 'Tampilkan lagi')),
            ),
          ],
        ],
      );
    },
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.title});

  final String title;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _title = TextEditingController(text: widget.title);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _save() {
    final title = _title.text.trim();
    if (title.isNotEmpty) {
      Navigator.of(context).pop(title);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Rename the conversation', 'Ganti nama percakapan')),
    content: TextField(
      key: const Key('conversation_title_field'),
      controller: _title,
      autofocus: true,
      maxLength: 255,
      decoration: const InputDecoration(counterText: ''),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(tr('Cancel', 'Batal')),
      ),
      TextButton(
        key: const Key('conversation_title_save'),
        onPressed: _save,
        child: Text(tr('Save', 'Simpan')),
      ),
    ],
  );
}
