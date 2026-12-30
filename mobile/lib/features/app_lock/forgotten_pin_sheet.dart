import 'package:flutter/material.dart';

import '../../core/device/lock_device.dart';
import '../../core/l10n.dart';
import '../../core/network/api_models.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../profile/profile_sheet.dart';
import 'app_lock.dart';
import 'pin_pad.dart';

/// Lets the user show in another way who they are, and choose a new PIN.
Future<void> showForgottenPinSheet(
  BuildContext context,
  AuthController authController,
) async {
  final navigator = Navigator.of(context);
  var isKnown = false;
  await showProfileSheet(
    context,
    (_) => _ProofSheet(
      authController: authController,
      onProved: () => isKnown = true,
    ),
  );
  if (!isKnown) {
    return;
  }
  final pin = await navigator.push(
    MaterialPageRoute<String>(builder: (_) => const NewPinPage()),
  );
  if (pin != null) {
    await authController.appLock.usePin(pin);
    authController.appLock.open();
  }
}

class _ProofSheet extends StatefulWidget {
  const _ProofSheet({required this.authController, required this.onProved});

  final AuthController authController;
  final VoidCallback onProved;

  @override
  State<_ProofSheet> createState() => _ProofSheetState();
}

class _ProofSheetState extends State<_ProofSheet> {
  final TextEditingController _password = TextEditingController();
  bool _showsPassword = false;
  bool _isChecking = false;
  String? _error;

  AuthController get _auth => widget.authController;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_isChecking) {
      return;
    }
    setState(() {
      _isChecking = true;
      _error = null;
    });
    final error = _auth.isOnDevice ? await _askPhone() : await _askServer();
    if (!mounted) {
      return;
    }
    if (error == null) {
      widget.onProved();
      closeProfileSheet(context);
    } else {
      setState(() {
        _isChecking = false;
        _error = error;
      });
    }
  }

  /// Data on the phone has no password. The lock of the phone stands for it.
  Future<String?> _askPhone() async {
    final device = _auth.appLock.device;
    if (!await device.hasPhoneLock()) {
      return tr(
        'This phone has no lock. Set a PIN, a pattern or a fingerprint in its '
            'settings, then come back.',
        'HP ini belum punya kunci. Pasang PIN, pola, atau sidik jari di '
            'setelan HP, lalu kembali ke sini.',
      );
    }
    final answer = await device.ask(
      tr('Choose a new PIN', 'Ganti PIN'),
      fingerprintOnly: false,
    );
    return answer == PhoneAnswer.accepted
        ? null
        : tr('The phone did not confirm it.', 'HP belum mengonfirmasi.');
  }

  Future<String?> _askServer() async {
    if (_password.text.isEmpty) {
      return tr('Enter your password.', 'Isi kata sandi Anda.');
    }
    try {
      await _auth.checkPassword(_password.text);
      return null;
    } on ApiException catch (error) {
      return error.message;
    } catch (error) {
      return '$error';
    }
  }

  @override
  Widget build(BuildContext context) => ProfileFormSheet(
    title: tr('New PIN', 'PIN baru'),
    fields: [
      Text(
        _auth.isOnDevice
            ? tr(
                'Confirm with the lock of the phone that it is you. Your data '
                    'stays as it is.',
                'Pastikan ini Anda dengan kunci HP. Data Anda tetap utuh.',
              )
            : tr(
                'Confirm with the password of your account that it is you. Your '
                    'data stays as it is.',
                'Pastikan ini Anda dengan kata sandi akun. Data Anda tetap utuh.',
              ),
      ),
      if (!_auth.isOnDevice)
        TextField(
          key: const Key('forgot_password'),
          controller: _password,
          obscureText: !_showsPassword,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _check(),
          decoration: InputDecoration(labelText: tr('Password', 'Kata sandi')),
        ),
    ],
    showSecrets: _showsPassword,
    onToggleSecrets: _auth.isOnDevice
        ? null
        : () => setState(() => _showsPassword = !_showsPassword),
    error: _error,
    errorKey: const Key('forgot_error'),
    saveKey: const Key('forgot_check'),
    saveLabel: tr('Continue', 'Lanjut'),
    saving: _isChecking,
    onSave: _check,
  );
}

/// Asks for a new PIN twice and closes with it.
class NewPinPage extends StatefulWidget {
  const NewPinPage({super.key});

  @override
  State<NewPinPage> createState() => _NewPinPageState();
}

class _NewPinPageState extends State<NewPinPage> {
  String? _first;

  static bool _isEasy(String pin) =>
      pin.split('').toSet().length == 1 ||
      '01234567890'.contains(pin) ||
      '09876543210'.contains(pin);

  Future<String?> _take(String pin) async {
    final first = _first;
    if (first == null) {
      if (_isEasy(pin)) {
        return tr(
          'This PIN is easy to guess. Choose another one.',
          'PIN ini mudah ditebak. Pilih yang lain.',
        );
      }
      setState(() => _first = pin);
      return null;
    }
    if (first != pin) {
      setState(() => _first = null);
      return tr(
        'The two PINs are not the same. Start again.',
        'Kedua PIN tidak sama. Ulangi dari awal.',
      );
    }
    Navigator.of(context).pop(pin);
    return null;
  }

  @override
  Widget build(BuildContext context) => SubPage(
    title: tr('New PIN', 'PIN baru'),
    children: [
      const SizedBox(height: 24),
      PinPad(
        title: _first == null
            ? tr('Choose $kPinLength digits', 'Pilih $kPinLength angka')
            : tr('The same digits again', 'Ulangi angka yang sama'),
        onPin: _take,
      ),
    ],
  );
}

/// Asks for the PIN that is set. Closes with true when it was right.
class AskPinPage extends StatelessWidget {
  const AskPinPage({super.key, required this.lock, required this.describe});

  final AppLock lock;
  final String? Function(PinAnswer answer) describe;

  @override
  Widget build(BuildContext context) => SubPage(
    title: tr('Confirm', 'Konfirmasi'),
    children: [
      const SizedBox(height: 24),
      PinPad(
        title: tr('Enter the PIN of the app', 'Isi PIN aplikasi'),
        waitLeft: lock.waitLeft,
        onPin: (pin) async {
          final answer = await lock.tryPin(pin);
          if (answer == PinAnswer.accepted && context.mounted) {
            Navigator.of(context).pop(true);
          }
          return describe(answer);
        },
      ),
    ],
  );
}
