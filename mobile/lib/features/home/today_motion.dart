import 'package:flutter/material.dart';

import '../../core/motion.dart';

/// Goes from 0 to 1 once when it is first shown, if [plays] says so and motion
/// is full. Otherwise it is at 1 from the start.
class Entering extends StatefulWidget {
  const Entering({
    super.key,
    required this.plays,
    required this.duration,
    this.delay = 0,
    this.curve = Curves.ease,
    required this.builder,
    this.child,
  });

  final bool plays;

  /// In milliseconds, as [delay] is.
  final int duration;
  final int delay;
  final Curve curve;
  final Widget Function(BuildContext context, double shown, Widget? child)
  builder;
  final Widget? child;

  @override
  State<Entering> createState() => _EnteringState();
}

class _EnteringState extends State<Entering>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  late Animation<double> _shown = _controller;
  bool _isDecided = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isDecided) {
      return;
    }
    _isDecided = true;
    if (!widget.plays || motionOf(context) != MotionLevel.full) {
      return;
    }
    final total = widget.delay + widget.duration;
    _controller.duration = Duration(milliseconds: total);
    _shown = CurvedAnimation(
      parent: _controller,
      curve: Interval(widget.delay / total, 1, curve: widget.curve),
    );
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, child) => widget.builder(context, _shown.value, child),
    child: widget.child,
  );
}

/// Grows to a tenth larger and back, once, when [isOn] becomes true.
class Pop extends StatefulWidget {
  const Pop({super.key, required this.isOn, required this.child});

  final bool isOn;
  final Widget child;

  @override
  State<Pop> createState() => _PopState();
}

class _PopState extends State<Pop> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    for (final (from, to) in const [(1.0, 1.1), (1.1, 1.0)])
      TweenSequenceItem(
        tween: Tween(
          begin: from,
          end: to,
        ).chain(CurveTween(curve: Curves.ease)),
        weight: 1,
      ),
  ]).animate(_controller);

  @override
  void didUpdateWidget(covariant Pop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isOn &&
        !oldWidget.isOn &&
        motionOf(context) == MotionLevel.full) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ScaleTransition(scale: _scale, child: widget.child);
}
