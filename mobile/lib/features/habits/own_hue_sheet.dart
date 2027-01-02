import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../profile/accent_sheet.dart';

/// Lets the user mix a colour of their own, shown as the circle of a habit.
/// Null when the sheet is left without saving.
Future<CustomHue?> showOwnHueSheet(
  BuildContext context, {
  required CustomHue? initial,
  required IconData icon,
}) async {
  final mixed = await showColorSheet(
    context,
    title: tr('Your own', 'Pilih sendiri'),
    initial: CustomAccent(initial?.hue ?? 200, initial?.strength ?? 80),
    shown: (context, mixed) =>
        CustomHue(mixed.hue, mixed.strength).foreground(context),
    preview: (mixed, brightness) => _CirclePreview(
      hue: CustomHue(mixed.hue, mixed.strength),
      icon: icon,
      brightness: brightness,
    ),
  );
  return mixed == null ? null : CustomHue(mixed.hue, mixed.strength);
}

/// The circle, open and done, on the page of one theme.
class _CirclePreview extends StatelessWidget {
  const _CirclePreview({
    required this.hue,
    required this.icon,
    required this.brightness,
  });

  final CustomHue hue;
  final IconData icon;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final isDark = brightness == Brightness.dark;
    final tokens = isDark ? JarvisTokens.dark : JarvisTokens.light;
    final color = hue.foregroundIn(brightness);
    Widget circle(bool isDone) => Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDone
            ? Color.lerp(tokens.bgCanvas, color, isDark ? 0.22 : 0.16)
            : null,
        border: Border.all(
          color: isDone ? color : tokens.borderStrong,
          width: 1.8,
        ),
      ),
      child: Icon(icon, size: 20, color: color),
    );
    return ExcludeSemantics(
      child: Container(
        key: Key('hue_preview_${brightness.name}'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: tokens.bgCanvas,
          borderRadius: BorderRadius.circular(JarvisRadii.banner),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            circle(false),
            circle(true),
            Text(
              isDark ? tr('Dark', 'Gelap') : tr('Light', 'Terang'),
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
