import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import 'backup_sheets.dart';

void showBackupSheet(BuildContext context, AuthController auth) =>
    showProfileSheet(context, (_) => BackupSheet(authController: auth));

/// Backup and restore of the data on this phone.
class BackupCard extends StatelessWidget {
  const BackupCard({super.key, required this.authController});

  final AuthController authController;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final due = authController.backupDue;
    final buttonStyle = OutlinedButton.styleFrom(
      foregroundColor: tokens.textPrimary,
      side: BorderSide(color: tokens.borderStrong),
      minimumSize: const Size(double.infinity, JarvisSpacing.minTouchTarget),
      padding: const EdgeInsets.symmetric(horizontal: 12),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Backup', style: textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            [
              'Your data is only on this phone. A backup file brings it back '
                  'if the phone is lost.',
              if (authController.isBackupOverdue)
                'A new backup is due.'
              else if (due != null)
                'Next backup by '
                    '${MaterialLocalizations.of(context).formatShortDate(due.toLocal())}.',
            ].join(' '),
            style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
          const SizedBox(height: JarvisSpacing.sectionGap),
          OutlinedButton(
            key: const Key('profile_backup_button'),
            onPressed: () => showBackupSheet(context, authController),
            style: buttonStyle,
            child: const Text('Back Up Data'),
          ),
          const SizedBox(height: JarvisSpacing.buttonGap),
          OutlinedButton(
            key: const Key('profile_restore_button'),
            onPressed: () => startRestore(context, authController),
            style: buttonStyle,
            child: const Text('Restore Backup'),
          ),
        ],
      ),
    );
  }
}

/// Reminds the user when the last backup is older than a month.
class BackupNotice extends StatelessWidget {
  const BackupNotice({super.key, required this.authController});

  final AuthController authController;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: authController,
    builder: (context, _) => authController.isBackupOverdue
        ? MaterialBanner(
            key: const Key('backup_notice'),
            content: const Text(
              'Your data has no backup from the last 30 days.',
            ),
            actions: [
              TextButton(
                key: const Key('backup_notice_later'),
                onPressed: () => authController.planNextBackup(
                  after: const Duration(days: 7),
                ),
                child: const Text('Later'),
              ),
              TextButton(
                key: const Key('backup_notice_start'),
                onPressed: () => showBackupSheet(context, authController),
                child: const Text('Back Up'),
              ),
            ],
          )
        : const SizedBox.shrink(),
  );
}
