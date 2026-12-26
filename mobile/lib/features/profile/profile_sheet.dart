import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

Future<void> showProfileSheet(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.jarvis.bgSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(JarvisRadii.card),
      ),
    ),
    builder: builder,
  );
}

/// Closes the sheet that owns [context], unless it is already on its way out.
void closeProfileSheet(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent ?? false) {
    Navigator.of(context).pop();
  }
}

/// Layout shared by the account forms: title, fields, error, save button.
class ProfileFormSheet extends StatelessWidget {
  const ProfileFormSheet({
    super.key,
    required this.title,
    required this.fields,
    this.showSecrets = false,
    this.onToggleSecrets,
    required this.error,
    required this.errorKey,
    required this.saveKey,
    required this.saveLabel,
    required this.saving,
    required this.onSave,
    this.secondaryAction,
  });

  final String title;
  final List<Widget> fields;
  final bool showSecrets;

  /// Null for a form without a password.
  final VoidCallback? onToggleSecrets;
  final String? error;
  final Key errorKey;
  final Key saveKey;
  final String saveLabel;
  final bool saving;
  final VoidCallback onSave;

  /// Shown below the save button.
  final Widget? secondaryAction;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: textTheme.titleMedium),
            for (final field in fields) ...[
              const SizedBox(height: JarvisSpacing.sectionGap),
              field,
            ],
            if (onToggleSecrets != null) ...[
              const SizedBox(height: JarvisSpacing.buttonGap),
              TextButton.icon(
                key: const Key('password_visibility'),
                onPressed: onToggleSecrets,
                style: TextButton.styleFrom(
                  foregroundColor: tokens.textSecondary,
                  minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                ),
                icon: Icon(
                  showSecrets ? LucideIcons.eyeOff : LucideIcons.eye,
                  size: 20,
                ),
                label: Text(showSecrets ? tr('Hide password', 'Sembunyikan kata sandi') : tr('Show password', 'Tampilkan kata sandi')),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: JarvisSpacing.buttonGap),
              Semantics(
                liveRegion: true,
                child: Row(
                  key: errorKey,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      LucideIcons.circleAlert,
                      size: 20,
                      color: tokens.semanticDanger,
                    ),
                    const SizedBox(width: JarvisSpacing.buttonGap),
                    Expanded(
                      child: Text(
                        error!,
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.semanticDanger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: JarvisSpacing.sectionGap),
            FilledButton(
              key: saveKey,
              onPressed: saving ? null : onSave,
              style: FilledButton.styleFrom(
                minimumSize: const Size(
                  double.infinity,
                  JarvisSpacing.minTouchTarget,
                ),
              ),
              child: saving
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: JarvisSpacing.buttonGap),
                        Flexible(child: Text(tr('Saving...', 'Menyimpan...'))),
                      ],
                    )
                  : Text(saveLabel),
            ),
            if (secondaryAction != null) ...[
              const SizedBox(height: JarvisSpacing.buttonGap),
              secondaryAction!,
            ],
          ],
        ),
      ),
    );
  }
}
