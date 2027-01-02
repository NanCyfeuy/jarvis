import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/notifications/notification_sounds.dart';
import '../../core/notifications/sound_settings.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../notification_sounds/notification_sounds_page.dart';
import 'rest_choice.dart';
import 'workout_timer.dart';

/// The layout of the running training, and how its timers behave.
class TimerSettingsPage extends StatelessWidget {
  const TimerSettingsPage({super.key, this.sounds});

  /// Of the notifications of this phone, to which the timer's sound belongs.
  final SoundSettings? sounds;

  static String _layoutName(TrainingLayout layout) => switch (layout) {
    TrainingLayout.list => tr('List', 'Daftar'),
    TrainingLayout.full => tr('Full screen', 'Layar penuh'),
    TrainingLayout.card => tr('Active card', 'Kartu aktif'),
    TrainingLayout.classic => tr('Classic', 'Klasik'),
  };

  static void _set(TimerSettings settings) => timerSettings.value = settings;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: timerSettings,
    builder: (context, settings, _) {
      Widget option(
        String key,
        String title,
        bool value,
        TimerSettings Function(bool value) change, [
        String? subtitle,
      ]) => AppRow(
        minHeight: 56,
        title: title,
        subtitle: subtitle,
        onTap: () => _set(change(!value)),
        keepsTrailing: true,
        trailing: Switch(
          key: Key('timer_set_$key'),
          value: value,
          onChanged: (value) => _set(change(value)),
        ),
      );
      return SubPage(
        title: tr('Training timer', 'Waktu latihan'),
        children: [
          AppCard(
            title: tr('Layout', 'Tampilan'),
            children: [_buildLayouts(context, settings)],
          ),
          AppCard(
            title: tr('Rest between sets', 'Istirahat antarset'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: RestChoice(
                  value: settings.restSeconds,
                  onChanged: (seconds) =>
                      _set(settings.copyWith(restSeconds: seconds)),
                ),
              ),
              option(
                'auto',
                tr('Start by itself', 'Mulai otomatis'),
                settings.startsRest,
                (value) => settings.copyWith(startsRest: value),
                tr('After a set is marked', 'Setelah satu set ditandai'),
              ),
              option(
                'vibrate',
                tr('Vibration', 'Getar'),
                settings.vibrates,
                (value) => settings.copyWith(vibrates: value),
              ),
              option(
                'sound',
                tr('Sound', 'Bunyi'),
                settings.sounds,
                (value) => settings.copyWith(sounds: value),
              ),
              if (sounds case final sounds? when sounds.isSupported)
                ValueListenableBuilder(
                  valueListenable: notificationSounds,
                  builder: (context, _, _) => AppRow(
                    key: const Key('timer_sound'),
                    minHeight: 56,
                    title: tr('Sound', 'Suara'),
                    subtitle: soundOf(SoundGroup.rest).played.label,
                    keepsTrailing: true,
                    trailing: Icon(
                      LucideIcons.chevronRight,
                      size: 18,
                      color: context.jarvis.textSecondary,
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SoundChoicePage(
                          settings: sounds,
                          group: SoundGroup.rest,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          AppCard(
            title: tr('Exercises with time', 'Gerakan dengan waktu'),
            children: [
              option(
                'countdown',
                tr('3-2-1 count', 'Aba-aba 3-2-1'),
                settings.countsDown,
                (value) => settings.copyWith(countsDown: value),
              ),
              option(
                'go_on',
                tr('Go on after the target', 'Lanjut setelah target'),
                settings.goesOn,
                (value) => settings.copyWith(goesOn: value),
                tr(
                  'Keeps counting until you press Done',
                  'Terus menghitung sampai kamu tekan Selesai',
                ),
              ),
            ],
          ),
          Text(
            tr(
              'Each exercise can have a rest of its own, set on its page.',
              'Tiap gerakan bisa punya waktu istirahat sendiri, diatur di '
                  'halaman gerakannya.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    },
  );

  /// Four cards, two by two.
  Widget _buildLayouts(BuildContext context, TimerSettings settings) {
    final tokens = context.jarvis;
    Widget card(TrainingLayout layout) {
      final isChosen = layout == settings.layout;
      final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(
          color: isChosen ? tokens.brandAccent : tokens.borderSubtle,
          width: isChosen ? 2 : 1,
        ),
      );
      return Expanded(
        child: Semantics(
          button: true,
          selected: isChosen,
          child: Material(
            color: Colors.transparent,
            shape: shape,
            child: InkWell(
              key: Key('training_layout_${layout.name}'),
              customBorder: shape,
              onTap: () => _set(settings.copyWith(layout: layout)),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    CustomPaint(
                      size: const Size.square(40),
                      painter: _Thumbnail(
                        layout,
                        isChosen ? tokens.brandAccent : tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        _layoutName(layout),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        spacing: 8,
        children: [
          for (var first = 0; first < TrainingLayout.values.length; first += 2)
            Row(
              spacing: 8,
              children: [
                card(TrainingLayout.values[first]),
                card(TrainingLayout.values[first + 1]),
              ],
            ),
        ],
      ),
    );
  }
}

/// A few boxes and lines that look like the layout.
class _Thumbnail extends CustomPainter {
  const _Thumbnail(this.layout, this.color);

  final TrainingLayout layout;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    void box(double x, double y, double width, double height) => canvas
        .drawRRect(
          RRect.fromLTRBR(x, y, x + width, y + height, const Radius.circular(2)),
          fill,
        );
    void dots(double y, int count, double from) {
      for (var index = 0; index < count; index++) {
        canvas.drawCircle(Offset(from + index * 8, y), 2.5, fill);
      }
    }

    switch (layout) {
      case TrainingLayout.list:
        for (final y in const [3.0, 16.0, 29.0]) {
          box(2, y, 22, 3);
          dots(y + 7, 3, 5);
        }
      case TrainingLayout.full:
        canvas.drawCircle(const Offset(20, 16), 12, line);
        box(4, 32, 32, 6);
      case TrainingLayout.card:
        box(2, 2, 36, 3);
        canvas.drawRRect(
          RRect.fromLTRBR(3, 9, 37, 30, const Radius.circular(4)),
          line,
        );
        dots(15, 3, 9);
        box(8, 21, 24, 5);
        box(2, 35, 36, 3);
      case TrainingLayout.classic:
        for (final y in const [3.0, 16.0, 29.0]) {
          box(2, y + 2, 22, 4);
          canvas.drawCircle(Offset(33, y + 4), 4, line);
        }
    }
  }

  @override
  bool shouldRepaint(_Thumbnail old) =>
      old.layout != layout || old.color != color;
}
