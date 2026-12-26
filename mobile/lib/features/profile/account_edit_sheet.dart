import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../auth/auth_controller.dart';
import 'profile_sheet.dart';

class AccountEditSheet extends StatefulWidget {
  const AccountEditSheet({super.key, required this.authController});

  final AuthController authController;

  @override
  State<AccountEditSheet> createState() => _AccountEditSheetState();
}

class _AccountEditSheetState extends State<AccountEditSheet> {
  late final String _initialUsername =
      widget.authController.currentUser?.username ?? '';
  late final String _initialEmail =
      widget.authController.currentUser?.email ?? '';
  late final TextEditingController _username = TextEditingController(
    text: _initialUsername,
  );
  late final TextEditingController _email = TextEditingController(
    text: _initialEmail,
  );
  final TextEditingController _password = TextEditingController();

  /// On this phone the owner has a name, but no email or password.
  late final bool _nameOnly = widget.authController.isOnDevice;
  bool _showSecrets = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final username = _username.text.trim();
    final email = _email.text.trim().toLowerCase();
    final changes = <String, String>{
      if (username != _initialUsername) 'username': username,
      if (email != _initialEmail.toLowerCase()) 'email': email,
    };
    if (changes.isEmpty) {
      closeProfileSheet(context);
      return;
    }
    final problem = username.isEmpty
        ? (_nameOnly ? tr('Enter a name.', 'Isi nama.') : tr('Username is required.', 'Nama pengguna wajib diisi.'))
        : _nameOnly
        ? null
        : !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)
        ? tr('Enter a valid email address.', 'Isi alamat email yang benar.')
        : _password.text.isEmpty
        ? tr('Enter your current password to save changes.', 'Isi kata sandi saat ini untuk menyimpan perubahan.')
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
      if (_nameOnly) {
        await widget.authController.renameOwner(username);
      } else {
        await widget.authController.updateAccount(
          changes: changes,
          currentPassword: _password.text,
        );
      }
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = e.toString();
    }

    if (!mounted) {
      if (failure != null) {
        messenger.showSnackBar(
          SnackBar(content: Text(tr('Account not updated: $failure', 'Akun belum diubah: $failure'))),
        );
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

  @override
  Widget build(BuildContext context) {
    return ProfileFormSheet(
      title: _nameOnly ? tr('Edit Name', 'Ubah nama') : tr('Edit Account', 'Ubah akun'),
      fields: [
        TextField(
          key: const Key('account_username_field'),
          controller: _username,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: _nameOnly
              ? TextInputAction.done
              : TextInputAction.next,
          onSubmitted: _nameOnly ? (_) => _save() : null,
          inputFormatters: [
            if (_nameOnly) LengthLimitingTextInputFormatter(100),
          ],
          decoration: InputDecoration(
            labelText: _nameOnly ? tr('Name', 'Nama') : tr('Username', 'Nama pengguna'),
          ),
        ),
        if (!_nameOnly)
          TextField(
            key: const Key('account_email_field'),
            controller: _email,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(labelText: tr('Email', 'Email')),
          ),
        if (!_nameOnly)
          TextField(
            key: const Key('account_password_field'),
            controller: _password,
            obscureText: !_showSecrets,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(labelText: tr('Current password', 'Kata sandi saat ini')),
          ),
      ],
      showSecrets: _showSecrets,
      onToggleSecrets: _nameOnly
          ? null
          : () => setState(() => _showSecrets = !_showSecrets),
      error: _error,
      errorKey: const Key('account_error'),
      saveKey: const Key('account_save'),
      saveLabel: tr('Save Changes', 'Simpan perubahan'),
      saving: _saving,
      onSave: _save,
    );
  }
}
