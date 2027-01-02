import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import 'workout_timer.dart';
import 'workout_widgets.dart';

/// Such as `Off`, `45 s`, `2 min` or `1:30`.
String formatRest(int seconds) => seconds == 0
    ? tr('Off', 'Mati')
    : seconds < 60 || seconds == 90
    ? tr('$seconds s', '$seconds dtk')
    : seconds % 60 == 0
    ? tr('${seconds ~/ 60} min', '${seconds ~/ 60} mnt')
    : formatTimer(seconds);

/// The length of a rest: one of the usual ones, or a number of one's own.
class RestChoice extends StatefulWidget {
  const RestChoice({
    super.key,
    required this.value,
    required this.onChanged,
    this.usual,
  });

  /// Seconds. Null for the usual rest of the app.
  final int? value;
  final ValueChanged<int?> onChanged;

  /// Offers to leave it to the usual rest, which is this long.
  final int? usual;

  @override
  State<RestChoice> createState() => _RestChoiceState();
}

class _RestChoiceState extends State<RestChoice> {
  bool _isOwn = false;

  void _choose(int? seconds) {
    setState(() => _isOwn = false);
    widget.onChanged(seconds);
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value;
    final usual = widget.usual;
    final isOwn = _isOwn || (value != null && !restChoices.contains(value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (usual != null)
              ChoicePill(
                key: const Key('rest_usual'),
                label: tr(
                  'As usual (${usual == 0 ? formatRest(0) : formatTimer(usual)})',
                  'Seperti biasa '
                      '(${usual == 0 ? formatRest(0) : formatTimer(usual)})',
                ),
                isSelected: value == null && !isOwn,
                onTap: () => _choose(null),
              ),
            for (final seconds in restChoices)
              ChoicePill(
                key: Key('rest_$seconds'),
                label: formatRest(seconds),
                isSelected: value == seconds && !isOwn,
                onTap: () => _choose(seconds),
              ),
            ChoicePill(
              key: const Key('rest_own'),
              label: tr('Own', 'Sendiri'),
              isSelected: isOwn,
              onTap: () => setState(() => _isOwn = true),
            ),
          ],
        ),
        if (isOwn)
          NumberStepper(
            key: const Key('rest_seconds'),
            label: tr('Seconds', 'Detik'),
            value: value ?? usual ?? 90,
            max: maxRestSeconds,
            step: 5,
            onChanged: widget.onChanged,
          ),
      ],
    );
  }
}
