import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/assistant_name.dart';
import '../../core/device/lock_device.dart';
import '../../core/l10n.dart';
import '../../core/storage/token_storage.dart';
import '../../core/utils/pin_hash.dart';

const kPinLength = 6;

/// Minutes in the background after which the app locks again.
const kLockMinutes = [0, 1, 5, 15];

enum LockMethod {
  /// The fingerprint or the lock of the phone.
  phone,

  /// A PIN that only this app knows.
  pin,
}

enum PinAnswer {
  accepted,
  wrong,

  /// Too many wrong tries; [AppLock.waitLeft] tells for how long.
  waiting,
}

/// How long the next try has to wait after this many wrong ones in a row.
Duration waitAfter(int wrongTries) => switch (wrongTries) {
  < 5 => Duration.zero,
  5 => const Duration(seconds: 30),
  6 => const Duration(minutes: 1),
  7 => const Duration(minutes: 5),
  8 => const Duration(minutes: 15),
  _ => const Duration(hours: 1),
};

/// Whether the app shows itself. It only covers the screen: reminders, backups
/// and all other work go on behind it, and no data depends on it.
class AppLock extends ChangeNotifier {
  AppLock({
    required TokenStorage storage,
    this.device = const LockDevice(),
    @visibleForTesting this.pinRounds = kPinRounds,
    @visibleForTesting DateTime Function()? clock,
  }) : _storage = storage,
       _clock = clock ?? DateTime.now;

  final TokenStorage _storage;
  final LockDevice device;
  final int pinRounds;
  final DateTime Function() _clock;

  LockMethod? _method;
  String? _pinHash;
  bool _usesFingerprint = false;
  int _minutes = 1;

  bool _isLocked = false;

  /// Out of sight, or back and not yet checked how long that was.
  bool _isCovered = false;
  bool _isOutOfSight = false;

  /// Counts how often the app went out of sight.
  int _turn = 0;
  bool _isAsking = false;
  bool _isCheckingPin = false;

  int _wrongTries = 0;

  /// On the clock of [LockDevice.timeSinceStart].
  Duration? _lastWrongTry;

  ({Duration? sinceStart, DateTime time, Stopwatch watch})? _hidden;
  bool _isDisposed = false;

  /// Null while the lock is off.
  LockMethod? get method => _method;
  bool get isOn => _method != null;

  /// Whether a fingerprint opens it too. Always so with [LockMethod.phone].
  bool get usesFingerprint => _method == LockMethod.phone || _usesFingerprint;
  int get minutes => _minutes;
  bool get isLocked => _isLocked;

  /// Whether nothing of the app may be seen.
  bool get isClosed => _isLocked || _isCovered;

  /// Whether the phone shows its question.
  bool get isAsking => _isAsking;

  void _notify() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  /// Reads the choice of the user. The app that starts is always locked, so
  /// that closing it does not help.
  Future<void> load() async {
    try {
      final stored = await _storage.readAppLock();
      if (stored == null) {
        return;
      }
      final json = jsonDecode(stored) as Map<String, dynamic>;
      _method = LockMethod.values.asNameMap()[json['method']];
      _pinHash = json['pin'] as String?;
      _usesFingerprint = json['fingerprint'] == true;
      _minutes = json['minutes'] as int? ?? _minutes;
      if (_method == LockMethod.pin && _pinHash == null) {
        _method = null;
      }
      await _readTries();
    } catch (_) {
      // The same storage holds the keys to the data, so there is nothing to see
      // when it cannot be read.
    }
    _isLocked = isOn;
    if (isOn) {
      await device.hidePreview(true);
    }
    _notify();
  }

  /// The app and the voice panel count together.
  Future<void> _readTries() async {
    final tries = await _storage.readLockTries();
    final json = tries == null
        ? const <String, dynamic>{}
        : jsonDecode(tries) as Map<String, dynamic>;
    _wrongTries = json['count'] as int? ?? 0;
    _lastWrongTry = switch (json['at']) {
      final int milliseconds => Duration(milliseconds: milliseconds),
      _ => null,
    };
  }

  Future<void> _shareTries() async {
    try {
      await _readTries();
    } catch (_) {
      // The tries that are known here count on.
    }
  }

  Future<void> _save() async {
    final method = _method;
    await _storage.writeAppLock(
      method == null
          ? null
          : jsonEncode({
              'method': method.name,
              'pin': ?_pinHash,
              'fingerprint': _usesFingerprint,
              'minutes': _minutes,
            }),
    );
    await device.hidePreview(isOn);
    _notify();
  }

  // Choices. The page asks for the lock itself before it changes one.

  Future<void> usePhone() async {
    _method = LockMethod.phone;
    _pinHash = null;
    _usesFingerprint = false;
    await _save();
  }

  Future<void> usePin(String pin) async {
    final hash = await hashPin(pin, rounds: pinRounds);
    _method = LockMethod.pin;
    _pinHash = hash;
    await _forgetTries();
    await _save();
  }

  Future<void> setFingerprint(bool isOn) async {
    _usesFingerprint = isOn;
    await _save();
  }

  Future<void> setMinutes(int minutes) async {
    _minutes = minutes;
    await _save();
  }

  Future<void> turnOff() async {
    _method = null;
    _pinHash = null;
    _usesFingerprint = false;
    await _forgetTries();
    await _save();
    open();
  }

  // Closing and opening.

  /// The app goes out of sight.
  Future<void> hide() async {
    _isOutOfSight = true;
    _turn++;
    if (!isOn || _isCovered) {
      return;
    }
    _isCovered = true;
    final watch = Stopwatch()..start();
    _hidden = (sinceStart: null, time: _clock(), watch: watch);
    _notify();
    final sinceStart = await device.timeSinceStart();
    if (_hidden case final hidden? when identical(hidden.watch, watch)) {
      _hidden = (sinceStart: sinceStart, time: hidden.time, watch: watch);
    }
  }

  /// The app is seen again.
  Future<void> show() async {
    _isOutOfSight = false;
    if (!_isCovered || _isAsking) {
      // The answer of the phone decides.
      return;
    }
    final turn = _turn;
    final isTooLong = _isLocked || await _wasAwayTooLong();
    if (turn != _turn || !_isCovered) {
      // It went away again, or was opened meanwhile.
      return;
    }
    _isLocked = isTooLong;
    _isCovered = false;
    _hidden = null;
    _notify();
  }

  /// The longest of three clocks counts, so turning one back does not help.
  Future<bool> _wasAwayTooLong() async {
    final hidden = _hidden;
    final now = await device.timeSinceStart();
    if (hidden == null || _minutes == 0) {
      return true;
    }
    final before = hidden.sinceStart;
    final limit = Duration(minutes: _minutes);
    return hidden.watch.elapsed >= limit ||
        _clock().difference(hidden.time) >= limit ||
        // Without an answer in time, nothing is known.
        (now != null && (before == null || now - before >= limit));
  }

  /// Who is there has shown to be the user.
  void open() {
    _isLocked = false;
    _isCovered = false;
    _hidden = null;
    _notify();
  }

  /// Asks the phone. What it answers opens a closed app.
  Future<PhoneAnswer> askPhone({bool? fingerprintOnly}) async {
    if (_isAsking) {
      return PhoneAnswer.refused;
    }
    _isAsking = true;
    _notify();
    var answer = PhoneAnswer.refused;
    try {
      answer = await device.ask(
        tr('Open $assistantName', 'Buka $assistantName'),
        fingerprintOnly: fingerprintOnly ?? _method == LockMethod.pin,
      );
    } finally {
      _isAsking = false;
      if (answer == PhoneAnswer.accepted) {
        await _forgetTries();
        open();
      } else if (_isCovered && !_isOutOfSight) {
        await show();
      } else {
        _notify();
      }
    }
    return answer;
  }

  /// How long no PIN is taken.
  Future<Duration> waitLeft() async {
    await _shareTries();
    final last = _lastWrongTry;
    final wait = waitAfter(_wrongTries);
    if (last == null || wait == Duration.zero) {
      return Duration.zero;
    }
    final now = await device.timeSinceStart() ?? last + wait;
    if (now < last) {
      // The phone was started again: the wait begins anew.
      _lastWrongTry = now;
      await _saveTries();
      return wait;
    }
    final left = wait - (now - last);
    return left.isNegative ? Duration.zero : left;
  }

  Future<void> _saveTries() => _storage.writeLockTries(
    _wrongTries == 0
        ? null
        : jsonEncode({
            'count': _wrongTries,
            'at': (_lastWrongTry ?? Duration.zero).inMilliseconds,
          }),
  );

  Future<void> _forgetTries() async {
    await _shareTries();
    if (_wrongTries > 0) {
      _wrongTries = 0;
      _lastWrongTry = null;
      await _saveTries();
    }
  }

  Future<PinAnswer> tryPin(String pin) async {
    final stored = _pinHash;
    if (_isCheckingPin || stored == null) {
      return PinAnswer.wrong;
    }
    _isCheckingPin = true;
    try {
      if (await waitLeft() > Duration.zero) {
        return PinAnswer.waiting;
      }
      // Counted before the answer, so that closing the app in between does not
      // give another try.
      _wrongTries++;
      _lastWrongTry = await device.timeSinceStart() ?? Duration.zero;
      await _saveTries();
      if (!await isPin(pin, stored)) {
        return PinAnswer.wrong;
      }
      await _forgetTries();
      open();
      return PinAnswer.accepted;
    } finally {
      _isCheckingPin = false;
      _notify();
    }
  }
}
