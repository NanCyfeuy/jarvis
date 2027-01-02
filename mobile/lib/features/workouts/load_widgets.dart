import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'workout_labels.dart';
import 'workout_widgets.dart';

/// The load of a set in kilograms, kept in grams. A touch goes 2.5 kg, a long
/// press 0.5 kg, and any half kilo can be typed.
class KgStepper extends StatefulWidget {
  const KgStepper({super.key, required this.value, required this.onChanged});

  /// Null for none.
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  State<KgStepper> createState() => _KgStepperState();
}

class _KgStepperState extends State<KgStepper> {
  static const _step = 2500;
  static const _fine = 500;

  late final TextEditingController _text = TextEditingController(
    text: _written(widget.value),
  );
  late final FocusNode _focus = FocusNode()..addListener(_onFocus);

  static String _written(int? grams) => grams == null ? '' : formatKg(grams);

  @override
  void didUpdateWidget(covariant KgStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focus.hasFocus) {
      _show();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _show() {
    if (_text.text != _written(widget.value)) {
      _text.text = _written(widget.value);
    }
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    } else {
      _show();
    }
  }

  /// To the next multiple of [step].
  void _go(int step, {required bool up}) {
    HapticFeedback.selectionClick();
    _focus.unfocus();
    final now = widget.value ?? 0;
    final next = up
        ? (now ~/ step + 1) * step
        : ((now + step - 1) ~/ step - 1) * step;
    _send(next);
  }

  void _send(int grams) {
    final value = grams.clamp(0, SetResult.maxLoadG);
    widget.onChanged(value == 0 ? null : value);
  }

  void _type(String text) {
    final kg = double.tryParse(text.replaceFirst(',', '.'));
    if (text.isEmpty) {
      widget.onChanged(null);
    } else if (kg != null && kg >= 0) {
      _send((kg * 2).round() * _fine);
    }
  }

  Widget _button(String key, IconData icon, String label, bool up) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: () => _go(_step, up: up),
    onLongPress: () => _go(_fine, up: up),
    child: InkResponse(
      key: Key(key),
      onTap: () => _go(_step, up: up),
      onLongPress: () => _go(_fine, up: up),
      radius: 28,
      child: SizedBox.square(dimension: 56, child: Icon(icon, size: 22)),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text('kg', style: Theme.of(context).textTheme.bodySmall),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _button('kg_minus', LucideIcons.minus, tr('Less kg', 'Kurangi kg'), false),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: TextField(
                key: const Key('kg_field'),
                controller: _text,
                focusNode: _focus,
                textAlign: TextAlign.center,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  LengthLimitingTextInputFormatter(5),
                ],
                style: Theme.of(context).textTheme.headlineSmall,
                decoration: const InputDecoration(isDense: true, hintText: '–'),
                onChanged: _type,
              ),
            ),
          ),
          _button('kg_plus', LucideIcons.plus, tr('More kg', 'Tambah kg'), true),
        ],
      ),
    ],
  );
}

/// The numbers of one set, over the page of the training. Each change counts
/// at once.
class SetSheet extends StatefulWidget {
  const SetSheet({
    super.key,
    required this.title,
    required this.value,
    required this.unit,
    required this.perSide,
    required this.hasLoad,
    required this.onChanged,
  });

  final String title;
  final SetResult value;
  final ExerciseUnit unit;
  final bool perSide;
  final bool hasLoad;
  final void Function(SetResult value, {required bool andAfter}) onChanged;

  @override
  State<SetSheet> createState() => _SetSheetState();
}

class _SetSheetState extends State<SetSheet> {
  late SetResult _value = widget.value;
  bool _andAfter = true;

  void _change(SetResult value) {
    setState(() => _value = value);
    widget.onChanged(value, andAfter: _andAfter);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const Key('set_sheet'),
    padding: EdgeInsets.fromLTRB(
      16,
      0,
      16,
      16 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 16),
        Center(
          child: AmountStepper(
            key: const Key('set_amount'),
            label: unitName(widget.unit, perSide: widget.perSide),
            unit: widget.unit,
            value: _value.amount,
            isLarge: true,
            onChanged: (amount) =>
                _change(SetResult(amount, _value.loadG)),
          ),
        ),
        if (widget.hasLoad) ...[
          const SizedBox(height: 12),
          KgStepper(
            value: _value.loadG,
            onChanged: (grams) => _change(SetResult(_value.amount, grams)),
          ),
        ],
        const SizedBox(height: 8),
        SwitchListTile(
          key: const Key('set_and_after'),
          contentPadding: EdgeInsets.zero,
          title: Text(
            tr('Same for the sets after this', 'Sama untuk set berikutnya'),
          ),
          value: _andAfter,
          onChanged: (isOn) {
            setState(() => _andAfter = isOn);
            if (isOn) {
              widget.onChanged(_value, andAfter: true);
            }
          },
        ),
        const SizedBox(height: 8),
        MainButton(
          key: const Key('set_done'),
          label: tr('Done', 'Selesai'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

/// The small mark of a record.
class RecordMark extends StatelessWidget {
  const RecordMark({super.key, this.size = 14});

  final double size;

  @override
  Widget build(BuildContext context) => Icon(
    LucideIcons.trophy,
    size: size,
    color: JarvisHue.orange.foreground(context),
    semanticLabel: tr('Record', 'Rekor'),
  );
}
