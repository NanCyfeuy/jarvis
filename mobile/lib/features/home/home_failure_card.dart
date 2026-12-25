import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'home_controller.dart';

/// Says that [part] of Home could not be loaded and offers to ask for it again.
class HomeFailureCard extends StatelessWidget {
  const HomeFailureCard({
    super.key,
    required this.part,
    required this.message,
    required this.hasData,
    required this.isRetrying,
    required this.onRetry,
  });

  final HomePart part;
  final String message;

  /// Whether an earlier answer is still shown.
  final bool hasData;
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
              Expanded(
                child: Text(
                  'Could not ${hasData ? 'refresh' : 'load'} ${part.name}',
                  style: textTheme.titleSmall,
                ),
              ),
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
              key: Key('home_retry_${part.name}'),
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
