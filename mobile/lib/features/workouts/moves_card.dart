import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'workout_widgets.dart';

/// The moves of the warm-up or cool-down in the form of a workout.
class MovesCard extends StatelessWidget {
  const MovesCard({
    super.key,
    required this.part,
    required this.moves,
    required this.onChanged,
  });

  final WorkoutPart part;
  final List<WorkoutMove> moves;
  final ValueChanged<List<WorkoutMove>> onChanged;

  Future<void> _edit(BuildContext context, [int? index]) async {
    final choice = await showModalBottomSheet<({WorkoutMove? move})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _MoveSheet(
        part: part,
        move: index == null ? null : moves[index],
      ),
    );
    if (choice == null) {
      return;
    }
    final next = [...moves];
    if (index == null) {
      next.add(choice.move!);
    } else if (choice.move == null) {
      next.removeAt(index);
    } else {
      next[index] = choice.move!;
    }
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) => AppCard(
    title: part.label,
    children: [
      if (moves.isNotEmpty)
        ReorderableRows(
          count: moves.length,
          onMove: (from, to) {
            final next = [...moves];
            next.insert(to, next.removeAt(from));
            onChanged(next);
          },
          rowBuilder: (index, handle) {
            final move = moves[index];
            return AppRow(
              key: Key('move_${part.stored}_$index'),
              minHeight: 60,
              padding: const EdgeInsets.fromLTRB(16, 6, 5, 6),
              title: move.name,
              subtitle: [
                tr('${move.seconds} sec', '${move.seconds} dtk'),
                if (move.perSide) tr('each side', 'tiap sisi'),
              ].join(' · '),
              onTap: () => _edit(context, index),
              trailing: handle,
              keepsTrailing: true,
            );
          },
        ),
      if (moves.length < WorkoutMove.most)
        AddRow(
          key: Key('move_add_${part.stored}'),
          label: tr('Add a move', 'Tambah gerakan'),
          onTap: () => _edit(context),
        ),
    ],
  );
}

class _MoveSheet extends StatefulWidget {
  const _MoveSheet({required this.part, required this.move});

  final WorkoutPart part;
  final WorkoutMove? move;

  @override
  State<_MoveSheet> createState() => _MoveSheetState();
}

class _MoveSheetState extends State<_MoveSheet> {
  static const _shortest = 5;
  static const _longest = 600;

  late final TextEditingController _name = TextEditingController(
    text: widget.move?.name,
  );
  late int _seconds = widget.move?.seconds ?? 30;
  late bool _perSide = widget.move?.perSide ?? false;
  bool _isNameMissing = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _use() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _isNameMissing = true);
      return;
    }
    Navigator.of(context).pop((
      move: WorkoutMove(
        name: name,
        seconds: _seconds,
        perSide: _perSide,
        note: widget.move?.note,
      ),
    ));
  }

  Widget _step(String key, IconData icon, String label, int change) =>
      IconButton.filledTonal(
        key: Key(key),
        tooltip: label,
        onPressed: () => setState(
          () => _seconds = (_seconds + change).clamp(_shortest, _longest),
        ),
        icon: Icon(icon, size: 20),
      );

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.part.label, style: textTheme.titleLarge),
          const SizedBox(height: 12),
          TextField(
            key: const Key('move_name'),
            controller: _name,
            autofocus: widget.move == null,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: tr('Name', 'Nama'),
              errorText: _isNameMissing
                  ? tr('Give the move a name.', 'Isi nama gerakannya.')
                  : null,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _step(
                'move_less',
                LucideIcons.minus,
                tr('Shorter', 'Kurangi'),
                -5,
              ),
              Expanded(
                child: Text(
                  tr('$_seconds sec', '$_seconds dtk'),
                  key: const Key('move_seconds'),
                  textAlign: TextAlign.center,
                  style: textTheme.titleLarge,
                ),
              ),
              _step('move_more', LucideIcons.plus, tr('Longer', 'Tambah'), 5),
            ],
          ),
          SwitchListTile(
            key: const Key('move_per_side'),
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Each side', 'Tiap sisi')),
            value: _perSide,
            onChanged: (value) => setState(() => _perSide = value),
          ),
          MainButton(
            key: const Key('move_use'),
            label: tr('Use', 'Pakai'),
            onPressed: _use,
          ),
          if (widget.move != null)
            TextButton(
              key: const Key('move_remove'),
              onPressed: () => Navigator.of(context).pop((move: null)),
              style: TextButton.styleFrom(
                foregroundColor: context.jarvis.semanticDanger,
              ),
              child: Text(tr('Remove', 'Buang')),
            ),
        ],
      ),
    );
  }
}
