import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/device_time_zone.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'profile_controller.dart';
import 'settings_page.dart';

/// Such as `Makassar` for `Asia/Makassar`.
String timeZoneName(String zone) => zone.split('/').last.replaceAll('_', ' ');

/// The time zone in which JARVIS reads and writes times.
class TimeZonePage extends StatefulWidget {
  const TimeZonePage({
    super.key,
    required this.controller,
    this.deviceTimeZone = readDeviceTimeZone,
  });

  final ProfileController controller;
  final Future<String?> Function() deviceTimeZone;

  @override
  State<TimeZonePage> createState() => _TimeZonePageState();
}

class _TimeZonePageState extends State<TimeZonePage> {
  static const _zones = {
    'Asia/Jakarta': 'WIB',
    'Asia/Makassar': 'WITA',
    'Asia/Jayapura': 'WIT',
    'UTC': '',
  };

  final _other = TextEditingController();
  String? _phoneZone;

  @override
  void initState() {
    super.initState();
    widget.deviceTimeZone().then((zone) {
      if (mounted) {
        setState(() => _phoneZone = zone);
      }
    });
  }

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  Future<void> _choose(String zone) async {
    final name = zone.trim();
    if (name.isEmpty) {
      return;
    }
    final isSaved = await widget.controller.updatePreferences({
      'timezone': name,
    });
    if (isSaved && mounted) {
      _other.clear();
      FocusScope.of(context).unfocus();
    }
  }

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('Time zone', 'Zona waktu'),
    controller: widget.controller,
    builder: (context) {
      final current = widget.controller.preferences?.timezone ?? '';
      final isSaving = widget.controller.isSavingPreferences;
      final zones = <String>{?_phoneZone, ..._zones.keys, ?_nonEmpty(current)};
      return [
        AppCard(
          children: [
            for (final zone in zones)
              Semantics(
                selected: zone == current,
                child: AppRow(
                  key: Key('time_zone_$zone'),
                  title: timeZoneName(zone),
                  subtitle: [
                    ?_nonEmpty(_zones[zone]),
                    if (zone == _phoneZone)
                      tr('Zone of this phone', 'Zona HP ini'),
                  ].join(' · '),
                  keepsTrailing: true,
                  trailing: zone == current
                      ? Icon(
                          LucideIcons.check,
                          size: 20,
                          color: context.jarvis.brandAccent,
                        )
                      : null,
                  onTap: isSaving ? null : () => _choose(zone),
                ),
              ),
          ],
        ),
        AddField(
          fieldKey: const Key('pref_timezone_field'),
          buttonKey: const Key('pref_timezone_save'),
          controller: _other,
          hint: tr('Another zone: Asia/Tokyo', 'Zona lain: Asia/Tokyo'),
          onAdd: () => _choose(_other.text),
        ),
      ];
    },
  );
}

String? _nonEmpty(String? text) => text == null || text.isEmpty ? null : text;
