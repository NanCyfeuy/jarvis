import 'package:flutter/material.dart';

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
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: tokens.semanticDangerSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: tokens.semanticDangerBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, size: 18, color: tokens.semanticDanger),
              const SizedBox(width: JarvisSpacing.buttonGap),
              Expanded(child: Text(title, style: textTheme.titleSmall)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            message,
            style: textTheme.bodySmall?.copyWith(color: tokens.semanticDanger),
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
                        semanticsLabel: 'Retrying',
                      ),
                    )
                  : const Text('Retry'),
            ),
          ),
        ],
      ),
    );
  }
}
