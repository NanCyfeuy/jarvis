import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/faces.dart';
import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import 'struck_text.dart';

/// Title of a page that is reached from the main menu.
class PageTitle extends StatelessWidget {
  const PageTitle(
    this.title, {
    super.key,
    this.subtitle,
    this.actions = const <Widget>[],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final subtitle = this.subtitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    header: true,
                    // Large already, so it grows less than the text below.
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.4,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          title,
                          maxLines: 1,
                          style: textTheme.headlineSmall,
                        ),
                      ),
                    ),
                  ),
                  if (subtitle != null)
                    Text(subtitle, style: textTheme.bodySmall),
                ],
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}

/// Page above the main menu, with a way back and an optional main button.
class SubPage extends StatelessWidget {
  const SubPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const <Widget>[],
    this.button,
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  /// Stays below the scrolling [children].
  final Widget? button;

  @override
  Widget build(BuildContext context) {
    final button = this.button;
    return Scaffold(
      appBar: SubPageBar(title: title, actions: actions),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  for (final (index, child) in children.indexed) ...[
                    if (index > 0)
                      const SizedBox(height: JarvisSpacing.sectionGap),
                    child,
                  ],
                ],
              ),
            ),
            if (button != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: button,
              ),
          ],
        ),
      ),
    );
  }
}

class SubPageBar extends StatelessWidget implements PreferredSizeWidget {
  const SubPageBar({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
    this.color,
  });

  final String title;
  final List<Widget> actions;

  /// For a page with a colour of its own.
  final Color? color;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      backgroundColor: color,
      leading: IconButton(
        tooltip: tr('Back', 'Kembali'),
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(LucideIcons.arrowLeft),
      ),
      titleSpacing: 0,
      title: Text(title),
      actions: actions,
    );
  }
}

/// The one main button at the end of a page.
class MainButton extends StatelessWidget {
  const MainButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isBusy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: isBusy ? null : onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        textStyle: Theme.of(context).textTheme.titleMedium,
      ),
      child: isBusy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : Text(label),
    );
  }
}

/// Group of rows under a heading, on a surface of its own or [isPlain] on the
/// page.
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    this.title,
    this.trailing,
    required this.children,
    this.isPlain = false,
  });

  final String? title;

  /// Stands opposite the title: a count, or a link.
  final Widget? trailing;
  final List<Widget> children;

  /// For the lists of the main pages. Its rows reach the sides of the page, so
  /// a page places it with [PageItem].
  final bool isPlain;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0 && !isPlain) const Divider(indent: 16, endIndent: 16),
          child,
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Padding(
            padding: EdgeInsets.fromLTRB(
              isPlain ? 16 : 0,
              8,
              isPlain ? 16 : 0,
              isPlain ? 2 : 6,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 32),
              // Very large text moves the trailing part to its own line.
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        if (isPlain)
          Material(type: MaterialType.transparency, child: rows)
        else
          Material(
            color: context.jarvis.bgSurface,
            borderRadius: BorderRadius.circular(JarvisRadii.card),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: rows,
            ),
          ),
      ],
    );
  }
}

/// Places a part of a page: a plain list from side to side, anything else with
/// the margin of the page.
class PageItem extends StatelessWidget {
  const PageItem({super.key, required this.child, this.gap = 16});

  final Widget child;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final child = this.child;
    final side = child is AppCard && child.isPlain ? 0.0 : 16.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, 0, side, gap),
      child: child,
    );
  }
}

/// One line of an [AppCard].
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    this.leading,
    required this.title,
    this.titleStyle,
    this.subtitle,
    this.subtitleWidget,
    this.marked = const <String>[],
    this.trailing,
    this.keepsTrailing = false,
    this.onTap,
    this.minHeight = 56,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    this.leadingGap = 14,
    this.isFinished,
  });

  final Widget? leading;
  final String title;
  final TextStyle? titleStyle;
  final String? subtitle;
  final Widget? subtitleWidget;

  /// Words that a search found. They stand out in the texts.
  final List<String> marked;
  final Widget? trailing;

  /// Very large text moves [trailing] below the title, unless this is set, as
  /// for a control that does not grow with the text.
  final bool keepsTrailing;
  final VoidCallback? onTap;
  final double minHeight;
  final EdgeInsets padding;
  final double leadingGap;

  /// For a row that can be ticked: its title fades to the finished look.
  final bool? isFinished;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final leading = this.leading;
    final trailing = this.trailing;
    final subtitle = this.subtitle;
    final isBelow =
        trailing != null &&
        !keepsTrailing &&
        MediaQuery.textScalerOf(context).scale(10) > 15;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            if (leading != null) ...[leading, SizedBox(width: leadingGap)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildTitle(context),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text.rich(
                      markWords(subtitle, marked),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ?subtitleWidget,
                  if (isBelow)
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailing,
                    ),
                ],
              ),
            ),
            if (trailing != null && !isBelow) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.5,
                ),
                child: trailing,
              ),
            ],
          ],
        ),
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }

  Widget _buildTitle(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge?.merge(titleStyle);
    final isFinished = this.isFinished;
    if (isFinished == null) {
      return Text.rich(
        markWords(title, marked),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    return StruckText(
      markWords(title, marked),
      isStruck: isFinished,
      style: style,
      finishedColor: isFinished ? context.jarvis.textSecondary : null,
    );
  }
}

/// [text] with [words] in bold, whatever their case.
TextSpan markWords(String text, List<String> words) {
  if (words.isEmpty) {
    return TextSpan(text: text);
  }
  final spans = <TextSpan>[];
  var end = 0;
  for (final match in RegExp(
    words.map(RegExp.escape).join('|'),
    caseSensitive: false,
    unicode: true,
  ).allMatches(text)) {
    spans
      ..add(TextSpan(text: text.substring(end, match.start)))
      ..add(
        TextSpan(
          text: match[0],
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    end = match.end;
  }
  return TextSpan(
    children: [
      ...spans,
      TextSpan(text: text.substring(end)),
    ],
  );
}

/// A row that shows a value and opens something to change it.
class ValueRow extends StatelessWidget {
  const ValueRow({
    super.key,
    this.icon,
    required this.label,
    this.value = '',
    this.valueColor,
    this.valueWidget,
    this.onTap,
    this.onClear,
  });

  final IconData? icon;
  final String label;
  final String value;
  final Color? valueColor;
  final Widget? valueWidget;
  final VoidCallback? onTap;

  /// Offers to empty the value.
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final icon = this.icon;
    return AppRow(
      minHeight: 52,
      padding: EdgeInsets.fromLTRB(16, 2, onClear == null ? 16 : 2, 2),
      leading: icon == null
          ? null
          : Icon(icon, size: 22, color: tokens.textPrimary),
      title: label,
      onTap: onTap,
      trailing: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.5,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child:
                  valueWidget ??
                  MutedText(value, color: valueColor, maxLines: 2),
            ),
            if (onClear != null)
              IconButton(
                tooltip: '${tr('Clear', 'Kosongkan')} $label',
                onPressed: onClear,
                icon: const Icon(LucideIcons.x, size: 18),
              )
            else if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(
                LucideIcons.chevronRight,
                size: 18,
                color: tokens.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key, this.color, this.maxLines = 1});

  final String text;
  final Color? color;
  final int maxLines;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: maxLines,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.end,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(
      color: color,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// The sign of JARVIS.
class JarvisMark extends StatelessWidget {
  const JarvisMark({super.key, this.face = JarvisFace.wink, this.size = 52});

  final JarvisFace face;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: face.ground,
      borderRadius: BorderRadius.circular(size * 4 / 13),
    ),
    child: CustomPaint(painter: _FacePainter(face)),
  );
}

class _FacePainter extends CustomPainter {
  const _FacePainter(this.face);

  final JarvisFace face;

  @override
  void paint(Canvas canvas, Size size) => face.paint(canvas, size.width);

  @override
  bool shouldRepaint(_FacePainter oldDelegate) => oldDelegate.face != face;
}

/// Icon in the colour of what it stands for.
class IconBubble extends StatelessWidget {
  const IconBubble(this.icon, this.hue, {super.key, this.size = 40});

  final IconData icon;
  final AppHue hue;

  /// Of the space around the icon, which is a little more than half as large.
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size * 0.6,
    height: size,
    child: Icon(icon, size: size * 0.58, color: hue.foreground(context)),
  );
}

/// Short label with a dot in the colour of what it stands for, such as a
/// course.
class HueTag extends StatelessWidget {
  const HueTag(this.text, this.hue, {super.key});

  final String text;
  final JarvisHue hue;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: hue.foreground(context),
          shape: BoxShape.circle,
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}

enum CircleFill { empty, half, full }

/// Round mark: open, half done, or done. With [steps], the outline is a ring
/// that fills by the part of them that is done.
class CircleMark extends StatelessWidget {
  const CircleMark(this.fill, {super.key, this.size = 22, this.steps});

  final CircleFill fill;
  final double size;
  final ({int done, int total})? steps;

  @override
  Widget build(BuildContext context) {
    final steps = this.steps;
    return _MovingMark(
      // The tick ends 300 ms after the touch.
      duration: fadeDuration(context, 300),
      size: size,
      done: fill == CircleFill.full ? 1 : 0,
      half: fill == CircleFill.half ? 1 : 0,
      share: steps == null || steps.total == 0
          ? null
          : steps.done / steps.total,
    );
  }
}

/// Moves a [CircleMark] from what it showed to what it shows now.
class _MovingMark extends ImplicitlyAnimatedWidget {
  const _MovingMark({
    required super.duration,
    required this.size,
    required this.done,
    required this.half,
    required this.share,
  });

  final double size;
  final double done;
  final double half;
  final double? share;

  @override
  AnimatedWidgetBaseState<_MovingMark> createState() => _MovingMarkState();
}

class _MovingMarkState extends AnimatedWidgetBaseState<_MovingMark> {
  Tween<double>? _done;
  Tween<double>? _half;
  Tween<double>? _share;
  Tween<double>? _pulse;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    Tween<double>? move(Tween<double>? tween, double target) =>
        visitor(
              tween,
              target,
              (value) => Tween<double>(begin: value as double),
            )
            as Tween<double>?;
    _done = move(_done, widget.done);
    _half = move(_half, widget.half);
    _share = move(_share, widget.share ?? 0);
    _pulse = move(_pulse, widget.share == 1 ? 1 : 0);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final elapsed = 300 * animation.value;
    double part(int delay, int length) =>
        Curves.ease.transform(((elapsed - delay) / length).clamp(0.0, 1.0));
    // The fill fades in first, then the tick is drawn; both ways.
    final filled = _done!.transform(part(0, 200));
    final ticked = _done!.transform(part(50, 250));
    final shown = Curves.easeOutCubic.transform(animation.value);
    return CustomPaint(
      size: Size.square(widget.size),
      painter: CircleMarkPainter(
        done: filled,
        tick: ticked,
        half: _half!.transform(shown),
        share: widget.share == null ? null : _share!.transform(shown),
        // Swells and fades once, when the last step is ticked.
        pulse: widget.share == 1
            ? math.sin(math.pi * _pulse!.transform(shown))
            : 0,
        color: tokens.brandAccent,
        onColor: tokens.brandOnAccent,
        outline: tokens.borderStrong,
      ),
    );
  }
}

@visibleForTesting
class CircleMarkPainter extends CustomPainter {
  const CircleMarkPainter({
    required this.done,
    required this.tick,
    required this.half,
    required this.share,
    required this.pulse,
    required this.color,
    required this.onColor,
    required this.outline,
  });

  /// From 0 to 1: how far the fill has faded in.
  final double done;

  /// From 0 to 1: how much of the tick is drawn.
  final double tick;
  final double half;

  /// The part of the ring that is filled. Null without steps.
  final double? share;
  final double pulse;
  final Color color;
  final Color onColor;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final share = this.share;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75;
    if (done < 1) {
      if (share == null) {
        canvas.drawCircle(
          center,
          radius - 0.875,
          line..color = Color.lerp(outline, color, half)!,
        );
      } else {
        // Thicker than the rest of the ring, to be seen without colour.
        canvas.drawCircle(center, radius - 1.5, line..color = outline);
        if (share > 0) {
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: radius - 1.5),
            -math.pi / 2,
            2 * math.pi * share.clamp(0, 1),
            false,
            line
              ..color = color
              ..strokeWidth = 3,
          );
        }
      }
      if (half > 0) {
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius - 4.75),
          math.pi / 2,
          math.pi,
          true,
          Paint()..color = color.withValues(alpha: half.clamp(0, 1)),
        );
      }
    }
    if (pulse > 0.001 && done == 0) {
      canvas.drawCircle(
        center,
        radius + 3 * pulse,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.4 * pulse.clamp(0, 1)),
      );
    }
    if (done > 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = color.withValues(alpha: done.clamp(0, 1)),
      );
    }
    if (tick > 0) {
      paintTick(
        canvas,
        Rect.fromCircle(center: center, radius: radius * 7 / 11),
        onColor,
        tick,
      );
    }
  }

  @override
  bool shouldRepaint(CircleMarkPainter old) =>
      old.done != done ||
      old.tick != tick ||
      old.half != half ||
      old.share != share ||
      old.pulse != pulse ||
      old.color != color ||
      old.onColor != onColor ||
      old.outline != outline;
}

/// The tick in [box], as far as [drawn] of 1 says.
void paintTick(Canvas canvas, Rect box, Color color, double drawn) {
  Offset at(double x, double y) =>
      box.topLeft + Offset(box.width * x / 24, box.height * y / 24);
  final tick = Path()
    ..moveTo(at(5, 12).dx, at(5, 12).dy)
    ..lineTo(at(10, 17).dx, at(10, 17).dy)
    ..lineTo(at(19, 7).dx, at(19, 7).dy);
  final path = tick.computeMetrics().first;
  canvas.drawPath(
    path.extractPath(0, path.length * drawn.clamp(0, 1)),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = box.width * 3 / 24
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color,
  );
}

/// [CircleMark] with a comfortable area to touch.
class CircleButton extends StatelessWidget {
  const CircleButton({
    super.key,
    required this.fill,
    required this.label,
    required this.onPressed,
    this.size = 22,
    this.steps,
  });

  final CircleFill fill;

  /// Tells what is marked, for a screen reader.
  final String label;
  final VoidCallback? onPressed;
  final double size;
  final ({int done, int total})? steps;

  @override
  Widget build(BuildContext context) {
    final steps = this.steps;
    return Semantics(
      label: steps == null || steps.total == 0
          ? label
          : '$label, ${tr('${steps.done} of ${steps.total} steps done', '${steps.done} dari ${steps.total} langkah selesai')}',
      button: true,
      checked: fill == CircleFill.full,
      // The mark moves by itself, which answers the touch.
      child: InkResponse(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onTap: onPressed == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                onPressed!();
              },
        radius: 24,
        child: SizedBox.square(
          dimension: JarvisSpacing.minTouchTarget,
          child: Center(child: CircleMark(fill, size: size, steps: steps)),
        ),
      ),
    );
  }
}

/// Choice in a group of choices.
class ChoicePill extends StatelessWidget {
  const ChoicePill({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected
            ? tokens.brandAccentContainer
            : tokens.bgSurfaceRaised,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: isSelected ? tokens.brandOnAccentContainer : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill that shows a choice and opens the page to change it.
class MenuPill extends StatelessWidget {
  const MenuPill({
    super.key,
    required this.label,
    required this.isActive,
    required this.onTap,
  });

  final String label;

  /// Whether the choice hides something.
  final bool isActive;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final color = isActive ? tokens.brandOnAccentContainer : tokens.textPrimary;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: JarvisSpacing.minTouchTarget,
          ),
          child: Center(
            widthFactor: 1,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: isActive
                    ? tokens.brandAccentContainer
                    : tokens.bgSurface,
                shape: const StadiumBorder(),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: Theme.of(
                        context,
                      ).textTheme.labelLarge?.copyWith(color: color),
                    ),
                    const SizedBox(width: 4),
                    Icon(LucideIcons.chevronDown, size: 16, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Parts of one page, side by side under its title.
class PageTabs extends StatefulWidget {
  const PageTabs({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelect,
  });

  final List<({Key key, String label})> tabs;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  State<PageTabs> createState() => _PageTabsState();
}

class _PageTabsState extends State<PageTabs> {
  final GlobalKey _selectedKey = GlobalKey();

  @override
  void didUpdateWidget(covariant PageTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showSelected());
    }
  }

  /// Large text can push a tab off the screen.
  void _showSelected() {
    final tab = _selectedKey.currentContext;
    if (tab == null) {
      return;
    }
    Scrollable.ensureVisible(
      tab,
      alignment: 0.5,
      duration: moveDuration(context, 200),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final PageTabs(:tabs, :selected, :onSelect) = widget;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          for (final (index, tab) in tabs.indexed)
            Semantics(
              key: index == selected ? _selectedKey : null,
              button: true,
              selected: index == selected,
              child: InkWell(
                key: tab.key,
                onTap: () => onSelect(index),
                child: Container(
                  constraints: const BoxConstraints(
                    minHeight: JarvisSpacing.minTouchTarget,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        tab.label,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              color: index == selected
                                  ? tokens.textPrimary
                                  : tokens.textSecondary,
                              fontWeight: index == selected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: 20,
                        height: 3,
                        decoration: BoxDecoration(
                          color: index == selected ? tokens.brandAccent : null,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The round button that adds something to a list. It leaves while the list is
/// scrolled down, so that it does not cover what is read.
class AddButton extends StatelessWidget {
  const AddButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.isShown,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final ValueListenable<bool> isShown;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: isShown,
    builder: (context, isShown, child) => IgnorePointer(
      ignoring: !isShown,
      child: AnimatedSlide(
        offset: isShown ? Offset.zero : const Offset(0, 2),
        duration: moveDuration(context, 200),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    ),
    child: FloatingActionButton(
      heroTag: null,
      tooltip: tooltip,
      onPressed: onPressed,
      child: const Icon(LucideIcons.plus),
    ),
  );
}

/// Tells an [AddButton] when to leave and when to come back.
class AddButtonScope extends StatefulWidget {
  const AddButtonScope({super.key, required this.page, required this.builder});

  /// The list that is shown. The button comes back with another one.
  final Object page;

  final Widget Function(BuildContext context, ValueListenable<bool> isShown)
  builder;

  @override
  State<AddButtonScope> createState() => _AddButtonScopeState();
}

class _AddButtonScopeState extends State<AddButtonScope> {
  final ValueNotifier<bool> _isShown = ValueNotifier<bool>(true);

  @override
  void didUpdateWidget(covariant AddButtonScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.page != widget.page) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _isShown.value = true;
        }
      });
    }
  }

  @override
  void dispose() {
    _isShown.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is UserScrollNotification) {
      switch (notification.direction) {
        case ScrollDirection.reverse:
          // A list that fits has nowhere to go, so nothing is covered for long.
          if (notification.metrics.maxScrollExtent > 0) {
            _isShown.value = false;
          }
        case ScrollDirection.forward:
          _isShown.value = true;
        case ScrollDirection.idle:
          if (notification.metrics.pixels <= 0) {
            _isShown.value = true;
          }
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _onScroll,
        child: widget.builder(context, _isShown),
      );
}

/// One choice out of a few, over the whole width.
class SegmentBar extends StatelessWidget {
  const SegmentBar({
    super.key,
    required this.segments,
    required this.selected,
    required this.onSelect,
  });

  final List<({Key key, String label})> segments;

  /// None when it is not one of [segments].
  final int selected;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final onSelect = this.onSelect;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? tokens.bgSurface : tokens.bgSurfaceRaised,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (index, segment) in segments.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: index == selected,
                  child: Material(
                    color: index != selected
                        ? Colors.transparent
                        : isDark
                        ? tokens.bgSurfaceRaised
                        : tokens.bgCanvas,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: segment.key,
                      onTap: onSelect == null ? null : () => onSelect(index),
                      child: Container(
                        height: JarvisSpacing.minTouchTarget,
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            segment.label,
                            textScaler: MediaQuery.textScalerOf(
                              context,
                            ).clamp(maxScaleFactor: 1.1),
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  color: index == selected
                                      ? tokens.textPrimary
                                      : tokens.textSecondary,
                                ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Text field that fills an [AppCard].
class CardField extends StatelessWidget {
  const CardField({
    super.key,
    required this.controller,
    this.hint,
    this.maxLength,
    this.maxLines = 1,
    this.fontSize,
    this.autofocus = false,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
  });

  final TextEditingController controller;
  final String? hint;
  final int? maxLength;
  final TextInputType? keyboardType;

  /// Null grows with the text.
  final int? maxLines;
  final double? fontSize;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
    child: TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      maxLength: maxLength,
      maxLines: maxLines,
      keyboardType: keyboardType,
      textCapitalization: TextCapitalization.sentences,
      style: Theme.of(
        context,
      ).textTheme.bodyLarge?.copyWith(fontSize: fontSize),
      decoration: InputDecoration(
        hintText: hint,
        filled: false,
        counterText: '',
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
      onChanged: onChanged,
      onSubmitted: onSubmitted,
    ),
  );
}

/// Last line of a list: writes the next item.
class AddField extends StatelessWidget {
  const AddField({
    super.key,
    this.fieldKey,
    this.buttonKey,
    required this.controller,
    required this.hint,
    required this.onAdd,
    this.isFilled = false,
  });

  final Key? fieldKey;
  final Key? buttonKey;
  final TextEditingController controller;
  final String hint;
  final VoidCallback onAdd;

  /// Whether the button has the main colour.
  final bool isFilled;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            key: fieldKey,
            controller: controller,
            maxLength: 255,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: hint,
              filled: false,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            // Keeps the keyboard for the next item.
            onEditingComplete: () {},
            onSubmitted: (_) => onAdd(),
          ),
        ),
        if (isFilled)
          IconButton.filled(
            key: buttonKey,
            tooltip: tr('Add', 'Tambah'),
            onPressed: onAdd,
            icon: const Icon(LucideIcons.plus),
          )
        else
          IconButton(
            key: buttonKey,
            tooltip: tr('Add', 'Tambah'),
            onPressed: onAdd,
            icon: Icon(LucideIcons.plus, color: context.jarvis.brandAccent),
          ),
      ],
    ),
  );
}

/// Card that asks for something the app needs, or tells what went wrong.
class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.icon,
    required this.hue,
    required this.title,
    this.subtitle,
    this.action,
    this.onAction,
    this.actionKey,
  });

  final IconData icon;
  final JarvisHue hue;
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    return AppCard(
      children: [
        AppRow(
          leading: IconBubble(icon, hue, size: 36),
          title: title,
          subtitle: subtitle,
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          trailing: action == null
              ? null
              : TextButton(
                  key: actionKey,
                  onPressed: onAction,
                  child: Text(action),
                ),
        ),
      ],
    );
  }
}

/// Text of a card or a page that has nothing to show.
class EmptyText extends StatelessWidget {
  const EmptyText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}

/// Tells what was done and offers to take it back for a moment. Flutter keeps
/// a bar with a button until it is touched, unless it is told not to. With
/// [above] it floats that high, to leave the buttons of the page free.
void showUndoBar(
  ScaffoldMessengerState messenger,
  String text, {
  required VoidCallback onUndo,
  double? above,
}) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(
    SnackBar(
      content: Text(text),
      persist: false,
      behavior: above == null ? null : SnackBarBehavior.floating,
      margin: above == null
          ? null
          : EdgeInsets.fromLTRB(16, 0, 16, above + 8),
      action: SnackBarAction(
        label: tr('Undo', 'Urungkan'),
        onPressed: onUndo,
      ),
    ),
  );
