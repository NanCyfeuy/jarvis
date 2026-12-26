import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'finance_controller.dart';
import 'finance_ui.dart';

enum _CategoryAction { edit, delete }

Map<String, String> get _categoryKinds => <String, String>{
  'expense': tr('Expense', 'Pengeluaran'),
  'income': tr('Income', 'Pemasukan'),
  'both': tr('Both', 'Keduanya'),
};

/// Lists Finance categories and lets the user create, edit, and delete custom ones.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key, required this.controller});

  final FinanceController controller;

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  bool _busy = false;
  String? _error;

  FinanceController get _controller => widget.controller;

  Future<String?> _run(Future<String?> Function() write) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final error = await write();
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    } else if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
    return error;
  }

  void _openForm([FinanceCategoryItem? category]) {
    showFinanceSheet<void>(
      context,
      (_) => CategoryFormSheet(controller: _controller, category: category),
    );
  }

  Future<void> _delete(FinanceCategoryItem category) async {
    final id = category.id;
    if (id == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.jarvis.bgSurface,
        title: Text(tr('Delete category', 'Hapus kategori')),
        content: Text(tr('Delete "${category.name}"?', 'Hapus "${category.name}"?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: const Key('category_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final error = await _run(() => _controller.deleteCategory(id));
    if (!mounted || error == null) {
      return;
    }
    if (_controller.lastErrorCode == 'CATEGORY_IN_USE') {
      setState(() => _error = null);
      final targetKey = await showFinanceSheet<String>(
        context,
        (_) => _MoveCategorySheet(
          source: category,
          targets: _controller.categories
              .where(
                (c) =>
                    c.key != category.key &&
                    (c.kind == 'both' || c.kind == category.kind),
              )
              .toList(),
        ),
      );
      if (targetKey != null && mounted) {
        await _run(() => _controller.deleteCategory(id, moveTo: targetKey));
      }
    }
  }

  void _onAction(FinanceCategoryItem category, _CategoryAction action) {
    switch (action) {
      case _CategoryAction.edit:
        _openForm(category);
      case _CategoryAction.delete:
        _delete(category);
    }
  }

  Widget _buildRow(BuildContext context, FinanceCategoryItem category) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final kindLabel = _categoryKinds[category.kind] ?? category.kind;
    return Container(
      key: Key('category_row_${category.key}'),
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(
        horizontal: JarvisSpacing.screenHorizontal,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
      ),
      child: Row(
        children: [
          ApiBubble(categoryIconData(category.icon), category.color),
          const SizedBox(width: JarvisSpacing.sectionGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  category.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      kindLabel,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    if (category.isBuiltin)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.bgSurfaceRaised,
                          borderRadius: BorderRadius.circular(
                            JarvisRadii.pill,
                          ),
                                          ),
                        child: Text(
                          tr('Built-in', 'Bawaan'),
                          style: textTheme.labelSmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (!category.isBuiltin && category.id != null)
            PopupMenuButton<_CategoryAction>(
              key: Key('category_menu_${category.key}'),
              tooltip: tr('Category options', 'Pilihan kategori'),
              enabled: !_busy,
              onSelected: (action) => _onAction(category, action),
              itemBuilder: (_) => [
                PopupMenuItem<_CategoryAction>(
                  key: Key('category_edit_${category.key}'),
                  value: _CategoryAction.edit,
                  child: Text(tr('Edit', 'Ubah')),
                ),
                PopupMenuItem<_CategoryAction>(
                  key: Key('category_delete_${category.key}'),
                  value: _CategoryAction.delete,
                  child: Text(tr('Delete', 'Hapus')),
                ),
              ],
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Scaffold(
      appBar: SubPageBar(title: tr('Categories', 'Kategori'),
        actions: [
          TextButton.icon(
            key: const Key('categories_add_btn'),
            onPressed: _busy ? null : () => _openForm(),
            icon: const Icon(LucideIcons.plus, size: 18),
            label: Text(tr('Add', 'Tambah')),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final categories = _controller.categories;
          final custom = categories.where((c) => !c.isBuiltin).toList();
          final builtin = categories.where((c) => c.isBuiltin).toList();
          return RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: _controller.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                if (_busy) const LinearProgressIndicator(minHeight: 2),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: JarvisSpacing.screenHorizontal,
                    ),
                    child: ErrorText(_error),
                  ),
                if (custom.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      JarvisSpacing.screenHorizontal,
                      JarvisSpacing.sectionGap,
                      JarvisSpacing.screenHorizontal,
                      4,
                    ),
                    child: Text(
                      tr('Custom', 'Buatan sendiri'),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  for (final category in custom) _buildRow(context, category),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    JarvisSpacing.screenHorizontal,
                    JarvisSpacing.sectionGap,
                    JarvisSpacing.screenHorizontal,
                    4,
                  ),
                  child: Text(
                    tr('Built-in (read-only)', 'Bawaan (tidak bisa diubah)'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                for (final category in builtin) _buildRow(context, category),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Creates a custom category, or edits [category] when given.
class CategoryFormSheet extends StatefulWidget {
  const CategoryFormSheet({
    super.key,
    required this.controller,
    this.category,
  });

  final FinanceController controller;
  final FinanceCategoryItem? category;

  @override
  State<CategoryFormSheet> createState() => _CategoryFormSheetState();
}

class _CategoryFormSheetState extends State<CategoryFormSheet> {
  late final TextEditingController _name;
  late String _kind;
  late String _icon;
  late String _color;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final category = widget.category;
    _name = TextEditingController(text: category?.name ?? '');
    _kind = category?.kind ?? 'expense';
    _icon = category?.icon ?? 'category';
    _color = (category != null && category.color.isNotEmpty)
        ? category.color
        : walletColors.first;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = tr('Enter a category name.', 'Isi nama kategori.'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final category = widget.category;
    final String? error;
    if (category == null) {
      error = await widget.controller.createCategory(
        name: name,
        kind: _kind,
        icon: _icon,
        color: _color,
      );
    } else {
      final changes = <String, dynamic>{
        if (name != category.name) 'name': name,
        if (_kind != category.kind) 'kind': _kind,
        if (_icon != category.icon) 'icon': _icon,
        if (_color != category.color) 'color': _color,
      };
      error = changes.isEmpty
          ? null
          : await widget.controller.updateCategory(category.id!, changes);
    }
    if (!mounted) {
      if (error != null) {
        messenger.showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    if (error == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final isNew = widget.category == null;
    return SheetBody(
      title: isNew ? tr('New category', 'Kategori baru') : tr('Edit category', 'Ubah kategori'),
      children: [
        TextField(
          key: const Key('category_form_name'),
          controller: _name,
          inputFormatters: [LengthLimitingTextInputFormatter(64)],
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: tr('Name', 'Nama')),
        ),
        FieldLabel(tr('Kind', 'Jenis')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final entry in _categoryKinds.entries)
              OptionChip(
                key: Key('category_form_kind_${entry.key}'),
                label: entry.value,
                selected: _kind == entry.key,
                onSelected: () => setState(() => _kind = entry.key),
              ),
          ],
        ),
        FieldLabel(tr('Icon', 'Ikon')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final entry in categoryPickerIcons.entries)
              IconButton(
                key: Key('category_form_icon_${entry.key}'),
                tooltip: entry.key,
                isSelected: _icon == entry.key,
                onPressed: () => setState(() => _icon = entry.key),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                  backgroundColor: _icon == entry.key
                      ? tokens.brandAccentContainer
                      : null,
                  foregroundColor: _icon == entry.key
                      ? tokens.brandOnAccentContainer
                      : tokens.textSecondary,
                ),
                icon: Icon(entry.value),
              ),
          ],
        ),
        FieldLabel(tr('Color', 'Warna')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (var i = 0; i < walletColors.length; i++)
              _ColorSwatch(
                key: Key('category_form_color_$i'),
                label: tr('Color ${i + 1}', 'Warna ${i + 1}'),
                color: apiColor(walletColors[i], tokens.brandAccent),
                selected: _color.toUpperCase() == walletColors[i],
                onTap: () => setState(() => _color = walletColors[i]),
              ),
          ],
        ),
        ErrorText(_error),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('category_form_save'),
          onPressed: _saving ? null : _save,
          child: Text(_saving ? tr('Saving…', 'Menyimpan…') : tr('Save', 'Simpan')),
        ),
      ],
    );
  }
}

class _MoveCategorySheet extends StatefulWidget {
  const _MoveCategorySheet({required this.source, required this.targets});

  final FinanceCategoryItem source;
  final List<FinanceCategoryItem> targets;

  @override
  State<_MoveCategorySheet> createState() => _MoveCategorySheetState();
}

class _MoveCategorySheetState extends State<_MoveCategorySheet> {
  String? _selectedKey;

  @override
  void initState() {
    super.initState();
    if (widget.targets.isNotEmpty) {
      _selectedKey = widget.targets.any((c) => c.key == 'other')
          ? 'other'
          : widget.targets.first.key;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return SheetBody(
      title: tr('Category in use', 'Kategori masih dipakai'),
      children: [
        Text(
          tr('Choose another category to receive the transactions, budgets, and recurring rules from "${widget.source.name}".', 'Pilih kategori lain untuk menerima transaksi, anggaran, dan transaksi rutin dari "${widget.source.name}".'),
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: tokens.textSecondary),
        ),
        FieldLabel(tr('Move to', 'Pindahkan ke')),
        Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final target in widget.targets)
              OptionChip(
                key: Key('category_move_target_${target.key}'),
                label: target.name,
                icon: categoryIconData(target.icon),
                iconColor: apiColor(target.color, tokens.textSecondary),
                selected: _selectedKey == target.key,
                onSelected: () => setState(() => _selectedKey = target.key),
              ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        FilledButton(
          key: const Key('category_move_confirm'),
          onPressed: _selectedKey == null
              ? null
              : () => Navigator.of(context).pop(_selectedKey),
          child: Text(tr('Move & Delete', 'Pindahkan & hapus')),
        ),
      ],
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkResponse(
        onTap: onTap,
        radius: JarvisSpacing.minTouchTarget / 2,
        child: SizedBox.square(
          dimension: JarvisSpacing.minTouchTarget,
          child: Center(
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? Icon(LucideIcons.check, size: 18, color: onApiColor(color))
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
