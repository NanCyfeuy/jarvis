import 'package:flutter/material.dart';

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
        ? 'Username is required.'
        : !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)
        ? 'Enter a valid email address.'
        : _password.text.isEmpty
        ? 'Enter your current password to save changes.'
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
      await widget.authController.updateAccount(
        changes: changes,
        currentPassword: _password.text,
      );
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = e.toString();
    }

    if (!mounted) {
      if (failure != null) {
        messenger.showSnackBar(
          SnackBar(content: Text('Account not updated: $failure')),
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
      title: 'Edit Account',
      fields: [
        TextField(
          key: const Key('account_username_field'),
          controller: _username,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Username'),
        ),
        TextField(
          key: const Key('account_email_field'),
          controller: _email,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Email'),
        ),
        TextField(
          key: const Key('account_password_field'),
          controller: _password,
          obscureText: !_showSecrets,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(labelText: 'Current password'),
        ),
      ],
      showSecrets: _showSecrets,
      onToggleSecrets: () => setState(() => _showSecrets = !_showSecrets),
      error: _error,
      errorKey: const Key('account_error'),
      saveKey: const Key('account_save'),
      saveLabel: 'Save Changes',
      saving: _saving,
      onSave: _save,
    );
  }
}
