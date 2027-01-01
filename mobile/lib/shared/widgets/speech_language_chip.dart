import 'package:flutter/material.dart';

import '../../core/l10n.dart';

/// The language that is listened for, changed with one touch.
class SpeechLanguageChip extends StatelessWidget {
  const SpeechLanguageChip({
    super.key,
    required this.code,
    required this.color,
    required this.onPressed,
  });

  /// `ID` or `EN`.
  final String code;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tr('Change the language you speak', 'Ganti bahasa bicara'),
    child: TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(44, 36),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Text(code),
    ),
  );
}
