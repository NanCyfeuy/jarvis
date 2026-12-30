import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

/// Says what could not be done, why, and offers to try again.
class FailureCard extends StatelessWidget {
  const FailureCard({
    super.key,
    required this.title,
    required this.message,
    required this.retryKey,
    required this.isRetrying,
    required this.onRetry,
  });

  final String title;
  final String message;
  final Key retryKey;
  final bool isRetrying;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 4, 4),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(LucideIcons.circleAlert, size: 20, color: tokens.semanticDanger),
              const SizedBox(width: JarvisSpacing.buttonGap),
              Expanded(child: Text(title, style: textTheme.bodyLarge)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: textTheme.bodySmall,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: retryKey,
              onPressed: isRetrying ? null : onRetry,
              style: TextButton.styleFrom(
                minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ),
              child: isRetrying
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tokens.brandAccent,
                        semanticsLabel: tr('Retrying', 'Mencoba lagi'),
                      ),
                    )
                  : Text(tr('Retry', 'Coba lagi')),
            ),
          ),
        ],
      ),
    );
  }
}
