import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'profile_sheet.dart';

/// Lets the user mix a colour of their own for the app. Null when the sheet is
/// left without saving.
Future<CustomAccent?> showAccentSheet(
  BuildContext context, {
  required AppAccent current,
}) async {
  final mixed = await showColorSheet(
    context,
    title: tr('Your own', 'Pilih sendiri'),
    initial: current is CustomAccent
        ? current
        : CustomAccent(
            HSLColor.fromColor(
              current.tokens(Brightness.light).brandAccent,
            ).hue.round(),
            80,
          ),
    shown: (context, mixed) =>
        mixed.tokens(Theme.of(context).brightness).brandAccent,
    preview: (mixed, brightness) =>
        _Preview(accent: mixed, brightness: brightness),
  );
  return mixed;
}

/// The sheet that mixes a hue and a strength. [shown] is the colour on the
/// strips of the sliders, [preview] what the mixed colour looks like in one
/// theme. Null when the sheet is left without saving.
Future<CustomAccent?> showColorSheet(
  BuildContext context, {
  required String title,
  required CustomAccent initial,
  required Color Function(BuildContext context, CustomAccent mixed) shown,
  required Widget Function(CustomAccent mixed, Brightness brightness) preview,
}) async {
  CustomAccent? saved;
  await showProfileSheet(
    context,
    (context) => _ColorSheet(
      title: title,
      initial: initial,
      shown: shown,
      preview: preview,
      onSave: (mixed) {
        saved = mixed;
        closeProfileSheet(context);
      },
    ),
  );
  return saved;
}

class _ColorSheet extends StatefulWidget {
  const _ColorSheet({
    required this.title,
    required this.initial,
    required this.shown,
    required this.preview,
    required this.onSave,
  });

  final String title;
  final CustomAccent initial;
  final Color Function(BuildContext context, CustomAccent mixed) shown;
  final Widget Function(CustomAccent mixed, Brightness brightness) preview;
  final ValueChanged<CustomAccent> onSave;

  @override
  State<_ColorSheet> createState() => _ColorSheetState();
}

class _ColorSheetState extends State<_ColorSheet> {
  late CustomAccent _accent = widget.initial;

  @override
  Widget build(BuildContext context) {
    final hue = _accent.hue;
    final strength = _accent.strength;
    Color shown(int hue, int strength) =>
        widget.shown(context, CustomAccent(hue, strength));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            for (final brightness in Brightness.values.reversed) ...[
              widget.preview(_accent, brightness),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 8),
            _Bar(
              sliderKey: const Key('accent_hue'),
              label: tr('Hue', 'Rona'),
              spoken: (value) =>
                  tr('Hue $value of 360', 'Rona $value dari 360'),
              colors: [
                for (var step = 0; step <= 360; step += 30)
                  shown(step, strength),
              ],
              value: hue,
              max: 360,
              divisions: 72,
              onChanged: (value) =>
                  setState(() => _accent = CustomAccent(value, strength)),
            ),
            _Bar(
              sliderKey: const Key('accent_strength'),
              label: tr('Strength', 'Kekuatan'),
              spoken: (value) => tr(
                'Strength $value percent',
                'Kekuatan $value persen',
              ),
              colors: [shown(hue, 0), shown(hue, 100)],
              value: strength,
              max: 100,
              divisions: 20,
              onChanged: (value) =>
                  setState(() => _accent = CustomAccent(hue, value)),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('accent_save'),
              onPressed: () => widget.onSave(_accent),
              child: Text(tr('Save', 'Simpan')),
            ),
          ],
        ),
      ),
    );
  }
}

/// A slider below a strip of the colours that it goes through.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.sliderKey,
    required this.label,
    required this.spoken,
    required this.colors,
    required this.value,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final String Function(int value) spoken;
  final List<Color> colors;
  final int value;
  final int max;
  final int divisions;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ExcludeSemantics(
        child: Text(label, style: Theme.of(context).textTheme.labelLarge),
      ),
      const SizedBox(height: 6),
      Container(
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          gradient: LinearGradient(colors: colors),
        ),
      ),
      // The spoken value carries the name of the bar.
      Slider(
        key: sliderKey,
        value: value.toDouble(),
        max: max.toDouble(),
        divisions: divisions,
        semanticFormatterCallback: (value) => spoken(value.round()),
        onChanged: (value) => onChanged(value.round()),
      ),
    ],
  );
}

/// A button, a chosen pill and text in the colour, as one theme draws them.
class _Preview extends StatelessWidget {
  const _Preview({required this.accent, required this.brightness});

  final AppAccent accent;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final isDark = brightness == Brightness.dark;
    final theme = isDark
        ? JarvisTheme.dark(accent)
        : JarvisTheme.light(accent);
    final tokens = accent.tokens(brightness);
    // A picture of the controls, none of which can be used.
    return ExcludeSemantics(
      child: ExcludeFocus(
        child: IgnorePointer(
          child: Theme(
            data: theme,
            child: Material(
              key: Key('accent_preview_${brightness.name}'),
              color: tokens.bgCanvas,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(JarvisRadii.banner),
                side: BorderSide(color: tokens.borderSubtle),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton(
                      onPressed: () {},
                      child: Text(tr('Button', 'Tombol')),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.brandAccentContainer,
                        borderRadius: BorderRadius.circular(JarvisRadii.pill),
                      ),
                      child: Text(
                        tr('Chosen', 'Dipilih'),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tokens.brandOnAccentContainer,
                        ),
                      ),
                    ),
                    Text(
                      isDark ? tr('Dark', 'Gelap') : tr('Light', 'Terang'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: tokens.brandAccent,
                      ),
                    ),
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
