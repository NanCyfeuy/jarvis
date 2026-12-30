import 'package:flutter/material.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import 'profile_controller.dart';
import 'profile_sheet.dart';

/// How the assistant and the user call each other.
class NamesSheet extends StatefulWidget {
  const NamesSheet({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<NamesSheet> createState() => _NamesSheetState();
}

class _NamesSheetState extends State<NamesSheet> {
  late final TextEditingController _assistant = TextEditingController(
    text: widget.controller.preferences?.assistantName,
  );
  late final TextEditingController _user = TextEditingController(
    text: widget.controller.preferences?.userAddress,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _assistant.dispose();
    _user.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final isSaved = await widget.controller.updatePreferences({
      'assistant_name': cleanName(_assistant.text),
      'user_address': cleanName(_user.text),
    });
    if (!mounted) {
      return;
    }
    setState(() {
      _saving = false;
      _error = isSaved
          ? null
          : widget.controller.errorMessage ??
                tr('Not saved. Try again.', 'Belum tersimpan. Coba lagi.');
    });
    if (isSaved) {
      closeProfileSheet(context);
    }
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: tr('Names', 'Nama'),
    fields: [
      TextField(
        key: const Key('assistant_name_field'),
        controller: _assistant,
        autocorrect: false,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        inputFormatters: const [NameLengthFormatter()],
        decoration: InputDecoration(
          labelText: tr('Name of the assistant', 'Nama asisten'),
          hintText: kAppName,
          floatingLabelBehavior: FloatingLabelBehavior.always,
        ),
      ),
      TextField(
        key: const Key('user_address_field'),
        controller: _user,
        autocorrect: false,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        inputFormatters: const [NameLengthFormatter()],
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: tr('What it calls you', 'Panggilan untuk Anda'),
          hintText: tr('May stay empty', 'Boleh kosong'),
          floatingLabelBehavior: FloatingLabelBehavior.always,
        ),
      ),
    ],
    error: _error,
    errorKey: const Key('names_error'),
    saveKey: const Key('names_save'),
    saveLabel: tr('Save', 'Simpan'),
    saving: _saving,
    onSave: _save,
  );
}
