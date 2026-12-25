import 'package:flutter/material.dart';

import '../../shared/widgets/failure_card.dart';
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
    return FailureCard(
      title: 'Could not ${hasData ? 'refresh' : 'load'} ${part.name}',
      message: message,
      retryKey: Key('home_retry_${part.name}'),
      isRetrying: isRetrying,
      onRetry: onRetry,
    );
  }
}
