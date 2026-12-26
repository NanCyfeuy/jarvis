import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';

/// Takes the user's own Google OAuth client, which the server inside the app
/// needs for every Google account.
class GoogleClientSheet extends StatefulWidget {
  const GoogleClientSheet({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<GoogleClientSheet> createState() => _GoogleClientSheetState();
}

class _GoogleClientSheetState extends State<GoogleClientSheet> {
  final TextEditingController _id = TextEditingController();
  final TextEditingController _secret = TextEditingController();
  bool _visible = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    final problem = !_id.text.trim().endsWith('.apps.googleusercontent.com')
        ? tr('The client ID ends with .apps.googleusercontent.com.', 'Client ID berakhiran .apps.googleusercontent.com.')
        : _secret.text.trim().isEmpty
        ? tr('Enter the client secret.', 'Isi client secret.')
        : null;
    setState(() {
      _error = problem;
      _saving = problem == null;
    });
    if (problem != null) {
      return;
    }
    final failure = await widget.controller.saveGoogleClient(
      clientId: _id.text,
      clientSecret: _secret.text,
    );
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
  Widget build(BuildContext context) => ProfileFormSheet(
    title: 'Google Client',
    fields: [
      Text(
        tr('Google needs a client of your own. In the Google Cloud console, make a project, turn on the Calendar, Gmail, and Drive APIs, and create an OAuth client of the type "Desktop app". The same client works for all three.', 'Google meminta client milik Anda sendiri. Di Google Cloud Console, buat proyek, nyalakan API Calendar, Gmail, dan Drive, lalu buat OAuth client jenis "Desktop app". Satu client cukup untuk ketiganya.'),
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: context.jarvis.textSecondary),
      ),
      TextField(
        key: const Key('google_client_id_field'),
        controller: _id,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(
          labelText: 'Client ID',
          hintText: '...apps.googleusercontent.com',
        ),
      ),
      TextField(
        key: const Key('google_client_secret_field'),
        controller: _secret,
        obscureText: !_visible,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(labelText: 'Client secret'),
      ),
    ],
    showSecrets: _visible,
    onToggleSecrets: () => setState(() => _visible = !_visible),
    error: _error,
    errorKey: const Key('google_client_error'),
    saveKey: const Key('google_client_save'),
    saveLabel: tr('Save', 'Simpan'),
    saving: _saving,
    onSave: _save,
  );
}
