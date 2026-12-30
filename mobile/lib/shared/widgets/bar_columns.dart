import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Bars side by side over the whole width. The highest one tells the scale, the
/// others tell their value when they are touched.
class BarColumns extends StatelessWidget {
  const BarColumns({
    super.key,
    required this.bars,
    required this.format,
    this.height = 112,
    this.color,
  });

  final double height;

  /// The accent of the app without one.
  final Color? color;

  /// The name is the long form of the label.
  final List<({String label, String name, double value})> bars;
  final String Function(double value) format;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final accent = color ?? tokens.brandAccent;
    final textTheme = Theme.of(context).textTheme;
    final highest = bars.fold(0.0, (most, bar) => math.max(most, bar.value));
    final top = bars.indexWhere((bar) => bar.value == highest);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.5,
            child: Align(
              alignment: Alignment(
                bars.length < 2 ? 0 : 2 * top / (bars.length - 1) - 1,
                0,
              ),
              child: Text(
                highest == 0 ? '' : format(highest),
                style: textTheme.labelMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (index, bar) in bars.indexed) ...[
              if (index > 0) const SizedBox(width: 10),
              Expanded(
                child: Tooltip(
                  message: '${bar.name}: ${format(bar.value)}',
                  triggerMode: TooltipTriggerMode.tap,
                  child: Column(
                    children: [
                      // The whole column can be touched, not only its bar.
                      Container(
                        height: height,
                        color: Colors.transparent,
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: math.max(
                            3,
                            highest == 0 ? 0 : height * bar.value / highest,
                          ),
                          decoration: BoxDecoration(
                            color: bar.value == 0
                                ? tokens.bgSurfaceRaised
                                : bar.value == highest
                                ? accent
                                : Color.lerp(
                                    tokens.bgCanvas,
                                    accent,
                                    0.4,
                                  ),
                            borderRadius: BorderRadius.circular(
                              bar.value == 0 ? 1.5 : 6,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      ExcludeSemantics(
                        // All of them share the width.
                        child: MediaQuery.withClampedTextScaling(
                          maxScaleFactor: 1.15,
                          child: Text(
                            bar.label,
                            softWrap: false,
                            style: textTheme.labelSmall?.copyWith(
                              color: highest > 0 && index == top
                                  ? tokens.textPrimary
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
