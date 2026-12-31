import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';
import 'settings_page.dart';

const _categories = ['profile', 'persistent', 'contextual'];

String _categoryName(String category) => switch (category) {
  'profile' => tr('About you', 'Tentang Anda'),
  'persistent' => tr('Lasting', 'Tetap'),
  'contextual' => tr('For now', 'Sementara'),
  _ => category,
};

/// What JARVIS remembers about the user.
class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  late final _search = TextEditingController(
    text: widget.controller.memorySearchQuery,
  );

  @override
  void initState() {
    super.initState();
    widget.controller.loadMemories();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _edit([MemoryItem? item]) => showProfileSheet(
    context,
    (_) => _MemorySheet(controller: widget.controller, initial: item),
  );

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return SettingsPage(
      title: tr('Memory', 'Ingatan'),
      controller: controller,
      actions: [
        TextButton.icon(
          key: const Key('profile_add_memory_button'),
          onPressed: _edit,
          icon: const Icon(LucideIcons.plus, size: 18),
          label: Text(tr('Add', 'Tambah')),
        ),
        const SizedBox(width: 4),
      ],
      builder: (context) {
        if (controller.memories.isEmpty) {
          return [
            EmptyText(
              tr(
                'Nothing yet. Tell $assistantName in the chat what to remember, or add '
                    'it here.',
                'Belum ada. Minta $assistantName mengingat sesuatu di chat, atau '
                    'tambahkan di sini.',
              ),
            ),
          ];
        }
        final items = controller.filteredMemories;
        return [
          TextField(
            key: const Key('profile_memory_search_field'),
            controller: _search,
            onChanged: controller.setMemorySearchQuery,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: tr('Search', 'Cari ingatan'),
              prefixIcon: const Icon(LucideIcons.search, size: 20),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final category in [null, ..._categories])
                ChoicePill(
                  key: Key('profile_memory_filter_${category ?? 'all'}'),
                  label: category == null
                      ? tr('All', 'Semua')
                      : _categoryName(category),
                  isSelected: controller.memoryCategoryFilter == category,
                  onTap: () => controller.setMemoryCategoryFilter(category),
                ),
            ],
          ),
          if (items.isEmpty)
            EmptyText(tr('Nothing matches.', 'Tidak ada yang cocok.'))
          else
            AppCard(
              children: [
                for (final item in items)
                  AppRow(
                    key: Key('profile_memory_${item.id}'),
                    title: item.content,
                    titleStyle: item.isActive
                        ? null
                        : TextStyle(color: context.jarvis.textSecondary),
                    subtitle: [
                      _categoryName(item.category),
                      ...item.tags,
                    ].join(' · '),
                    keepsTrailing: true,
                    onTap: () => _edit(item),
                    trailing: Semantics(
                      label: tr('Use in the chat', 'Dipakai di chat'),
                      child: Switch(
                        key: Key('profile_memory_switch_${item.id}'),
                        value: item.isActive,
                        onChanged: controller.busyMemoryIds.contains(item.id)
                            ? null
                            : (_) => controller.toggleMemoryActive(item),
                      ),
                    ),
                  ),
              ],
            ),
          SettingsNote(
            tr(
              'What is switched off stays here but is not used in the chat.',
              'Yang dimatikan tetap tersimpan, tetapi tidak dipakai di chat.',
            ),
          ),
        ];
      },
    );
  }
}

class _MemorySheet extends StatefulWidget {
  const _MemorySheet({required this.controller, this.initial});

  final ProfileController controller;
  final MemoryItem? initial;

  @override
  State<_MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends State<_MemorySheet> {
  late final _content = TextEditingController(text: widget.initial?.content);
  late final _tags = TextEditingController(
    text: widget.initial?.tags.join(', '),
  );
  late String _category = _categories.contains(widget.initial?.category)
      ? widget.initial!.category
      : _categories.first;
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _content.dispose();
    _tags.dispose();
    super.dispose();
  }

  Future<void> _submit(Future<bool> Function() send) async {
    if (_isSaving) {
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    final isDone = await send();
    if (!mounted) {
      return;
    }
    setState(() {
      _isSaving = false;
      _error = isDone ? null : widget.controller.errorMessage;
    });
    if (isDone) {
      closeProfileSheet(context);
    }
  }

  Future<bool> _save() {
    final tags = [
      for (final tag in _tags.text.split(','))
        if (tag.trim().isNotEmpty) tag.trim(),
    ];
    final initial = widget.initial;
    return initial == null
        ? widget.controller.createMemory(
            category: _category,
            content: _content.text,
            tags: tags,
          )
        : widget.controller.updateMemory(
            initial.id,
            category: _category,
            content: _content.text,
            tags: tags,
          );
  }

  Future<void> _delete(MemoryItem item) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('memory', 'ingatan'),
      name: item.content,
    );
    if (isSure && mounted) {
      await _submit(() => widget.controller.deleteMemory(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.initial;
    return ProfileFormSheet(
      title: initial == null
          ? tr('New memory', 'Ingatan baru')
          : tr('Edit memory', 'Ubah ingatan'),
      fields: [
        TextField(
          key: const Key('memory_content_field'),
          controller: _content,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: tr('What to remember', 'Yang diingat'),
            hintText: tr('Likes short answers', 'Suka jawaban singkat'),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final category in _categories)
              ChoicePill(
                label: _categoryName(category),
                isSelected: _category == category,
                onTap: () => setState(() => _category = category),
              ),
          ],
        ),
        TextField(
          controller: _tags,
          decoration: InputDecoration(
            labelText: tr('Labels, with commas', 'Label, pisahkan dengan koma'),
          ),
        ),
      ],
      error: _error,
      errorKey: const Key('memory_error'),
      saveKey: const Key('memory_submit_button'),
      saveLabel: tr('Save', 'Simpan'),
      saving: _isSaving,
      onSave: () => _submit(_save),
      secondaryAction: initial == null
          ? null
          : TextButton(
              key: const Key('memory_delete_button'),
              onPressed: _isSaving ? null : () => _delete(initial),
              style: TextButton.styleFrom(
                foregroundColor: context.jarvis.semanticDanger,
              ),
              child: Text(tr('Delete', 'Hapus')),
            ),
    );
  }
}
