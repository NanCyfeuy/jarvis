import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import '../profile/settings_page.dart';
import 'auto_backup.dart';
import 'backup_card.dart';
import 'backup_sheets.dart';

String _intervalName(BackupInterval interval) => switch (interval) {
  BackupInterval.daily => tr('Daily', 'Tiap hari'),
  BackupInterval.weekly => tr('Weekly', 'Tiap minggu'),
  BackupInterval.monthly => tr('Monthly', 'Tiap bulan'),
};

String _moment(DateTime time) {
  final local = time.toLocal();
  return '${formatDay(local)}, ${formatTime(local)}';
}

String _sizeName(int bytes) {
  if (bytes < 1000000) {
    return '${(bytes / 1000).ceil()} KB';
  }
  final text = (bytes / 1000000).toStringAsFixed(1);
  return '${tr(text, text.replaceAll('.', ','))} MB';
}

enum _FileAction { send, restore }

void openBackupPage(BuildContext context, AuthController auth) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => BackupPage(authController: auth)),
    );

/// Backups on this phone, the copies outside it, and restoring one.
class BackupPage extends StatefulWidget {
  const BackupPage({
    super.key,
    required this.authController,
    this.share = shareBackup,
  });

  final AuthController authController;
  final BackupExport share;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  AuthController get _auth => widget.authController;
  AutoBackup get _auto => _auth.autoBackup;

  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_auto.refreshFiles());
  }

  void _say(String text) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _switch(bool isOn) async {
    if (isOn) {
      await _askPassword();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          tr('Stop automatic backups?', 'Hentikan cadangan otomatis?'),
        ),
        content: Text(
          tr(
            'The files stay in their folder. JARVIS forgets the password, but '
                'you still need it to open them.',
            'Berkasnya tetap ada di foldernya. JARVIS melupakan kata sandinya, '
                'tetapi Anda tetap membutuhkannya untuk membuka berkas itu.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          TextButton(
            key: const Key('auto_backup_stop'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Stop', 'Hentikan')),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _auto.turnOff();
    }
  }

  Future<void> _askPassword() => showProfileSheet(
    context,
    (_) => AutoBackupSheet(autoBackup: _auto),
  );

  Future<void> _chooseInterval() async {
    final interval = await showChoiceSheet(
      context,
      title: tr('How often', 'Seberapa sering'),
      options: {
        for (final item in BackupInterval.values) item: _intervalName(item),
      },
      selected: _auto.interval,
    );
    if (interval != null) {
      await _auto.setInterval(interval);
    }
  }

  Future<void> _chooseFolder() async {
    try {
      final folder = await _auto.pickFolder();
      if (folder != null) {
        await _auto.changeFolder(folder);
      }
    } catch (_) {
      if (mounted) {
        _say(
          tr('This folder cannot be used.', 'Folder ini tidak bisa dipakai.'),
        );
      }
    }
  }

  Future<void> _sendCopy() async {
    if (!_auto.isOn) {
      await showProfileSheet(
        context,
        (_) => BackupSheet(
          authController: _auth,
          share: widget.share,
          isCopy: true,
        ),
      );
      return;
    }
    setState(() => _isSending = true);
    try {
      await _send(await _auto.makeCopy(), backupFilename(), DateTime.now());
    } on ApiException catch (e) {
      if (mounted) {
        _say(e.message);
      }
    } catch (_) {
      if (mounted) {
        _say(tr('The copy was not sent.', 'Salinannya belum terkirim.'));
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  Future<void> _send(Uint8List bytes, String name, DateTime madeAt) async {
    if (await widget.share(bytes, name)) {
      await _auth.noteCopySent(of: madeAt);
    }
  }

  Future<void> _openFile(StoredBackup file) async {
    final action = await showChoiceSheet<_FileAction>(
      context,
      title: tr(
        'Backup of ${_moment(file.madeAt)}',
        'Cadangan ${_moment(file.madeAt)}',
      ),
      options: {
        _FileAction.send: tr('Send a copy', 'Kirim salinan'),
        _FileAction.restore: tr('Restore it', 'Pulihkan'),
      },
      selected: null,
    );
    if (action == null || !mounted) {
      return;
    }
    if (action == _FileAction.restore) {
      await startRestore(
        context,
        _auth,
        pick: () async => XFile.fromData(await _auto.read(file)),
      );
      return;
    }
    try {
      await _send(await _auto.read(file), file.name, file.madeAt);
    } catch (_) {
      if (mounted) {
        _say(tr('The copy was not sent.', 'Salinannya belum terkirim.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_auth, _auto]),
    builder: (context, _) {
      final files = _auto.files;
      return SubPage(
        title: tr('Backup', 'Cadangan'),
        children: [
          _CopyState(copyOf: _auto.copyOf),
          if (_auto.failure != null) _failureCard(),
          _automaticCard(),
          _copyCard(),
          if (files.isNotEmpty)
            AppCard(
              title: tr('Stored', 'Tersimpan'),
              children: [
                for (final file in files)
                  ValueRow(
                    key: Key('backup_file_${file.name}'),
                    icon: LucideIcons.fileText,
                    label: _moment(file.madeAt),
                    value: _sizeName(file.size),
                    onTap: () => _openFile(file),
                  ),
              ],
            ),
          BackupCard(authController: _auth),
          SettingsNote(_note()),
        ],
      );
    },
  );

  String _note() {
    final folder = _auto.folder;
    if (!_auto.isOn || folder == null) {
      return tr(
        'JARVIS keeps your data only on this phone, and uninstalling JARVIS '
            'deletes it. A backup file outside the phone brings it back.',
        'JARVIS menyimpan data hanya di HP ini, dan data itu terhapus kalau '
            'JARVIS dihapus. Berkas cadangan di luar HP bisa mengembalikannya.',
      );
    }
    return tr(
      'The files are in the folder ${folder.name}. They stay when JARVIS is '
          'uninstalled, but not when the phone is lost or reset. JARVIS keeps '
          'its newest ${AutoBackup.keptFiles} and deletes no other files.',
      'Berkasnya ada di folder ${folder.name}. Berkas itu tetap ada kalau '
          'JARVIS dihapus, tetapi tidak kalau HP hilang atau direset. JARVIS '
          'menyimpan ${AutoBackup.keptFiles} berkas terbarunya dan tidak '
          'menghapus berkas lain.',
    );
  }

  Widget _failureCard() {
    final isFolder = _auto.failure == BackupFailure.folder;
    return AppCard(
      key: const Key('auto_backup_failure'),
      children: [
        AppRow(
          leading: const IconBubble(LucideIcons.circleAlert, JarvisHue.red),
          title: tr('Backup failed', 'Cadangan gagal'),
          subtitleWidget: Text(
            _auto.failureText,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        _button(
          key: const Key('auto_backup_retry'),
          label: isFolder
              ? tr('Choose the folder', 'Pilih folder')
              : tr('Try again', 'Coba lagi'),
          onPressed: _auto.isRunning
              ? null
              : isFolder
              ? _chooseFolder
              : _auto.retry,
        ),
      ],
    );
  }

  Widget _automaticCard() {
    final isOn = _auto.isOn;
    final isRunning = _auto.isRunning;
    final last = _auto.lastAt;
    return AppCard(
      title: tr('Automatic', 'Otomatis'),
      children: [
        SwitchRow(
          switchKey: const Key('auto_backup_switch'),
          title: tr('Back up automatically', 'Cadangkan otomatis'),
          subtitle: tr('When JARVIS is opened', 'Saat JARVIS dibuka'),
          value: isOn,
          onChanged: isRunning ? null : _switch,
        ),
        if (isOn) ...[
          ValueRow(
            key: const Key('auto_backup_interval'),
            icon: LucideIcons.calendarDays,
            label: tr('How often', 'Seberapa sering'),
            value: _intervalName(_auto.interval),
            onTap: isRunning ? null : _chooseInterval,
          ),
          ValueRow(
            key: const Key('auto_backup_folder'),
            icon: LucideIcons.folderDown,
            label: tr('Folder', 'Folder'),
            value: _auto.folder!.name,
            onTap: isRunning ? null : _chooseFolder,
          ),
          ValueRow(
            key: const Key('auto_backup_password'),
            icon: LucideIcons.lock,
            label: tr('Password', 'Kata sandi'),
            value: tr('Set', 'Sudah diatur'),
            onTap: isRunning ? null : _askPassword,
          ),
          ValueRow(
            key: const Key('auto_backup_last'),
            icon: LucideIcons.history,
            label: tr('Last backup', 'Cadangan terakhir'),
            value: isRunning
                ? tr('Being made...', 'Sedang dibuat...')
                : last == null
                ? tr('None yet', 'Belum ada')
                : _moment(last),
          ),
        ],
      ],
    );
  }

  Widget _copyCard() {
    final copyOf = _auto.copyOf;
    return AppCard(
      title: tr('If the phone is lost', 'Kalau HP hilang'),
      children: [
        AppRow(
          key: const Key('backup_copy'),
          leading: Icon(
            LucideIcons.share2,
            size: 22,
            color: context.jarvis.textPrimary,
          ),
          title: tr('Copy outside the phone', 'Salinan di luar HP'),
          subtitleWidget: Text(
            copyOf == null
                ? tr('Never sent', 'Belum pernah dikirim')
                : tr(
                    'Last sent: data of ${_moment(copyOf)}. JARVIS cannot check '
                        'that it arrived.',
                    'Terakhir dikirim: data ${_moment(copyOf)}. JARVIS tidak '
                        'bisa memeriksa apakah sudah sampai.',
                  ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        _button(
          key: const Key('backup_send_copy'),
          label: _isSending
              ? tr('Making the copy...', 'Membuat salinan...')
              : tr('Send a copy', 'Kirim salinan'),
          onPressed: _isSending ? null : _sendCopy,
        ),
      ],
    );
  }

  Widget _button({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
  }) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
    child: SizedBox(
      width: double.infinity,
      child: OutlinedButton(key: key, onPressed: onPressed, child: Text(label)),
    ),
  );
}

/// Says whether anything would be left without this phone.
class _CopyState extends StatelessWidget {
  const _CopyState({required this.copyOf});

  final DateTime? copyOf;

  @override
  Widget build(BuildContext context) {
    final copyOf = this.copyOf?.toLocal();
    final isOld =
        copyOf != null && daysBetween(copyOf, DateTime.now()) > 30;
    final day = copyOf == null ? '' : formatShortDay(copyOf);
    return AppCard(
      children: [
        AppRow(
          key: const Key('backup_state'),
          minHeight: 72,
          leading: IconBubble(
            copyOf == null || isOld
                ? LucideIcons.triangleAlert
                : LucideIcons.hardDriveDownload,
            copyOf == null || isOld ? JarvisHue.orange : JarvisHue.green,
          ),
          title: copyOf == null
              ? tr('No copy was sent', 'Salinan belum dikirim')
              : isOld
              ? tr('The copy is old', 'Salinan sudah lama')
              : tr('A copy was sent', 'Salinan sudah dikirim'),
          subtitleWidget: Text(
            copyOf == null
                ? tr(
                    'If the phone is lost, your data is lost too.',
                    'Kalau HP hilang, data Anda ikut hilang.',
                  )
                : tr(
                    'It has the data up to $day. Anything newer is only on '
                        'this phone.',
                    'Isinya data sampai $day. Yang lebih baru hanya ada di HP '
                        'ini.',
                  ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
