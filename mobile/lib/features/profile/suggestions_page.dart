import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'profile_controller.dart';
import 'settings_page.dart';

String proactivityName(String level) => switch (level) {
  'quiet' => tr('Few', 'Sedikit'),
  'proactive' => tr('Many', 'Banyak'),
  _ => tr('Balanced', 'Seimbang'),
};

/// How much JARVIS points out by itself, and when it stays quiet.
class SuggestionsPage extends StatelessWidget {
  const SuggestionsPage({super.key, required this.controller});

  final ProfileController controller;

  static const _levels = ['quiet', 'balanced', 'proactive'];

  static String _help(String level) => switch (level) {
    'quiet' => tr('Only what is urgent', 'Hanya yang mendesak'),
    'proactive' => tr('Everything it notices', 'Semua yang ditemukan'),
    _ => tr('What is urgent or important', 'Yang mendesak dan yang penting'),
  };

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('Suggestions', 'Saran'),
    controller: controller,
    builder: (context) {
      final preferences = controller.preferences;
      final isSaving = controller.isSavingPreferences || preferences == null;
      final current = _levels.contains(preferences?.proactivityLevel)
          ? preferences!.proactivityLevel
          : 'balanced';
      final hours = preferences?.quietHours;
      final isQuiet = hours != null && hours['enabled'] != false;
      final start = _time(hours?['start'], const TimeOfDay(hour: 22, minute: 0));
      final end = _time(hours?['end'], const TimeOfDay(hour: 7, minute: 0));

      Future<void> save({bool? enabled, TimeOfDay? from, TimeOfDay? to}) =>
          controller.updatePreferences({
            'quiet_hours': {
              'enabled': enabled ?? isQuiet,
              'start': _hhmm(from ?? start),
              'end': _hhmm(to ?? end),
            },
          });

      Future<TimeOfDay?> pick(TimeOfDay time, TimeOfDay other) async {
        final picked = await showTimePicker(context: context, initialTime: time);
        if (picked != other || !context.mounted) {
          return picked;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr(
                'Start and end must differ.',
                'Jam mulai dan selesai harus berbeda.',
              ),
            ),
          ),
        );
        return null;
      }

      return [
        AppCard(
          title: tr('In the daily summary', 'Di ringkasan harian'),
          children: [
            for (final level in _levels)
              Semantics(
                selected: level == current,
                child: AppRow(
                  key: Key('pref_proactivity_$level'),
                  title: proactivityName(level),
                  subtitle: _help(level),
                  keepsTrailing: true,
                  trailing: level == current
                      ? Icon(
                          LucideIcons.check,
                          size: 20,
                          color: context.jarvis.brandAccent,
                        )
                      : null,
                  onTap: isSaving
                      ? null
                      : () => controller.updatePreferences({
                          'proactivity_level': level,
                        }),
                ),
              ),
          ],
        ),
        AppCard(
          children: [
            SwitchRow(
              switchKey: const Key('pref_quiet_hours_switch'),
              title: tr('Quiet hours', 'Jam tenang'),
              subtitle: tr(
                'No summary or routine notifications. Your own reminders '
                    'still ring.',
                'Tanpa notifikasi ringkasan dan rutinitas. Pengingat Anda '
                    'tetap berbunyi.',
              ),
              value: isQuiet,
              onChanged: isSaving ? null : (value) => save(enabled: value),
            ),
            if (isQuiet) ...[
              ValueRow(
                key: const Key('pref_quiet_start_field'),
                label: tr('Start', 'Mulai'),
                value: formatClock(start.hour, start.minute),
                onTap: isSaving
                    ? null
                    : () async {
                        final time = await pick(start, end);
                        if (time != null) {
                          await save(from: time);
                        }
                      },
              ),
              ValueRow(
                key: const Key('pref_quiet_end_field'),
                label: tr('End', 'Selesai'),
                value: formatClock(end.hour, end.minute),
                onTap: isSaving
                    ? null
                    : () async {
                        final time = await pick(end, start);
                        if (time != null) {
                          await save(to: time);
                        }
                      },
              ),
            ],
          ],
        ),
      ];
    },
  );
}

TimeOfDay _time(Object? text, TimeOfDay fallback) {
  final parts = '$text'.split(':').map(int.tryParse).toList();
  return parts.length < 2 || parts[0] == null || parts[1] == null
      ? fallback
      : TimeOfDay(hour: parts[0]!, minute: parts[1]!);
}

String _hhmm(TimeOfDay time) =>
    '${'${time.hour}'.padLeft(2, '0')}:${'${time.minute}'.padLeft(2, '0')}';
