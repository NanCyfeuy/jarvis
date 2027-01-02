import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart' show paintTick;
import '../../shared/widgets/struck_text.dart';
import 'today_pages.dart';

const double _timeWidth = 52;
const double _markWidth = 48;

/// The mark of what has no circle to tick.
class LineMark extends StatelessWidget {
  const LineMark(this.icon, this.hue, {super.key, this.isSquare = false});

  final IconData icon;
  final JarvisHue hue;
  final bool isSquare;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _markWidth,
    child: Center(
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          color: context.jarvis.bgCanvas,
          borderRadius: BorderRadius.circular(isSquare ? 7 : 11),
          border: Border.all(color: hue.foreground(context), width: 1.8),
        ),
        child: Icon(icon, size: 13, color: hue.foreground(context)),
      ),
    ),
  );
}

/// A habit on the line: its symbol in its colour, filled with a tick once done.
class HabitLineMark extends StatelessWidget {
  const HabitLineMark({
    super.key,
    required this.icon,
    required this.hue,
    required this.label,
    required this.isDone,
    required this.onPressed,
  });

  final IconData icon;
  final AppHue hue;
  final String label;
  final bool isDone;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final color = hue.foreground(context);
    return Semantics(
      label: label,
      button: true,
      checked: isDone,
      child: InkResponse(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onTap: () {
          HapticFeedback.lightImpact();
          onPressed();
        },
        radius: 24,
        child: SizedBox.square(
          dimension: _markWidth,
          child: Center(
            child: AnimatedContainer(
              duration: fadeDuration(context, 200),
              curve: Curves.ease,
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDone ? color : tokens.bgCanvas,
                border: Border.all(color: color, width: 1.8),
              ),
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: isDone ? 1 : 0),
                duration: fadeDuration(context, 250),
                curve: Curves.ease,
                builder: (context, drawn, _) => isDone
                    ? CustomPaint(painter: _Tick(tokens.bgCanvas, drawn))
                    : Icon(icon, size: 13, color: color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tick extends CustomPainter {
  const _Tick(this.color, this.drawn);

  final Color color;
  final double drawn;

  @override
  void paint(Canvas canvas, Size size) => paintTick(
    canvas,
    Rect.fromCircle(center: size.center(Offset.zero), radius: 6.5),
    color,
    drawn,
  );

  @override
  bool shouldRepaint(_Tick old) => old.color != color || old.drawn != drawn;
}

/// One thing on the line of the day.
class LineEntry extends StatelessWidget {
  const LineEntry({
    super.key,
    required this.minute,
    required this.title,
    required this.detail,
    required this.mark,
    this.isDone = false,
    this.isQuiet = false,
    this.isPassed = false,
    this.onTap,
  });

  /// Before now: its piece of the line has the colour of now.
  final bool isPassed;

  /// Of the day. Null for what is late, which has no time of today.
  final int? minute;
  final String title;
  final String detail;

  /// On the line: a circle to tick, or a [LineMark].
  final Widget mark;

  /// Struck through.
  final bool isDone;

  /// Past or done.
  final bool isQuiet;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final minute = this.minute;
    return InkWell(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned(
            left: _timeWidth + _markWidth / 2 - 1,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(
              color: isPassed
                  ? Color.alphaBlend(
                      tokens.brandAccent.withValues(alpha: 0.6),
                      tokens.borderSubtle,
                    )
                  : tokens.borderSubtle,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(
              children: [
                SizedBox(
                  width: _timeWidth,
                  child: minute == null
                      ? null
                      : _Time(
                          minute,
                          style: textTheme.bodySmall?.copyWith(fontSize: 12),
                        ),
                ),
                // The line does not run through an open circle.
                Stack(
                  alignment: Alignment.center,
                  children: [
                    CircleAvatar(radius: 11, backgroundColor: tokens.bgCanvas),
                    mark,
                  ],
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StruckText(
                          TextSpan(text: title),
                          isStruck: isDone,
                          style: textTheme.bodyLarge,
                          finishedColor: isQuiet ? tokens.textSecondary : null,
                        ),
                        Text(
                          detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The time of day in the column at the left.
class _Time extends StatelessWidget {
  const _Time(this.minute, {required this.style});

  final int minute;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    // The column is narrow, so very large text shrinks to it.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(formatClock(minute ~/ 60, minute % 60), style: style),
    ),
  );
}

/// Where the day is now.
class NowLine extends StatelessWidget {
  const NowLine({super.key, required this.minute});

  final int minute;

  @override
  Widget build(BuildContext context) {
    final accent = context.jarvis.brandAccent;
    return Semantics(
      label:
          '${tr('Now', 'Sekarang')} ${formatClock(minute ~/ 60, minute % 60)}',
      excludeSemantics: true,
      child: Padding(
        // Ends at the margin of the page.
        padding: const EdgeInsets.only(right: 16),
        child: Row(
          children: [
            SizedBox(
              width: _timeWidth,
              child: _Time(
                minute,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontSize: 12,
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: _markWidth / 2 - 5),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            Expanded(
              child: ColoredBox(
                color: accent.withValues(alpha: 0.55),
                child: const SizedBox(height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A thing with a time on the line. [builder] gets whether now is past it.
typedef TimedLine = ({
  String id,
  int minute,
  Widget Function(bool isPassed) builder,
});

/// The things of the day by the clock, with the line of now between them. When
/// the page opens, that line runs once from six in the morning to now; the
/// things do not move.
class DayTimeline extends StatefulWidget {
  const DayTimeline({
    super.key,
    required this.entries,
    required this.now,
    required this.plays,
    required this.swept,
  });

  /// By the clock.
  final List<TimedLine> entries;

  /// Minute of the day.
  final int now;
  final bool plays;

  /// The minute that the line is at while it runs, else null.
  final ValueNotifier<double?> swept;

  @override
  State<DayTimeline> createState() => _DayTimelineState();
}

class _DayTimelineState extends State<DayTimeline>
    with SingleTickerProviderStateMixin {
  static const _start = 6 * 60;

  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  final Map<String, GlobalKey> _keys = {};
  bool _isDecided = false;
  bool _isSweeping = false;

  /// Of the running line, once the entries have places.
  double? _top;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_isDecided) {
      return;
    }
    _isDecided = true;
    if (!widget.plays ||
        widget.now <= _start ||
        motionOf(context) != MotionLevel.full) {
      return;
    }
    _isSweeping = true;
    _sweep.addListener(_move);
    _sweep.forward().whenComplete(() {
      if (mounted) {
        widget.swept.value = null;
        setState(() => _isSweeping = false);
      }
    });
  }

  double get _minute =>
      _start +
      (widget.now - _start) * Curves.easeOutCubic.transform(_sweep.value);

  /// How many entries are before [minute].
  int _passed(double minute) =>
      widget.entries.where((entry) => entry.minute <= minute).length;

  void _move() {
    final minute = _minute;
    widget.swept.value = minute;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || widget.entries.isEmpty) {
      return;
    }
    final at = _passed(minute);
    final isEnd = at == widget.entries.length;
    final next =
        _keys[widget.entries[isEnd ? at - 1 : at].id]?.currentContext
                ?.findRenderObject()
            as RenderBox?;
    if (next == null) {
      return;
    }
    final top = next.localToGlobal(Offset.zero, ancestor: box).dy;
    setState(() => _top = isEnd ? top + next.size.height : top - 10);
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minute = _isSweeping ? _minute : widget.now.toDouble();
    final passed = _passed(minute);
    // The gap for the line stays where it ends up.
    final before = _passed(widget.now.toDouble());
    final height = textHeight(
      context,
      Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 12),
      1,
    ).clamp(20.0, double.infinity);
    NowLine line(double minute) =>
        NowLine(key: const Key('line_now'), minute: minute.round());
    final slot = SizedBox(
      key: const ValueKey('now_slot'),
      height: height,
      child: _isSweeping ? null : line(minute),
    );
    final top = _top;
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, entry) in widget.entries.indexed) ...[
              if (index == before) slot,
              KeyedSubtree(
                key: _keys[entry.id] ??= GlobalKey(),
                child: entry.builder(index < passed),
              ),
            ],
            if (before == widget.entries.length) slot,
          ],
        ),
        if (_isSweeping && top != null)
          AnimatedPositioned(
            duration: const Duration(milliseconds: 150),
            curve: Curves.ease,
            left: 0,
            right: 0,
            top: top - height / 2,
            height: height,
            child: line(minute),
          ),
      ],
    );
  }
}

/// The colours of the sky by the minute of the day.
const _sky = [
  (0, Color(0xFF3B4F8F)),
  (360, Color(0xFFC98A4B)),
  (660, Color(0xFF4B8FD6)),
  (960, Color(0xFFD07A3C)),
  (1140, Color(0xFF4A4A9A)),
  (1440, Color(0xFF3B4F8F)),
];

/// The colour of the sky at [minute] of the day.
Color skyAt(double minute) {
  var at = 1;
  while (at < _sky.length - 1 && _sky[at].$1 < minute) {
    at++;
  }
  final (from, early) = _sky[at - 1];
  final (to, late) = _sky[at];
  return Color.lerp(early, late, ((minute - from) / (to - from)).clamp(0, 1))!;
}

/// A faint tint of the sky at the top of the page.
class SkyTint extends StatelessWidget {
  const SkyTint({super.key, required this.minute});

  final double minute;

  static const strength = 0.09;

  @override
  Widget build(BuildContext context) {
    final color = skyAt(minute);
    return IgnorePointer(
      child: AnimatedContainer(
        duration: fadeDuration(context, 400),
        curve: Curves.ease,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: strength),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.45],
          ),
        ),
      ),
    );
  }
}
