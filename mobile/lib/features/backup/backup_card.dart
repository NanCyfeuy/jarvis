import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import '../profile/settings_page.dart';
import 'backup_sheets.dart';

void showBackupSheet(BuildContext context, AuthController auth) =>
    showProfileSheet(context, (_) => BackupSheet(authController: auth));

/// Backup and restore of the data on this phone.
class BackupCard extends StatelessWidget {
  const BackupCard({super.key, required this.authController});

  final AuthController authController;

  @override
  Widget build(BuildContext context) {
    final due = authController.backupDue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          children: [
            ValueRow(
              key: const Key('profile_backup_button'),
              icon: LucideIcons.hardDriveDownload,
              label: tr('Back up data', 'Buat cadangan'),
              value: authController.isBackupOverdue
                  ? tr('Due now', 'Perlu dibuat')
                  : due == null
                  ? ''
                  : tr(
                      'by ${formatShortDay(due.toLocal())}',
                      'sebelum ${formatShortDay(due.toLocal())}',
                    ),
              onTap: () => showBackupSheet(context, authController),
            ),
            ValueRow(
              key: const Key('profile_restore_button'),
              icon: LucideIcons.rotateCcw,
              label: tr('Restore a backup', 'Pulihkan cadangan'),
              onTap: () => startRestore(context, authController),
            ),
          ],
        ),
        const SizedBox(height: JarvisSpacing.sectionGap),
        SettingsNote(
          tr(
            'Your data is only on this phone. A backup file brings it back if '
                'the phone is lost.',
            'Data Anda hanya ada di HP ini. Berkas cadangan mengembalikannya '
                'bila HP hilang.',
          ),
        ),
      ],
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
            content: Text(
              tr('Your data has no backup from the last 30 days.', 'Data Anda belum dicadangkan dalam 30 hari terakhir.'),
            ),
            actions: [
              TextButton(
                key: const Key('backup_notice_later'),
                onPressed: () => authController.planNextBackup(
                  after: const Duration(days: 7),
                ),
                child: Text(tr('Later', 'Nanti')),
              ),
              TextButton(
                key: const Key('backup_notice_start'),
                onPressed: () => showBackupSheet(context, authController),
                child: Text(tr('Back Up', 'Cadangkan')),
              ),
            ],
          )
        : const SizedBox.shrink(),
  );
}
