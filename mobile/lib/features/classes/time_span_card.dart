import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../shared/widgets/app_ui.dart';
import 'class_labels.dart';

/// From when to when something is, in minutes of the day.
class TimeSpanCard extends StatelessWidget {
  const TimeSpanCard({
    super.key,
    required this.keyPrefix,
    required this.start,
    required this.end,
    required this.onStart,
    required this.onEnd,
  });

  final String keyPrefix;
  final int start;
  final int end;
  final VoidCallback onStart;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => AppCard(
    children: [
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _TimeField(
                key: Key('${keyPrefix}_start'),
                label: tr('Start', 'Mulai'),
                minutes: start,
                onTap: onStart,
              ),
            ),
            const VerticalDivider(width: 1, indent: 10, endIndent: 10),
            Expanded(
              child: _TimeField(
                key: Key('${keyPrefix}_end'),
                label: tr('End', 'Selesai'),
                minutes: end,
                onTap: onEnd,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// One end of it, large enough to read at a glance.
class _TimeField extends StatelessWidget {
  const _TimeField({
    super.key,
    required this.label,
    required this.minutes,
    required this.onTap,
  });

  final String label;
  final int minutes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: textTheme.bodySmall),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMinutes(minutes),
                  style: textTheme.headlineSmall?.copyWith(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
