import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import 'auto_backup.dart';
import 'backup_page.dart';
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
    return AppCard(
      children: [
        ValueRow(
          key: const Key('profile_backup_button'),
          icon: LucideIcons.hardDriveDownload,
          label: tr('Back up data', 'Buat cadangan'),
          value: authController.autoBackup.isOn || due == null
              ? ''
              : authController.isBackupOverdue
              ? tr('Due now', 'Perlu dibuat')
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
    );
  }
}

/// Tells about a failed automatic backup, and reminds the user when the last
/// backup that they made or sent is older than a month.
class BackupNotice extends StatelessWidget {
  const BackupNotice({super.key, required this.authController});

  final AuthController authController;

  AutoBackup get _auto => authController.autoBackup;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([authController, _auto]),
    builder: (context, _) => authController.isOnDevice && _auto.showsNotice
        ? MaterialBanner(
            key: const Key('auto_backup_notice'),
            content: Text(
              '${tr('The automatic backup failed.', 'Cadangan otomatis gagal.')} '
              '${_auto.failureText}',
            ),
            actions: [
              TextButton(
                key: const Key('auto_backup_notice_later'),
                onPressed: _auto.hideNotice,
                child: Text(tr('Later', 'Nanti')),
              ),
              TextButton(
                key: const Key('auto_backup_notice_open'),
                onPressed: () => openBackupPage(context, authController),
                child: Text(tr('Open Backup', 'Buka Cadangan')),
              ),
            ],
          )
        : authController.isBackupOverdue
        ? MaterialBanner(
            key: const Key('backup_notice'),
            content: Text(
              _auto.isOn
                  ? tr(
                      'No copy of your data has left this phone in the last 30 '
                          'days.',
                      'Belum ada salinan data yang keluar dari HP ini dalam 30 '
                          'hari terakhir.',
                    )
                  : tr('Your data has no backup from the last 30 days.', 'Data Anda belum dicadangkan dalam 30 hari terakhir.'),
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
                onPressed: () => _auto.isOn
                    ? openBackupPage(context, authController)
                    : showBackupSheet(context, authController),
                child: Text(
                  _auto.isOn
                      ? tr('Open Backup', 'Buka Cadangan')
                      : tr('Back Up', 'Cadangkan'),
                ),
              ),
            ],
          )
        : const SizedBox.shrink(),
  );
}
