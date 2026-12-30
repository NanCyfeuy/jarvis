import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';

import '../assistant_name.dart';
import '../l10n.dart';

const _channel = MethodChannel('jarvis/device');

enum PhoneAnswer {
  accepted,

  /// Closed by the user or by the phone, or not recognized.
  refused,

  /// Too many wrong fingerprints; the phone wants its own lock first.
  blocked,

  /// There is nothing to ask: no lock, or no fingerprint any more.
  missing,
}

/// What the app lock needs from the phone.
class LockDevice {
  const LockDevice();

  /// The time since the phone started, asleep or awake. No setting of the phone
  /// changes it. Null where the platform does not tell it.
  Future<Duration?> timeSinceStart() async {
    try {
      final milliseconds = await _channel.invokeMethod<int>('timeSinceStart');
      return milliseconds == null ? null : Duration(milliseconds: milliseconds);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Leaves the app out of the pictures in the list of recent apps.
  Future<void> hidePreview(bool isHidden) async {
    try {
      await _channel.invokeMethod<void>('hidePreview', isHidden);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  /// Whether the phone itself has a PIN, a pattern, a password or a fingerprint.
  Future<bool> hasPhoneLock() =>
      _try(() => LocalAuthentication().isDeviceSupported());

  Future<bool> hasFingerprint() => _try(
    () async =>
        (await LocalAuthentication().getAvailableBiometrics()).isNotEmpty,
  );

  static Future<bool> _try(Future<bool> Function() ask) async {
    try {
      return await ask();
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Asks for the fingerprint, or also for the lock of the phone.
  Future<PhoneAnswer> ask(
    String reason, {
    required bool fingerprintOnly,
  }) async {
    try {
      final isAccepted = await LocalAuthentication().authenticate(
        localizedReason: reason,
        biometricOnly: fingerprintOnly,
        // A face opens it without another touch.
        sensitiveTransaction: false,
        authMessages: [
          AndroidAuthMessages(
            signInTitle: assistantName,
            signInHint: '',
            cancelButton: tr('Cancel', 'Batal'),
          ),
        ],
      );
      return isAccepted ? PhoneAnswer.accepted : PhoneAnswer.refused;
    } on LocalAuthException catch (error) {
      return switch (error.code) {
        LocalAuthExceptionCode.temporaryLockout ||
        LocalAuthExceptionCode.biometricLockout => PhoneAnswer.blocked,
        LocalAuthExceptionCode.noCredentialsSet ||
        LocalAuthExceptionCode.noBiometricsEnrolled ||
        LocalAuthExceptionCode.noBiometricHardware => PhoneAnswer.missing,
        _ => PhoneAnswer.refused,
      };
    } on PlatformException {
      return PhoneAnswer.refused;
    } on MissingPluginException {
      return PhoneAnswer.missing;
    }
  }
}
