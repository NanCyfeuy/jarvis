import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Tells about every tap on [child], also on its buttons, but not when it is
/// scrolled.
class SpeechStopper extends StatefulWidget {
  const SpeechStopper({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<SpeechStopper> createState() => _SpeechStopperState();
}

class _SpeechStopperState extends State<SpeechStopper> {
  Offset? _start;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) => _start = event.position,
    onPointerCancel: (_) => _start = null,
    onPointerUp: (event) {
      final start = _start;
      _start = null;
      if (start != null && (event.position - start).distance < kTouchSlop) {
        widget.onTap();
      }
    },
    child: widget.child,
  );
}
