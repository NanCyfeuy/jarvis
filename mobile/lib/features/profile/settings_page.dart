import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/faces.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';

/// A page of the settings: loads what it shows and says what went wrong.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.title,
    required this.controller,
    required this.builder,
    this.actions = const <Widget>[],
    this.isReady,
  });

  final String title;
  final ProfileController controller;

  /// The cards of the page, built again with every change of [controller].
  final List<Widget> Function(BuildContext context) builder;
  final List<Widget> actions;

  /// Whether there is something to show. After the first load by default.
  final bool Function()? isReady;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    if (!controller.hasLoaded && !controller.isLoading) {
      controller.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      appBar: SubPageBar(title: widget.title, actions: widget.actions),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final error = controller.errorMessage;
            final isWaiting =
                controller.isLoading &&
                !(widget.isReady?.call() ?? controller.hasLoaded);
            final children = [
              if (error != null)
                NoticeCard(
                  key: const Key('settings_error'),
                  icon: LucideIcons.circleAlert,
                  hue: JarvisHue.red,
                  title: error,
                  action: tr('Reload', 'Muat ulang'),
                  onAction: controller.load,
                ),
              if (isWaiting)
                const Padding(
                  padding: EdgeInsets.all(28),
                  child: Center(child: CircularProgressIndicator()),
                )
              else
                ...widget.builder(context),
            ];
            return RefreshIndicator(
              onRefresh: controller.load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (index, child) in children.indexed) ...[
                      if (index > 0)
                        const SizedBox(height: JarvisSpacing.sectionGap),
                      child,
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Opens [page] above the current one.
Future<void> openSettingsPage(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// Small text that explains the card above or below it.
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Text(
      text,
      style: Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
    ),
  );
}

/// Asks for one of the faces.
Future<JarvisFace?> showFaceSheet(
  BuildContext context, {
  required String title,
  required JarvisFace selected,
}) => showChoiceSheet(
  context,
  title: title,
  options: {for (final face in JarvisFace.values) face: face.label},
  selected: selected,
  leadingOf: (face) => JarvisMark(face: face, size: 36),
);

/// A row that is switched on and off.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    this.switchKey,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final Key? switchKey;
  final String title;
  final String? subtitle;
  final bool value;

  /// Null while the value cannot be changed.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final subtitle = this.subtitle;
    return MergeSemantics(
      child: AppRow(
        title: title,
        // It explains what the switch does, so it is never cut.
        subtitleWidget: subtitle == null
            ? null
            : Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        keepsTrailing: true,
        onTap: onChanged == null ? null : () => onChanged(!value),
        trailing: Switch(key: switchKey, value: value, onChanged: onChanged),
      ),
    );
  }
}

/// Lets the user choose one of [options], given as value and label.
Future<T?> showChoiceSheet<T extends Object>(
  BuildContext context, {
  required String title,
  required Map<T, String> options,
  required T? selected,
  Widget Function(T value)? leadingOf,
}) async {
  T? choice;
  await showProfileSheet(
    context,
    (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final MapEntry(key: value, value: label) in options.entries)
              Semantics(
                selected: value == selected,
                child: AppRow(
                  key: Key('choice_${value is Enum ? value.name : value}'),
                  leading: leadingOf?.call(value),
                  title: label,
                  keepsTrailing: true,
                  trailing: value == selected
                      ? Icon(
                          LucideIcons.check,
                          size: 20,
                          color: context.jarvis.brandAccent,
                        )
                      : null,
                  onTap: () {
                    choice = value;
                    closeProfileSheet(context);
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
  return choice;
}
