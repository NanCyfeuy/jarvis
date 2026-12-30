import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart' hide XFile;

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../core/on_device/on_device_server.dart';
import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import 'auto_backup.dart';

/// Hands a backup to the phone. False means that the user cancelled.
typedef BackupExport = Future<bool> Function(Uint8List bytes, String filename);
typedef BackupPick = Future<XFile?> Function();

const int _maxBackupBytes = 256 * 1024 * 1024;

Future<bool> _saveToPhone(Uint8List bytes, String filename) async =>
    await const MethodChannel(
      'jarvis/device',
    ).invokeMethod<bool>('saveFile', {'name': filename, 'bytes': bytes}) ??
    false;

Future<bool> shareBackup(Uint8List bytes, String filename) async {
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/octet-stream')],
      fileNameOverrides: [filename],
    ),
  );
  return result.status != ShareResultStatus.dismissed;
}

/// The date is the one on the phone; the server works in UTC.
String backupFilename() {
  final date = DateTime.now().toIso8601String().substring(0, 10);
  return 'jarvis-$date.jarvisbackup';
}

/// Lets the user pick a backup file, then asks for its password.
Future<void> startRestore(
  BuildContext context,
  AuthController auth, {
  BackupPick pick = openFile,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final Uint8List content;
  try {
    // Android does not know the file type, so every file can be picked.
    final file = await pick();
    if (file == null) {
      return;
    }
    if (await file.length() > _maxBackupBytes) {
      messenger.showSnackBar(
        SnackBar(content: Text(tr('This file is too large for a backup.', 'Berkas ini terlalu besar untuk cadangan.'))),
      );
      return;
    }
    content = await file.readAsBytes();
  } catch (_) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('The file could not be read.', 'Berkas tidak bisa dibaca.'))),
    );
    return;
  }
  if (context.mounted) {
    await showProfileSheet(
      context,
      (_) => RestoreSheet(authController: auth, backup: content),
    );
  }
}

String? _passwordProblem(String password, String confirmation) =>
    password.runes.length < 8
    ? tr(
        'The password must be at least 8 characters.',
        'Kata sandi minimal 8 karakter.',
      )
    : password != confirmation
    ? tr('The passwords do not match.', 'Kedua kata sandi tidak sama.')
    : null;

Widget _passwordField({
  required Key key,
  required String label,
  required TextEditingController controller,
  required bool visible,
  String? helper,
  VoidCallback? onDone,
}) => TextField(
  key: key,
  controller: controller,
  obscureText: !visible,
  autocorrect: false,
  enableSuggestions: false,
  textInputAction: onDone == null ? TextInputAction.next : TextInputAction.done,
  onSubmitted: onDone == null ? null : (_) => onDone(),
  decoration: InputDecoration(
    labelText: label,
    helperText: helper,
    helperMaxLines: 3,
  ),
);

/// Makes an encrypted file of all data, to save or to share.
class BackupSheet extends StatefulWidget {
  const BackupSheet({
    super.key,
    required this.authController,
    this.saveToPhone = _saveToPhone,
    this.share = shareBackup,
    this.isCopy = false,
  });

  final AuthController authController;
  final BackupExport saveToPhone;
  final BackupExport share;

  /// Offers only to send the file to another app.
  final bool isCopy;

  @override
  State<BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends State<BackupSheet> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _saveBackup() => _make(isShared: widget.isCopy);

  Future<void> _make({required bool isShared}) async {
    if (_saving) {
      return;
    }
    final problem = _passwordProblem(_password.text, _confirm.text);
    setState(() {
      _error = problem;
      _saving = problem == null;
    });
    if (problem != null) {
      return;
    }
    final auth = widget.authController;
    final messenger = ScaffoldMessenger.of(context);
    final export = isShared ? widget.share : widget.saveToPhone;
    String? failure;
    var exported = false;
    try {
      final file = await auth.apiClient.createBackup(_password.text);
      final madeAt = DateTime.now();
      exported = await export(file.bytes, backupFilename());
      if (exported) {
        await (isShared
            ? auth.noteCopySent(of: madeAt)
            : auth.planNextBackup());
      }
    } on ApiException catch (e) {
      failure = e.message;
    } catch (_) {
      failure = tr('The backup could not be saved.', 'Cadangan belum tersimpan.');
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _error = failure;
    });
    if (exported && failure == null) {
      closeProfileSheet(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            isShared
                ? tr('Backup handed over.', 'Cadangan diteruskan.')
                : tr(
                    'Backup made. Keep a copy outside this phone.',
                    'Cadangan dibuat. Simpan salinannya di luar HP ini.',
                  ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: widget.isCopy
        ? tr('Send a copy', 'Kirim salinan')
        : tr('Back Up Data', 'Buat cadangan'),
    fields: [
      Text(
        tr('Makes one encrypted file with everything on this phone, also the photos in your notes. Without the password nobody can open it, and a forgotten password cannot be recovered.', 'Membuat satu berkas terenkripsi berisi semua data di HP ini, termasuk foto di catatan. Tanpa kata sandinya tidak ada yang bisa membukanya, dan kata sandi yang lupa tidak bisa dipulihkan.'),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
      ),
      _passwordField(
        key: const Key('backup_password_field'),
        label: tr('Password for this file', 'Kata sandi untuk berkas ini'),
        controller: _password,
        visible: _visible,
        helper: tr('Use at least 8 characters.', 'Minimal 8 karakter.'),
      ),
      _passwordField(
        key: const Key('backup_confirm_field'),
        label: tr('Confirm password', 'Ulangi kata sandi'),
        controller: _confirm,
        visible: _visible,
        onDone: _saveBackup,
      ),
    ],
    showSecrets: _visible,
    onToggleSecrets: () => setState(() => _visible = !_visible),
    error: _error,
    errorKey: const Key('backup_error'),
    saveKey: const Key('backup_save'),
    saveLabel: widget.isCopy
        ? tr('Choose where to send it', 'Pilih tujuan')
        : tr('Save Backup', 'Simpan cadangan'),
    saving: _saving,
    onSave: _saveBackup,
    secondaryAction: widget.isCopy
        ? null
        : TextButton(
            key: const Key('backup_share'),
            onPressed: _saving ? null : () => _make(isShared: true),
            style: TextButton.styleFrom(
              minimumSize: const Size(
                double.infinity,
                JarvisSpacing.minTouchTarget,
              ),
            ),
            child: Text(tr('Share Instead', 'Bagikan saja')),
          ),
  );
}

/// Sets the password of the automatic backups, and their folder when there is
/// none yet.
class AutoBackupSheet extends StatefulWidget {
  const AutoBackupSheet({super.key, required this.autoBackup});

  final AutoBackup autoBackup;

  @override
  State<AutoBackupSheet> createState() => _AutoBackupSheetState();
}

class _AutoBackupSheetState extends State<AutoBackupSheet> {
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final problem = _passwordProblem(_password.text, _confirm.text);
    setState(() {
      _error = problem;
      _saving = problem == null;
    });
    if (problem != null) {
      return;
    }
    final auto = widget.autoBackup;
    String? failure;
    var folder = auto.folder;
    try {
      folder ??= await auto.pickFolder();
      if (folder == null) {
        failure = tr(
          'Choose a folder for the files.',
          'Pilih folder untuk berkasnya.',
        );
      }
    } catch (_) {
      failure = tr(
        'This folder cannot be used.',
        'Folder ini tidak bisa dipakai.',
      );
    }
    if (folder != null) {
      // The page shows how the first backup goes.
      unawaited(auto.turnOn(password: _password.text, folder: folder));
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _error = failure;
    });
    if (failure == null) {
      closeProfileSheet(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isOn = widget.autoBackup.isOn;
    final needsFolder = widget.autoBackup.folder == null;
    return ProfileFormSheet(
      title: isOn
          ? tr('New password', 'Kata sandi baru')
          : tr('Back up automatically', 'Cadangkan otomatis'),
      fields: [
        Text(
          isOn
              ? tr(
                  'The next files get this password. Files that exist already '
                      'keep the old one. Write both down.',
                  'Berkas berikutnya memakai kata sandi ini. Berkas yang sudah '
                      'ada tetap memakai yang lama. Catat keduanya.',
                )
              : tr(
                  'JARVIS makes an encrypted file when you open it and a backup '
                      'is due. Without this password nobody can open the file, '
                      'and JARVIS cannot tell you the password later. Write it '
                      'down outside this phone.',
                  'JARVIS membuat berkas terenkripsi saat Anda membukanya dan '
                      'sudah waktunya. Tanpa kata sandi ini tidak ada yang bisa '
                      'membuka berkasnya, dan JARVIS tidak bisa memberitahukannya '
                      'nanti. Catat di luar HP ini.',
                ),
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
        ),
        _passwordField(
          key: const Key('auto_backup_password_field'),
          label: tr('Password for the backups', 'Kata sandi cadangan'),
          controller: _password,
          visible: _visible,
          helper: tr('Use at least 8 characters.', 'Minimal 8 karakter.'),
        ),
        _passwordField(
          key: const Key('auto_backup_confirm_field'),
          label: tr('Confirm password', 'Ulangi kata sandi'),
          controller: _confirm,
          visible: _visible,
          onDone: _save,
        ),
        if (needsFolder)
          Text(
            tr(
              'Next, make or choose a folder, such as Documents/JARVIS. Android '
                  'does not allow the Download folder itself.',
              'Setelah ini, buat atau pilih folder, misalnya Documents/JARVIS. '
                  'Android tidak mengizinkan folder Download itu sendiri.',
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: context.jarvis.textSecondary,
            ),
          ),
      ],
      showSecrets: _visible,
      onToggleSecrets: () => setState(() => _visible = !_visible),
      error: _error,
      errorKey: const Key('auto_backup_error'),
      saveKey: const Key('auto_backup_save'),
      saveLabel: needsFolder
          ? tr('Choose the folder', 'Pilih folder')
          : tr('Save', 'Simpan'),
      saving: _saving,
      onSave: _save,
    );
  }
}

/// Replaces the data on this phone with [backup].
class RestoreSheet extends StatefulWidget {
  const RestoreSheet({
    super.key,
    required this.authController,
    required this.backup,
  });

  final AuthController authController;
  final Uint8List backup;

  @override
  State<RestoreSheet> createState() => _RestoreSheetState();
}

class _RestoreSheetState extends State<RestoreSheet> {
  final TextEditingController _password = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    if (_password.text.isEmpty) {
      setState(() => _error = tr('Enter the password of this backup.', 'Isi kata sandi cadangan ini.'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    String? failure;
    try {
      await widget.authController.restoreBackup(widget.backup, _password.text);
    } on ApiException catch (e) {
      failure = e.message;
    } on OnDeviceStartException catch (e) {
      failure = e.message;
    } catch (_) {
      failure = tr('Close JARVIS and open it again to finish.', 'Tutup JARVIS lalu buka lagi untuk menyelesaikan.');
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _error = failure;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: tr('Restore Backup', 'Pulihkan cadangan'),
    fields: [
      Text(
        widget.authController.currentUser == null
            ? tr('JARVIS starts again with the data in this file.', 'JARVIS dimulai ulang dengan data di berkas ini.')
            : tr('The data in this file replaces everything in JARVIS on this phone. Then JARVIS starts again.', 'Data di berkas ini menggantikan semua isi JARVIS di HP ini. Setelah itu JARVIS dimulai ulang.'),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
      ),
      _passwordField(
        key: const Key('restore_password_field'),
        label: tr('Password of the backup', 'Kata sandi cadangan'),
        controller: _password,
        visible: _visible,
        onDone: _save,
      ),
    ],
    showSecrets: _visible,
    onToggleSecrets: () => setState(() => _visible = !_visible),
    error: _error,
    errorKey: const Key('restore_error'),
    saveKey: const Key('restore_save'),
    saveLabel: tr('Restore', 'Pulihkan'),
    saving: _saving,
    onSave: _save,
  );
}
