import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'workout_labels.dart';

const int maxSets = 50;
const int maxAmount = 3600;

/// Asks before something is lost. True when the user goes on.
Future<bool> confirmLoss(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  String? cancel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            key: const Key('workout_loss_cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancel ?? tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('workout_loss_confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.semanticDanger,
            ),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Why a change was not stored.
class ProblemText extends StatelessWidget {
  const ProblemText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodyMedium?.copyWith(color: context.jarvis.semanticDanger),
    ),
  );
}

/// A number with a button on each side. It can also be typed.
class NumberStepper extends StatefulWidget {
  const NumberStepper({
    super.key,
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
    this.min = 1,
    this.step = 1,
    this.isLarge = false,
  });

  final String label;
  final int value;
  final int min;
  final int max;

  /// The buttons go to the next multiple of this.
  final int step;
  final ValueChanged<int> onChanged;

  /// Easy to hit during a training.
  final bool isLarge;

  @override
  State<NumberStepper> createState() => _NumberStepperState();
}

class _NumberStepperState extends State<NumberStepper> {
  late final TextEditingController _text = TextEditingController(
    text: '${widget.value}',
  );
  late final FocusNode _focus = FocusNode()..addListener(_onFocus);

  @override
  void didUpdateWidget(covariant NumberStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A number that is being typed can be empty or too small for a moment.
    if (!_focus.hasFocus) {
      _show(widget.value);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _show(int value) {
    if (_text.text != '$value') {
      _text.text = '$value';
    }
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    } else {
      _show(widget.value);
    }
  }

  void _type(String text) {
    final value = int.tryParse(text);
    if (value != null && value >= widget.min && value <= widget.max) {
      widget.onChanged(value);
    }
  }

  void _press(int value) {
    final next = value.clamp(widget.min, widget.max);
    _show(next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final value = widget.value;
    final step = widget.step;
    final isLarge = widget.isLarge;
    final buttonSize = isLarge
        ? const Size(StepperRow.largeButton, 60)
        : const Size.square(JarvisSpacing.minTouchTarget);
    final buttonStyle = IconButton.styleFrom(
      minimumSize: buttonSize,
      fixedSize: buttonSize,
      padding: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(),
      foregroundColor: tokens.textPrimary,
    );
    final iconSize = isLarge ? 24.0 : 20.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.label, style: textTheme.labelSmall),
        const SizedBox(height: 4),
        Material(
          color: tokens.bgSurfaceRaised,
          borderRadius: BorderRadius.circular(JarvisRadii.input),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              IconButton(
                tooltip: '${tr('Less', 'Kurangi')}: ${widget.label}',
                onPressed: value <= widget.min
                    ? null
                    : () => _press((value - 1) ~/ step * step),
                style: buttonStyle,
                icon: Icon(LucideIcons.minus, size: iconSize),
              ),
              Expanded(
                child: Semantics(
                  label: widget.label,
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    textAlign: TextAlign.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter('${widget.max}'.length),
                    ],
                    style: textTheme.titleMedium?.copyWith(
                      fontSize: isLarge ? 22 : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(vertical: 14),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: _type,
                    onTapOutside: (_) => _focus.unfocus(),
                  ),
                ),
              ),
              IconButton(
                tooltip: '${tr('More', 'Tambah')}: ${widget.label}',
                onPressed: value >= widget.max
                    ? null
                    : () => _press((value ~/ step + 1) * step),
                style: buttonStyle,
                icon: Icon(LucideIcons.plus, size: iconSize),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Steppers side by side, or below each other when the text is large.
class StepperRow extends StatelessWidget {
  const StepperRow({super.key, required this.children, this.isLarge = false});

  /// Width of a button of a large stepper.
  static const double largeButton = 50;
  static const double _gap = 12;

  final List<Widget> children;
  final bool isLarge;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final half = (box.maxWidth - _gap) / 2;
      final needed =
          2 * (isLarge ? largeButton : JarvisSpacing.minTouchTarget) +
          MediaQuery.textScalerOf(context).scale(40);
      return Wrap(
        spacing: _gap,
        runSpacing: 8,
        children: [
          for (final child in children)
            SizedBox(width: half < needed ? box.maxWidth : half, child: child),
        ],
      );
    },
  );
}

/// The number of [unit]s with the steps that suit it.
class AmountStepper extends StatelessWidget {
  const AmountStepper({
    super.key,
    required this.label,
    required this.unit,
    required this.value,
    required this.onChanged,
    this.isLarge = false,
  });

  final String label;
  final ExerciseUnit unit;
  final int value;
  final ValueChanged<int> onChanged;
  final bool isLarge;

  @override
  Widget build(BuildContext context) => NumberStepper(
    label: label,
    value: value,
    max: maxAmount,
    step: unit == ExerciseUnit.seconds ? 5 : 1,
    isLarge: isLarge,
    onChanged: onChanged,
  );
}

/// Sets, and the range of the amount.
class TargetFields extends StatefulWidget {
  const TargetFields({
    super.key,
    required this.target,
    required this.unit,
    required this.onChanged,
  });

  final WorkoutTarget target;
  final ExerciseUnit unit;
  final ValueChanged<WorkoutTarget> onChanged;

  @override
  State<TargetFields> createState() => _TargetFieldsState();
}

class _TargetFieldsState extends State<TargetFields> {
  /// What the user chose for each end. The other end moves along when the range
  /// would be turned around, and comes back once there is room: typing 15 is a
  /// 1 for a moment.
  late int _min = _minOf(widget.target);
  late int _max = _maxOf(widget.target);
  late WorkoutTarget _sent = widget.target;

  static int _minOf(WorkoutTarget target) => target.min;
  static int _maxOf(WorkoutTarget target) => target.max ?? target.min;

  @override
  void didUpdateWidget(covariant TargetFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    final target = widget.target;
    if (_minOf(target) != _minOf(_sent) || _maxOf(target) != _maxOf(_sent)) {
      _min = _minOf(target);
      _max = _maxOf(target);
      _sent = target;
    }
  }

  void _send({required int sets, required int min, required int max}) {
    _sent = WorkoutTarget(sets: sets, min: min, max: max == min ? null : max);
    widget.onChanged(_sent);
  }

  void _changeMin(int value) {
    _min = value;
    _send(
      sets: widget.target.sets,
      min: value,
      max: _max < value ? value : _max,
    );
  }

  void _changeMax(int value) {
    _max = value;
    _send(
      sets: widget.target.sets,
      min: _min > value ? value : _min,
      max: value,
    );
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.target;
    final unit = widget.unit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        StepperRow(
          children: [
            NumberStepper(
              key: const Key('target_sets'),
              label: tr('Sets', 'Set'),
              value: target.sets,
              max: maxSets,
              onChanged: (value) =>
                  _send(sets: value, min: target.min, max: _maxOf(target)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        StepperRow(
          children: [
            AmountStepper(
              key: const Key('target_min'),
              label: '${unitName(unit)}, ${tr('at least', 'minimal')}',
              unit: unit,
              value: target.min,
              onChanged: _changeMin,
            ),
            AmountStepper(
              key: const Key('target_max'),
              label: '${unitName(unit)}, ${tr('at most', 'maksimal')}',
              unit: unit,
              value: _maxOf(target),
              onChanged: _changeMax,
            ),
          ],
        ),
      ],
    );
  }
}

/// Rows of a card that can be dragged into another order.
class ReorderableRows extends StatelessWidget {
  const ReorderableRows({
    super.key,
    required this.count,
    required this.rowBuilder,
    required this.onMove,
  });

  final int count;

  /// Builds a row with a key. The second argument is what the user drags.
  final Widget Function(int index, Widget handle) rowBuilder;

  /// Gets the old and the new place.
  final void Function(int from, int to) onMove;

  @override
  Widget build(BuildContext context) => ReorderableListView.builder(
    shrinkWrap: true,
    primary: false,
    physics: const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    itemCount: count,
    onReorder: (from, to) => onMove(from, to > from ? to - 1 : to),
    proxyDecorator: (child, _, _) =>
        Material(color: context.jarvis.bgSurfaceRaised, child: child),
    itemBuilder: (context, index) => rowBuilder(
      index,
      ReorderableDragStartListener(
        index: index,
        child: Semantics(
          label: tr('Change the order', 'Ubah urutan'),
          child: SizedBox.square(
            dimension: JarvisSpacing.minTouchTarget,
            child: Icon(
              LucideIcons.gripVertical,
              size: 20,
              color: context.jarvis.textSecondary,
            ),
          ),
        ),
      ),
    ),
  );
}

/// Last row of a card that adds something to it.
class AddRow extends StatelessWidget {
  const AddRow({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => AppRow(
    minHeight: 52,
    leading: Icon(
      LucideIcons.plus,
      size: 22,
      color: context.jarvis.brandAccent,
    ),
    title: label,
    titleStyle: TextStyle(color: context.jarvis.brandAccent),
    onTap: onTap,
  );
}
