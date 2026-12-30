import 'package:flutter/material.dart';

import '../../core/assistant_name.dart';
import '../../core/device/home_shortcut.dart';
import '../../core/l10n.dart';
import 'profile_sheet.dart';

/// Adds a button to the home screen with a name that the user chooses, because
/// Android does not let an app rename itself.
class ShortcutSheet extends StatefulWidget {
  const ShortcutSheet({super.key, this.device = const HomeShortcut()});

  final HomeShortcut device;

  @override
  State<ShortcutSheet> createState() => _ShortcutSheetState();
}

class _ShortcutSheetState extends State<ShortcutSheet> {
  final TextEditingController _name = TextEditingController(
    text: assistantName,
  );
  bool _isAsking = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_isAsking) {
      return;
    }
    setState(() {
      _isAsking = true;
      _error = null;
    });
    final isAsked = await widget.device.add(
      cleanName(_name.text) ?? assistantName,
    );
    if (!mounted) {
      return;
    }
    if (isAsked) {
      closeProfileSheet(context);
      return;
    }
    setState(() {
      _isAsking = false;
      _error = tr(
        'The home screen of this phone does not take shortcuts from apps.',
        'Layar utama HP ini tidak menerima pintasan dari aplikasi.',
      );
    });
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: tr('Shortcut with its own name', 'Pintasan dengan nama sendiri'),
    fields: [
      TextField(
        key: const Key('shortcut_name_field'),
        controller: _name,
        autocorrect: false,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        inputFormatters: const [NameLengthFormatter()],
        onSubmitted: (_) => _add(),
        decoration: InputDecoration(
          labelText: tr('Name', 'Nama'),
          hintText: assistantName,
          floatingLabelBehavior: FloatingLabelBehavior.always,
        ),
      ),
      Text(
        tr(
          'It opens the app and has its present icon. The first icon stays '
              'JARVIS. If nothing appears, allow shortcuts for JARVIS in the '
              'phone settings.',
          'Pintasan ini membuka aplikasi dan memakai ikonnya sekarang. Ikon '
              'yang pertama tetap bernama JARVIS. Kalau tidak muncul apa-apa, '
              'izinkan pintasan untuk JARVIS di setelan HP.',
        ),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
    error: _error,
    errorKey: const Key('shortcut_error'),
    saveKey: const Key('shortcut_add'),
    saveLabel: tr('Add', 'Tambah'),
    saving: _isAsking,
    onSave: _add,
  );
}
