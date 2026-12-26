import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../auth/auth_controller.dart';
import 'profile_sheet.dart';

final String _unknownOutcome =
    tr('No reply from the server. Your password may have changed. If you are asked to sign in, use the new password.', 'Server tidak menjawab. Kata sandi mungkin sudah berubah. Bila diminta masuk, pakai kata sandi baru.');

class PasswordChangeSheet extends StatefulWidget {
  const PasswordChangeSheet({super.key, required this.authController});

  final AuthController authController;

  @override
  State<PasswordChangeSheet> createState() => _PasswordChangeSheetState();
}

class _PasswordChangeSheetState extends State<PasswordChangeSheet> {
  final TextEditingController _current = TextEditingController();
  final TextEditingController _next = TextEditingController();
  final TextEditingController _confirm = TextEditingController();
  bool _showSecrets = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final problem = _current.text.isEmpty
        ? tr('Enter your current password.', 'Isi kata sandi saat ini.')
        : _next.text.runes.length < 8
        ? tr('New password must be at least 8 characters.', 'Kata sandi baru minimal 8 karakter.')
        : _next.text != _confirm.text
        ? tr('New passwords do not match.', 'Kedua kata sandi baru tidak sama.')
        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    String? failure;
    try {
      await widget.authController.changePassword(
        currentPassword: _current.text,
        newPassword: _next.text,
      );
    } on ApiException catch (e) {
      failure = e.statusCode == 0 ? _unknownOutcome : e.message;
    } catch (_) {
      // Anything else, such as a failed token write, happens after sending.
      failure = _unknownOutcome;
    }

    if (failure == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('Password changed. Other devices need to sign in again.', 'Kata sandi diganti. Perangkat lain harus masuk lagi.'),
          ),
        ),
      );
    }
    if (!mounted) {
      if (failure != null) {
        messenger.showSnackBar(SnackBar(content: Text(failure)));
      }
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

  Widget _field({
    required String keyName,
    required String label,
    required TextEditingController controller,
    String? helper,
    bool last = false,
  }) {
    return TextField(
      key: Key(keyName),
      controller: controller,
      obscureText: !_showSecrets,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onSubmitted: last ? (_) => _save() : null,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ProfileFormSheet(
      title: tr('Change Password', 'Ganti kata sandi'),
      fields: [
        _field(
          keyName: 'password_current_field',
          label: tr('Current password', 'Kata sandi saat ini'),
          controller: _current,
        ),
        _field(
          keyName: 'password_new_field',
          label: tr('New password', 'Kata sandi baru'),
          controller: _next,
          helper: tr('Use at least 8 characters.', 'Minimal 8 karakter.'),
        ),
        _field(
          keyName: 'password_confirm_field',
          label: tr('Confirm new password', 'Ulangi kata sandi baru'),
          controller: _confirm,
          last: true,
        ),
      ],
      showSecrets: _showSecrets,
      onToggleSecrets: () => setState(() => _showSecrets = !_showSecrets),
      error: _error,
      errorKey: const Key('password_error'),
      saveKey: const Key('password_save'),
      saveLabel: tr('Change Password', 'Ganti kata sandi'),
      saving: _saving,
      onSave: _save,
    );
  }
}
