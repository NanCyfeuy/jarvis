import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/device/lock_device.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import 'app_lock.dart';
import 'forgotten_pin_sheet.dart';
import 'pin_pad.dart';

/// `1 minute`, or `At once`.
String describeMinutes(int minutes) => switch (minutes) {
  0 => tr('At once', 'Langsung'),
  1 => tr('1 minute', '1 menit'),
  _ => tr('$minutes minutes', '$minutes menit'),
};

/// Null when the PIN was right.
String? describePinAnswer(PinAnswer answer) => switch (answer) {
  PinAnswer.accepted => null,
  PinAnswer.wrong => tr('This PIN is wrong.', 'PIN ini salah.'),
  // The pad counts the time down.
  PinAnswer.waiting => '',
};

/// All that is seen of the app while it is locked.
class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.lock,
    required this.authController,
  });

  final AppLock lock;
  final AuthController authController;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  late final AppLifecycleListener _lifecycle;

  /// Asks the phone by itself once each time the app comes into sight. Its own
  /// question can take the app out of sight too.
  bool _isQuestionDue = true;
  late bool _showsPad = !_lock.usesFingerprint;
  bool _hasFingerprint = true;
  String? _message;

  AppLock get _lock => widget.lock;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _isQuestionDue = !_lock.isAsking,
      onResume: _askWhenDue,
    );
    _readFingerprint();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Android shows no question before the app itself is there.
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _askWhenDue();
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readFingerprint() async {
    final hasFingerprint = await _lock.device.hasFingerprint();
    if (mounted) {
      setState(() {
        _hasFingerprint = hasFingerprint;
        // Its fingerprints were removed from the phone.
        _showsPad |= !hasFingerprint && _lock.method == LockMethod.pin;
      });
    }
  }

  void _askWhenDue() {
    if (mounted && _isQuestionDue && !_showsPad && _lock.isLocked) {
      _isQuestionDue = false;
      _ask();
    }
  }

  Future<void> _ask() async {
    setState(() => _message = null);
    final answer = await _lock.askPhone();
    if (!mounted || answer == PhoneAnswer.accepted) {
      return;
    }
    final hasPin = _lock.method == LockMethod.pin;
    if (answer == PhoneAnswer.missing &&
        !hasPin &&
        !await _lock.device.hasPhoneLock()) {
      // Who took the lock off the phone had to open it first.
      await _lock.turnOff();
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _showsPad |= hasPin && answer != PhoneAnswer.refused;
      _message = answer == PhoneAnswer.blocked && !hasPin
          ? tr(
              'Too many tries. Lock the phone, open it with its PIN or '
                  'pattern, then come back.',
              'Terlalu sering salah. Kunci HP, buka dengan PIN atau polanya, '
                  'lalu kembali ke sini.',
            )
          : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final hasPin = _lock.method == LockMethod.pin;
    final minutes = describeMinutes(_lock.minutes);
    return Scaffold(
      backgroundColor: tokens.bgCanvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.maxWidth,
                minHeight: constraints.maxHeight,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 20),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        SizedBox(height: _showsPad ? 0 : 88),
                        JarvisMark(
                          face: widget.authController.face,
                          size: _showsPad ? 52 : 84,
                        ),
                        const SizedBox(height: 20),
                        Semantics(
                          header: true,
                          child: Text(
                            tr(
                              '$assistantName is locked',
                              '$assistantName terkunci',
                            ),
                            textAlign: TextAlign.center,
                            style: textTheme.headlineSmall?.copyWith(
                              fontSize: 24,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                    ),
                    if (_showsPad)
                      PinPad(
                        title: tr(
                          'Enter the PIN of the app',
                          'Isi PIN aplikasi',
                        ),
                        waitLeft: _lock.waitLeft,
                        onPin: (pin) async =>
                            describePinAnswer(await _lock.tryPin(pin)),
                      )
                    else
                      Column(
                        children: [
                          Text(
                            _message ??
                                (_hasFingerprint
                                    ? tr(
                                        'Touch the sensor to open it',
                                        'Tempelkan jari untuk membuka',
                                      )
                                    : tr(
                                        'Open it with the lock of the phone',
                                        'Buka dengan kunci HP',
                                      )),
                            textAlign: TextAlign.center,
                            style: textTheme.bodyLarge?.copyWith(
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 56),
                          SizedBox.square(
                            dimension: 112,
                            child: IconButton(
                              key: const Key('lock_ask'),
                              tooltip: tr(
                                'Open $assistantName',
                                'Buka $assistantName',
                              ),
                              onPressed: _lock.isAsking ? null : _ask,
                              style: IconButton.styleFrom(
                                backgroundColor: tokens.brandAccentContainer,
                                disabledBackgroundColor:
                                    tokens.brandAccentContainer,
                                foregroundColor: tokens.brandAccent,
                                disabledForegroundColor: tokens.brandAccent,
                              ),
                              icon: Icon(
                                _hasFingerprint
                                    ? LucideIcons.fingerprint
                                    : LucideIcons.lockKeyhole,
                                size: 56,
                              ),
                            ),
                          ),
                        ],
                      ),
                    Column(
                      children: [
                        const SizedBox(height: 16),
                        if (hasPin && !_showsPad)
                          TextButton(
                            key: const Key('lock_use_pin'),
                            onPressed: () => setState(() => _showsPad = true),
                            child: Text(tr('Use the PIN', 'Pakai PIN')),
                          )
                        else if (hasPin)
                          TextButton(
                            key: const Key('lock_forgot'),
                            onPressed: () => showForgottenPinSheet(
                              context,
                              widget.authController,
                            ),
                            child: Text(tr('Forgot the PIN?', 'Lupa PIN?')),
                          ),
                        Text(
                          _lock.minutes == 0
                              ? tr(
                                  'Locks again as soon as you leave it.',
                                  'Terkunci lagi begitu ditinggal.',
                                )
                              : tr(
                                  'Locks again $minutes after you leave it.',
                                  'Terkunci lagi $minutes setelah ditinggal.',
                                ),
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
