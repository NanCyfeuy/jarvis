import 'package:flutter/material.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/utils/action_labels.dart';
import '../../shared/widgets/app_ui.dart';
import 'profile_controller.dart';
import 'settings_page.dart';

/// From this level on, an action is carried out without a question.
const _automaticLevel = 4;

Map<String, bool> _asksFirst(UserPreferences? preferences) {
  final rules = preferences?.autonomyRules ?? const <String, int>{};
  return {
    for (final key in {...ProfileController.defaultAutonomyKeys, ...rules.keys})
      // Deleting asks whatever is chosen, so there is no choice.
      if (!key.startsWith('delete_'))
        key:
          (rules[key] ?? ProfileController.defaultLevelForAutonomyKey(key)) <
          _automaticLevel,
  };
}

/// Such as `Always asks`, for the row that opens the page.
String permissionsSummary(UserPreferences? preferences) {
  if (preferences == null) {
    return '';
  }
  final answers = _asksFirst(preferences).values;
  if (answers.every((asks) => asks)) {
    return tr('Always asks', 'Selalu bertanya');
  }
  return answers.any((asks) => asks)
      ? tr('Asks for some', 'Sebagian bertanya')
      : tr('Never asks', 'Tanpa bertanya');
}

/// What JARVIS may do without asking.
class PermissionsPage extends StatelessWidget {
  const PermissionsPage({super.key, required this.controller});

  final ProfileController controller;

  @override
  Widget build(BuildContext context) => SettingsPage(
    title: tr('Permissions', 'Izin tindakan'),
    controller: controller,
    builder: (context) => [
      AppCard(
        title: tr('Ask me before $assistantName may', 'Tanya saya dulu sebelum'),
        children: [
          for (final MapEntry(key: action, value: asks) in _asksFirst(
            controller.preferences,
          ).entries)
            SwitchRow(
              key: Key('autonomy_rule_$action'),
              title: actionName(action),
              value: asks,
              onChanged: controller.busyAutonomyKeys.contains(action)
                  ? null
                  : (_) => controller.toggleAutonomyRule(action),
            ),
        ],
      ),
      SettingsNote(
        tr(
          'What is switched off is done at once, and can be undone in the '
              'chat. Deleting always asks.',
          'Yang dimatikan langsung dikerjakan, dan bisa dibatalkan di chat. '
              'Menghapus selalu bertanya.',
        ),
      ),
    ],
  );
}
