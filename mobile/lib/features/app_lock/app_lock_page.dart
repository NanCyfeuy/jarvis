import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/device/lock_device.dart';
import '../../core/l10n.dart';
import '../../core/notifications/notification_privacy.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../profile/settings_page.dart';
import 'app_lock.dart';
import 'forgotten_pin_sheet.dart';
import 'lock_screen.dart';

String lockMethodName(LockMethod method) => switch (method) {
  LockMethod.phone => tr('Lock of the phone', 'Kunci HP'),
  LockMethod.pin => tr('PIN of the app', 'PIN aplikasi'),
};

/// Turns the lock of the app on and off, and says how it opens.
class AppLockPage extends StatefulWidget {
  const AppLockPage({super.key, required this.authController});

  final AuthController authController;

  @override
  State<AppLockPage> createState() => _AppLockPageState();
}

class _AppLockPageState extends State<AppLockPage> {
  bool _hasFingerprint = false;

  AuthController get _auth => widget.authController;
  AppLock get _lock => _auth.appLock;

  @override
  void initState() {
    super.initState();
    _lock.device.hasFingerprint().then((hasFingerprint) {
      if (mounted) {
        setState(() => _hasFingerprint = hasFingerprint);
      }
    });
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Nobody else changes the lock while the app happens to be open.
  Future<bool> _isUser() async {
    if (_lock.method != LockMethod.pin) {
      final answer = await _lock.askPhone(fingerprintOnly: false);
      return answer == PhoneAnswer.accepted ||
          // The phone has nothing left to ask for.
          (answer == PhoneAnswer.missing && !await _lock.device.hasPhoneLock());
    }
    final isRight = await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => AskPinPage(lock: _lock, describe: describePinAnswer),
      ),
    );
    return isRight ?? false;
  }

  Future<bool> _usePhone() async {
    if (!await _lock.device.hasPhoneLock()) {
      _say(
        tr(
          'This phone has no lock yet. Set one in its settings first.',
          'HP ini belum punya kunci. Pasang dulu di setelan HP.',
        ),
      );
      return false;
    }
    if (await _lock.askPhone(fingerprintOnly: false) != PhoneAnswer.accepted) {
      return false;
    }
    await _lock.usePhone();
    return true;
  }

  Future<void> _usePin() async {
    if (_auth.isOnDevice && !await _lock.device.hasPhoneLock()) {
      // Without a password, only the phone could replace a forgotten PIN.
      _say(
        tr(
          'Set a lock on the phone first. It is what replaces a PIN that you '
              'forgot.',
          'Pasang dulu kunci di HP. Itu yang dipakai untuk mengganti PIN yang '
              'terlupa.',
        ),
      );
      return;
    }
    if (!mounted) {
      return;
    }
    final pin = await Navigator.of(
      context,
    ).push(MaterialPageRoute<String>(builder: (_) => const NewPinPage()));
    if (pin != null) {
      await _lock.usePin(pin);
    }
  }

  Future<void> _turn(bool isOn) async {
    if (!isOn) {
      if (await _isUser()) {
        await _lock.turnOff();
      }
    } else if (await _lock.device.hasPhoneLock()) {
      await _usePhone();
    } else {
      await _usePin();
    }
  }

  Future<void> _chooseMethod() async {
    final method = await showChoiceSheet(
      context,
      title: tr('Opens with', 'Buka dengan'),
      options: {
        for (final method in LockMethod.values) method: lockMethodName(method),
      },
      selected: _lock.method,
    );
    if (method == null || method == _lock.method || !await _isUser()) {
      return;
    }
    method == LockMethod.pin ? await _usePin() : await _usePhone();
  }

  Future<void> _changePin() async {
    if (await _isUser()) {
      await _usePin();
    }
  }

  Future<void> _chooseMinutes() async {
    final minutes = await showChoiceSheet(
      context,
      title: tr('Locks again after', 'Kunci lagi setelah'),
      options: {
        for (final minutes in kLockMinutes) minutes: describeMinutes(minutes),
      },
      selected: _lock.minutes,
    );
    // A longer time makes the lock weaker.
    if (minutes != null && (minutes <= _lock.minutes || await _isUser())) {
      await _lock.setMinutes(minutes);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_lock, hidesNotificationContents]),
    builder: (context, _) {
      final method = _lock.method;
      return SubPage(
        title: tr('App lock', 'Kunci aplikasi'),
        children: [
          AppCard(
            children: [
              SwitchRow(
                switchKey: const Key('lock_switch'),
                title: tr('Lock $assistantName', 'Kunci $assistantName'),
                subtitle: tr(
                  'Asks for you each time it opens',
                  'Minta konfirmasi tiap kali dibuka',
                ),
                value: _lock.isOn,
                onChanged: _lock.isAsking ? null : _turn,
              ),
              if (method != null) ...[
                ValueRow(
                  key: const Key('lock_method'),
                  icon: LucideIcons.keyRound,
                  label: tr('Opens with', 'Buka dengan'),
                  value: lockMethodName(method),
                  onTap: _chooseMethod,
                ),
                if (method == LockMethod.pin) ...[
                  if (_hasFingerprint || _lock.usesFingerprint)
                    SwitchRow(
                      switchKey: const Key('lock_fingerprint'),
                      title: tr('Fingerprint too', 'Sidik jari juga'),
                      value: _lock.usesFingerprint,
                      onChanged: (isOn) async {
                        if (!isOn || await _isUser()) {
                          await _lock.setFingerprint(isOn);
                        }
                      },
                    ),
                  ValueRow(
                    key: const Key('lock_change_pin'),
                    icon: LucideIcons.rectangleEllipsis,
                    label: tr('Change the PIN', 'Ganti PIN'),
                    onTap: _changePin,
                  ),
                ],
                ValueRow(
                  key: const Key('lock_minutes'),
                  icon: LucideIcons.timer,
                  label: tr('Locks again after', 'Kunci lagi setelah'),
                  value: describeMinutes(_lock.minutes),
                  onTap: _chooseMinutes,
                ),
              ],
            ],
          ),
          SettingsNote(
            method == LockMethod.pin
                ? _auth.isOnDevice
                      ? tr(
                          'The lock of the phone replaces a PIN that you '
                              'forgot. The lock never deletes data.',
                          'PIN yang terlupa diganti lewat kunci HP. Kunci ini '
                              'tidak pernah menghapus data.',
                        )
                      : tr(
                          'The password of your account replaces a PIN that '
                              'you forgot. The lock never deletes data.',
                          'PIN yang terlupa diganti lewat kata sandi akun. '
                              'Kunci ini tidak pernah menghapus data.',
                        )
                : tr(
                    'Reminders and backups go on while $assistantName is locked. '
                        'Widgets on the home screen keep showing their '
                        'contents.',
                    'Pengingat dan cadangan tetap berjalan saat terkunci. '
                        'Widget di layar utama tetap menampilkan isinya.',
                  ),
          ),
          AppCard(
            children: [
              SwitchRow(
                switchKey: const Key('hide_notifications'),
                title: tr(
                  'Hide the contents of notifications',
                  'Sembunyikan isi notifikasi',
                ),
                subtitle: tr(
                  'They only say what kind it is',
                  'Hanya jenisnya yang terlihat',
                ),
                value: hidesNotificationContents.value,
                onChanged: _auth.setHideNotificationContents,
              ),
            ],
          ),
        ],
      );
    },
  );
}
