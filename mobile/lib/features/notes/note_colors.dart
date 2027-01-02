import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// The hue of the colour that is stored for a note, or null without one.
JarvisHue? noteColorHue(String? color) => JarvisHue.values.asNameMap()[color];

/// A quiet tint of [base], so that text on it stays readable.
Color noteTint(BuildContext context, Color base, String? color) {
  final hue = noteColorHue(color);
  if (hue == null) {
    return base;
  }
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Color.lerp(base, hue.foreground(context), isDark ? 0.1 : 0.08)!;
}

String _colorName(JarvisHue? hue) => switch (hue) {
  null => tr('No colour', 'Tanpa warna'),
  JarvisHue.orange => tr('Orange', 'Jingga'),
  JarvisHue.blue => tr('Blue', 'Biru'),
  JarvisHue.cyan => tr('Cyan', 'Biru muda'),
  JarvisHue.violet => tr('Violet', 'Ungu'),
  JarvisHue.green => tr('Green', 'Hijau'),
  JarvisHue.grey => tr('Grey', 'Abu-abu'),
  JarvisHue.red => tr('Red', 'Merah'),
};

/// Asks for a colour. Returns its name, '' for none, or null without a choice.
Future<String?> pickNoteColor(BuildContext context, String? selected) =>
    showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final hue in [null, ...JarvisHue.values])
                Semantics(
                  button: true,
                  selected: hue?.name == selected,
                  child: IconButton(
                    key: Key('note_color_${hue?.name ?? 'none'}'),
                    tooltip: _colorName(hue),
                    style: IconButton.styleFrom(
                      backgroundColor: hue?.background(context),
                      side: BorderSide(
                        color:
                            hue?.foreground(context) ??
                            context.jarvis.borderStrong,
                        width: hue?.name == selected ? 3 : 1,
                      ),
                    ),
                    onPressed: () => Navigator.of(context).pop(hue?.name ?? ''),
                    icon: Icon(
                      hue?.name == selected
                          ? LucideIcons.check
                          : hue == null
                          ? LucideIcons.ban
                          : null,
                      size: 20,
                      color: hue?.foreground(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
