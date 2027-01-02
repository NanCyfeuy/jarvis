import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../symbols.dart';

/// The symbol of a form: the chosen one, a few suggestions and the way to all
/// others.
class SymbolField extends StatelessWidget {
  const SymbolField({
    super.key,
    this.keyPrefix,
    required this.kind,
    required this.selected,
    required this.color,
    required this.onSelected,
  });

  final String? keyPrefix;
  final SymbolKind kind;
  final String selected;

  /// The colour the chosen symbol has.
  final Color color;
  final ValueChanged<String> onSelected;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _SymbolSheet(kind, selected, color),
    );
    if (picked != null && context.mounted) {
      onSelected(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chosen = symbolOf(selected, kind).icon;
    final isSuggested = kind.suggestions.any(
      (name) => symbolOf(name, kind).icon == chosen,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          children: [
            for (final name in [
              if (!isSuggested) selected,
              ...kind.suggestions,
            ])
              _SymbolButton(
                key: keyPrefix == null ? null : Key('$keyPrefix$name'),
                symbol: symbolOf(name, kind),
                isSelected: symbolOf(name, kind).icon == chosen,
                color: color,
                onTap: () => onSelected(name),
              ),
          ],
        ),
        TextButton.icon(
          key: const Key('symbol_all'),
          onPressed: () => _pick(context),
          icon: const Icon(LucideIcons.layoutGrid, size: 18),
          label: Text(tr('All symbols', 'Semua simbol')),
        ),
      ],
    );
  }
}

class _SymbolButton extends StatelessWidget {
  const _SymbolButton({
    super.key,
    required this.symbol,
    required this.isSelected,
    required this.color,
    required this.onTap,
  });

  final AppSymbol symbol;
  final bool isSelected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return IconButton(
      tooltip: tr(symbol.en, symbol.id),
      isSelected: isSelected,
      onPressed: onTap,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.input),
        ),
        backgroundColor: isSelected ? tokens.bgSurfaceRaised : null,
        foregroundColor: isSelected ? color : tokens.textSecondary,
      ),
      icon: Icon(symbol.icon, size: 22),
    );
  }
}

/// The whole catalogue, by group, with a search.
class _SymbolSheet extends StatefulWidget {
  const _SymbolSheet(this.kind, this.selected, this.color);

  final SymbolKind kind;
  final String selected;
  final Color color;

  @override
  State<_SymbolSheet> createState() => _SymbolSheetState();
}

class _SymbolSheetState extends State<_SymbolSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final textTheme = Theme.of(context).textTheme;
    final chosen = symbolOf(widget.selected, kind).icon;
    final found = [
      for (final name in symbolNames(kind))
        if (symbolMatches(name, kind, _query)) name,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('symbol_search'),
                onChanged: (text) => setState(() => _query = text),
                decoration: InputDecoration(
                  prefixIcon: const Icon(LucideIcons.search, size: 20),
                  hintText: tr('Search symbols', 'Cari simbol'),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (found.isEmpty)
                      Text(
                        tr('No symbol found.', 'Simbol tidak ditemukan.'),
                        style: textTheme.bodySmall,
                      ),
                    for (final group in SymbolGroup.values)
                      if (found.any((n) => symbolOf(n, kind).group == group))
                        ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 12, bottom: 4),
                            child: Semantics(
                              header: true,
                              child: Text(
                                group.title,
                                style: textTheme.titleSmall,
                              ),
                            ),
                          ),
                          Wrap(
                            children: [
                              for (final name in found)
                                if (symbolOf(name, kind).group == group)
                                  _SymbolButton(
                                    key: Key('symbol_$name'),
                                    symbol: symbolOf(name, kind),
                                    isSelected:
                                        symbolOf(name, kind).icon == chosen,
                                    color: widget.color,
                                    onTap: () =>
                                        Navigator.of(context).pop(name),
                                  ),
                            ],
                          ),
                        ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
