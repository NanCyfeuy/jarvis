import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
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

  String get _name => switch (part) {
    HomePart.briefing => 'Ringkasan',
    HomePart.calendar => 'Jadwal',
    HomePart.finance => 'Keuangan',
    HomePart.routines => 'Rutinitas',
  };

  @override
  Widget build(BuildContext context) {
    return FailureCard(
      title: hasData
          ? tr('Could not refresh ${part.name}', '$_name gagal diperbarui')
          : tr('Could not load ${part.name}', '$_name gagal dimuat'),
      message: message,
      retryKey: Key('home_retry_${part.name}'),
      isRetrying: isRetrying,
      onRetry: onRetry,
    );
  }
}

/// Shows a failed action or a failed request for the tasks and approvals.
class HomeErrorCard extends StatelessWidget {
  const HomeErrorCard({super.key, required this.controller, this.onRetry});

  final HomeController controller;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => NoticeCard(
    icon: LucideIcons.circleAlert,
    hue: JarvisHue.red,
    title: tr('Something went wrong', 'Ada yang gagal'),
    subtitle: controller.errorMessage,
    action: tr('Try again', 'Coba lagi'),
    actionKey: const Key('home_retry'),
    onAction: onRetry ?? controller.load,
  );
}
