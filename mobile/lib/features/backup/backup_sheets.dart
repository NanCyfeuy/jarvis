import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart' hide XFile;

import '../../core/network/api_models.dart';
import '../../core/on_device/on_device_server.dart';
import '../../core/theme.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';

typedef BackupShare =
    Future<ShareResult> Function(Uint8List bytes, String filename);
typedef BackupPick = Future<XFile?> Function();

const int _maxBackupBytes = 256 * 1024 * 1024;

Future<ShareResult> _share(Uint8List bytes, String filename) =>
    SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/octet-stream')],
        fileNameOverrides: [filename],
      ),
    );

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
        const SnackBar(content: Text('This file is too large for a backup.')),
      );
      return;
    }
    content = await file.readAsBytes();
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(content: Text('The file could not be read.')),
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

/// Makes an encrypted file of all data and hands it to the share sheet.
class BackupSheet extends StatefulWidget {
  const BackupSheet({
    super.key,
    required this.authController,
    this.share = _share,
  });

  final AuthController authController;
  final BackupShare share;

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

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final problem = _password.text.runes.length < 8
        ? 'The password must be at least 8 characters.'
        : _password.text != _confirm.text
        ? 'The passwords do not match.'
        : null;
    setState(() {
      _error = problem;
      _saving = problem == null;
    });
    if (problem != null) {
      return;
    }
    final auth = widget.authController;
    final messenger = ScaffoldMessenger.of(context);
    String? failure;
    var shared = false;
    try {
      final file = await auth.apiClient.createBackup(_password.text);
      final result = await widget.share(
        file.bytes,
        file.filename ?? 'jarvis.jarvisbackup',
      );
      shared = result.status != ShareResultStatus.dismissed;
      if (shared) {
        await auth.planNextBackup();
      }
    } on ApiException catch (e) {
      failure = e.message;
    } catch (_) {
      failure = 'The backup could not be shared.';
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _error = failure;
    });
    if (shared && failure == null) {
      closeProfileSheet(context);
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Backup made. Keep a copy outside this phone.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: 'Back Up Data',
    fields: [
      Text(
        'Makes one encrypted file with everything on this phone. Without the '
        'password nobody can open it, and a forgotten password cannot be '
        'recovered.',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
      ),
      _passwordField(
        key: const Key('backup_password_field'),
        label: 'Password for this file',
        controller: _password,
        visible: _visible,
        helper: 'Use at least 8 characters.',
      ),
      _passwordField(
        key: const Key('backup_confirm_field'),
        label: 'Confirm password',
        controller: _confirm,
        visible: _visible,
        onDone: _save,
      ),
    ],
    showSecrets: _visible,
    onToggleSecrets: () => setState(() => _visible = !_visible),
    error: _error,
    errorKey: const Key('backup_error'),
    saveKey: const Key('backup_save'),
    saveLabel: 'Make Backup',
    saving: _saving,
    onSave: _save,
  );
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
      setState(() => _error = 'Enter the password of this backup.');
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
      failure = 'Close JARVIS and open it again to finish.';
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
    title: 'Restore Backup',
    fields: [
      Text(
        widget.authController.currentUser == null
            ? 'JARVIS starts again with the data in this file.'
            : 'The data in this file replaces everything in JARVIS on this '
                  'phone. Then JARVIS starts again.',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
      ),
      _passwordField(
        key: const Key('restore_password_field'),
        label: 'Password of the backup',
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
    saveLabel: 'Restore',
    saving: _saving,
    onSave: _save,
  );
}
