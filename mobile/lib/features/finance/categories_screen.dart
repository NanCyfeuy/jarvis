import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/theme.dart';
import '../../shared/symbols.dart';
import '../../shared/widgets/symbol_picker.dart';
import '../../shared/widgets/app_ui.dart';
import 'activity_widgets.dart';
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
    final confirmed = await confirmDelete(
      context,
      title: tr('Delete category', 'Hapus kategori'),
      message: tr('Delete "${category.name}"?', 'Hapus "${category.name}"?'),
      confirmKey: const Key('category_delete_confirm'),
    );
    if (!confirmed || !mounted) {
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
    final isOwn = !category.isBuiltin && category.id != null;
    return AppRow(
      key: Key('category_row_${category.key}'),
      padding: EdgeInsets.fromLTRB(16, 6, isOwn ? 4 : 16, 6),
      onTap: isOwn && !_busy ? () => _openForm(category) : null,
      leading: ApiBubble(categoryIconData(category.icon), category.color),
      title: category.name,
      subtitle: _categoryKinds[category.kind] ?? category.kind,
      keepsTrailing: true,
      trailing: !isOwn
          ? null
          : PopupMenuButton<_CategoryAction>(
              key: Key('category_menu_${category.key}'),
              tooltip: tr('Category options', 'Pilihan kategori'),
              icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final categories = _controller.categories;
        final custom = categories.where((c) => !c.isBuiltin);
        final builtin = categories.where((c) => c.isBuiltin);
        return FinanceListPage(
          title: tr('Categories', 'Kategori'),
          id: 'categories',
          addLabel: tr('Add category', 'Tambah kategori'),
          onAdd: _openForm,
          onRefresh: _controller.load,
          isBusy: _busy,
          actionError: _error,
          children: [
            if (custom.isNotEmpty)
              PageItem(
                child: AppCard(
                  isPlain: true,
                  title: tr('Custom', 'Buatan sendiri'),
                  children: [
                    for (final category in custom) _buildRow(context, category),
                  ],
                ),
              ),
            if (builtin.isNotEmpty)
              AppCard(
                isPlain: true,
                title: tr('Built-in', 'Bawaan'),
                trailing: MutedText(tr('Read-only', 'Tidak bisa diubah')),
                children: [
                  for (final category in builtin) _buildRow(context, category),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Creates a custom category, or edits [category] when given.
class CategoryFormSheet extends StatefulWidget {
  const CategoryFormSheet({super.key, required this.controller, this.category});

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
      setState(
        () => _error = tr('Enter a category name.', 'Isi nama kategori.'),
      );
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
    final kinds = _categoryKinds.entries.toList();
    return SheetBody(
      title: widget.category == null
          ? tr('New category', 'Kategori baru')
          : tr('Edit category', 'Ubah kategori'),
      error: _error,
      button: SaveButton(
        key: const Key('category_form_save'),
        isSaving: _saving,
        onPressed: _save,
      ),
      children: [
        TextField(
          key: const Key('category_form_name'),
          controller: _name,
          inputFormatters: [LengthLimitingTextInputFormatter(64)],
          textCapitalization: TextCapitalization.words,
          decoration: sheetInput(context, tr('Name', 'Nama')),
        ),
        const SizedBox(height: 16),
        SegmentBar(
          segments: [
            for (final kind in kinds)
              (key: Key('category_form_kind_${kind.key}'), label: kind.value),
          ],
          selected: kinds.indexWhere((kind) => kind.key == _kind),
          onSelect: (index) => setState(() => _kind = kinds[index].key),
        ),
        FieldLabel(tr('Icon', 'Ikon')),
        SymbolField(
          keyPrefix: 'category_form_icon_',
          kind: SymbolKind.category,
          selected: _icon,
          color: apiInk(context, _color),
          onSelected: (icon) => setState(() => _icon = icon),
        ),
        FieldLabel(tr('Color', 'Warna')),
        ColorChoice(
          keyPrefix: 'category_form_color_',
          selected: _color,
          onSelected: (color) => setState(() => _color = color),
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
    final source = widget.source.name;
    return SheetBody(
      title: tr('Category in use', 'Kategori masih dipakai'),
      button: SaveButton(
        key: const Key('category_move_confirm'),
        label: tr('Move & Delete', 'Pindahkan & hapus'),
        onPressed: _selectedKey == null
            ? null
            : () => Navigator.of(context).pop(_selectedKey),
      ),
      children: [
        Text(
          tr(
            'Choose another category to receive the transactions, budgets, and recurring rules from "$source".',
            'Pilih kategori lain untuk menerima transaksi, anggaran, dan transaksi rutin dari "$source".',
          ),
          style: Theme.of(context).textTheme.bodySmall,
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
                iconColor: apiInk(context, target.color),
                selected: _selectedKey == target.key,
                onSelected: () => setState(() => _selectedKey = target.key),
              ),
          ],
        ),
      ],
    );
  }
}
