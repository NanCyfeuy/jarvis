import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import 'app_lock.dart';

/// `4:59`, for a wait.
String formatWait(Duration wait) {
  final seconds = (wait.inMilliseconds / 1000).ceil();
  return '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}';
}

/// Dots and digits for a PIN. [onPin] answers with what was wrong, or null.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.title,
    required this.onPin,
    this.waitLeft,
  });

  final String title;
  final Future<String?> Function(String pin) onPin;

  /// Asked every second: how long no PIN is taken.
  final Future<Duration> Function()? waitLeft;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String _pin = '';
  String? _error;
  bool _isChecking = false;
  Duration _wait = Duration.zero;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _readWait();
  }

  @override
  void didUpdateWidget(PinPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title) {
      _pin = '';
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _readWait() async {
    final wait = await widget.waitLeft?.call() ?? Duration.zero;
    if (!mounted) {
      return;
    }
    if (wait == Duration.zero) {
      _timer?.cancel();
      _timer = null;
    } else {
      _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _readWait());
    }
    if (wait != _wait) {
      setState(() => _wait = wait);
    }
  }

  Future<void> _add(String digit) async {
    if (_isChecking || _pin.length >= kPinLength) {
      return;
    }
    HapticFeedback.selectionClick().ignore();
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length < kPinLength) {
      return;
    }
    setState(() => _isChecking = true);
    final error = await widget.onPin(_pin);
    if (!mounted) {
      return;
    }
    setState(() {
      _isChecking = false;
      _pin = '';
      _error = error;
    });
    await _readWait();
  }

  void _remove() {
    if (!_isChecking && _pin.isNotEmpty) {
      setState(() => _pin = _pin.substring(0, _pin.length - 1));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isWaiting = _wait > Duration.zero;
    Widget key(String digit) => _PadButton(
      key: Key('pin_$digit'),
      onPressed: isWaiting || _isChecking ? null : () => _add(digit),
      child: Text(digit),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          widget.title,
          textAlign: TextAlign.center,
          style: textTheme.bodyLarge?.copyWith(color: tokens.textSecondary),
        ),
        const SizedBox(height: 18),
        Semantics(
          label: tr(
            '${_pin.length} of $kPinLength digits',
            '${_pin.length} dari $kPinLength angka',
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 14,
            children: [
              for (var index = 0; index < kPinLength; index++)
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: index < _pin.length
                        ? tokens.brandAccent
                        : tokens.bgSurfaceRaised,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            child: _isChecking
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Semantics(
                    liveRegion: true,
                    child: Text(
                      isWaiting
                          ? tr(
                              'Too many wrong tries. Wait ${formatWait(_wait)}.',
                              'Terlalu sering salah. Tunggu ${formatWait(_wait)}.',
                            )
                          : _error ?? '',
                      key: const Key('pin_message'),
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.semanticDanger,
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        for (final row in const ['123', '456', '789'])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: 20,
              children: [for (final digit in row.split('')) key(digit)],
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          spacing: 20,
          children: [
            const SizedBox.square(dimension: _PadButton.size),
            key('0'),
            _PadButton(
              key: const Key('pin_remove'),
              onPressed: _pin.isEmpty || _isChecking ? null : _remove,
              child: Icon(
                LucideIcons.delete,
                size: 24,
                semanticLabel: tr(
                  'Delete the last digit',
                  'Hapus angka terakhir',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PadButton extends StatelessWidget {
  const _PadButton({super.key, required this.onPressed, required this.child});

  static const size = 68.0;

  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        shape: const CircleBorder(),
        backgroundColor: context.jarvis.bgSurface,
        foregroundColor: context.jarvis.textPrimary,
        padding: EdgeInsets.zero,
        textStyle: Theme.of(context).textTheme.headlineSmall,
      ),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: child,
      ),
    ),
  );
}
