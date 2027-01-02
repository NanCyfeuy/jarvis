import 'package:flutter/material.dart';

import '../../core/motion.dart';

/// A list of lines, of which a finished one slides away instead of
/// vanishing. The card is gone once it has no line left.
class LeavingCard extends StatefulWidget {
  const LeavingCard({
    super.key,
    required this.lines,
    required this.finished,
    required this.frame,
  });

  final List<({String id, Widget child})> lines;

  /// What a line that left shows while it goes, if it left because it is done.
  final Widget? Function(String id) finished;

  /// The card around the lines, while there are any.
  final Widget Function(Widget lines) frame;

  @override
  State<LeavingCard> createState() => _LeavingCardState();
}

class _LeavingCardState extends State<LeavingCard>
    with TickerProviderStateMixin {
  /// The lines that are on their way out, and where they stood.
  final Map<String, ({int at, Widget child, AnimationController controller})>
  _leaving = {};

  @override
  void didUpdateWidget(covariant LeavingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final line in widget.lines) line.id};
    for (final id in _leaving.keys.where(ids.contains).toList()) {
      _leaving.remove(id)!.controller.dispose();
    }
    final duration = fadeDuration(context, 300);
    for (final (at, line) in oldWidget.lines.indexed) {
      if (ids.contains(line.id) || duration == Duration.zero) {
        continue;
      }
      final child = widget.finished(line.id);
      if (child == null) {
        continue;
      }
      final controller = AnimationController(vsync: this, duration: duration);
      _leaving[line.id] = (at: at, child: child, controller: controller);
      controller.forward().whenComplete(() {
        if (mounted && _leaving[line.id]?.controller == controller) {
          setState(() => _leaving.remove(line.id)!.controller.dispose());
        }
      });
    }
  }

  @override
  void dispose() {
    for (final line in _leaving.values) {
      line.controller.dispose();
    }
    super.dispose();
  }

  Widget _line(String id, Widget child, AnimationController? controller) {
    // The first half lets the tick be seen.
    final gone = controller == null
        ? kAlwaysDismissedAnimation
        : CurvedAnimation(
            parent: controller,
            curve: const Interval(0.5, 1, curve: Curves.easeIn),
          );
    final left = ReverseAnimation(gone);
    final moves = motionOf(context) == MotionLevel.full;
    return SizeTransition(
      key: ValueKey(id),
      sizeFactor: moves ? left : kAlwaysCompleteAnimation,
      child: SlideTransition(
        position: Tween(
          begin: Offset.zero,
          end: Offset(moves ? 0.3 : 0, 0),
        ).animate(gone),
        child: FadeTransition(
          opacity: left,
          child: IgnorePointer(
            ignoring: controller != null,
            child: ExcludeSemantics(
              excluding: controller != null,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lines = [
      for (final line in widget.lines) _line(line.id, line.child, null),
    ];
    final leaving = _leaving.entries.toList()
      ..sort((a, b) => a.value.at.compareTo(b.value.at));
    for (final MapEntry(key: id, value: line) in leaving) {
      lines.insert(
        line.at.clamp(0, lines.length),
        _line(id, line.child, line.controller),
      );
    }
    if (lines.isEmpty) {
      return const SizedBox.shrink();
    }
    return widget.frame(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: lines,
      ),
    );
  }
}
