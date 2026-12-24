import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'profile_controller.dart';

class AuditLogSheet extends StatelessWidget {
  const AuditLogSheet({super.key, required this.controller});

  final ProfileController controller;

  static const List<FontFeature> _tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hh:$mm';
  }

  Color _statusColor(JarvisTokens tokens, String status) {
    switch (status) {
      case 'success':
      case 'completed':
      case 'approved_and_executed':
      case 'executed':
      case 'approved':
        return tokens.semanticSuccess;
      case 'rejected':
      case 'failed':
        return tokens.semanticDanger;
      default:
        return tokens.semanticWarning;
    }
  }

  Widget _buildFooter(BuildContext context, String? error) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final loading = controller.isLoadingMoreAuditLogs;

    return Padding(
      padding: const EdgeInsets.only(top: JarvisSpacing.sectionGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: JarvisSpacing.buttonGap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 20,
                    color: tokens.semanticDanger,
                  ),
                  const SizedBox(width: JarvisSpacing.buttonGap),
                  Expanded(
                    child: Text(
                      error,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.semanticDanger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (controller.hasMoreAuditLogs)
            OutlinedButton(
              key: const Key('audit_load_more'),
              onPressed: loading ? null : controller.loadMoreAuditLogs,
              style: OutlinedButton.styleFrom(
                foregroundColor: tokens.textPrimary,
                side: BorderSide(color: tokens.borderStrong),
                minimumSize: const Size(
                  double.infinity,
                  JarvisSpacing.minTouchTarget,
                ),
              ),
              child: loading
                  ? const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: JarvisSpacing.buttonGap),
                        Flexible(child: Text('Loading...')),
                      ],
                    )
                  : const Text('Load more'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final logs = controller.auditLogs;
        final error = controller.auditError;
        final showFooter = error != null || controller.hasMoreAuditLogs;
        final itemCount = logs.length + (showFooter ? 1 : 0);

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.72,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Audit Log (${controller.auditLogsTotal})',
                        style: textTheme.titleMedium?.copyWith(
                          fontFeatures: _tabularFigures,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: controller.loadAuditLogs,
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: 'Refresh audit log',
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 20),
                      tooltip: 'Close',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (itemCount == 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Text(
                      'No audit entries recorded yet.',
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textMuted,
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      key: const Key('audit_list'),
                      shrinkWrap: true,
                      itemCount: itemCount,
                      separatorBuilder: (_, _) =>
                          Divider(color: tokens.borderSubtle, height: 1),
                      itemBuilder: (context, index) {
                        if (index == logs.length) {
                          return _buildFooter(context, error);
                        }
                        final entry = logs[index];
                        final statusColor = _statusColor(tokens, entry.status);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.actionType,
                                      style: textTheme.bodyLarge,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${entry.actor} · ${entry.targetType}',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    entry.status,
                                    style: textTheme.labelMedium?.copyWith(
                                      color: statusColor,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatTimestamp(entry.createdAt),
                                    style: textTheme.bodySmall?.copyWith(
                                      color: tokens.textMuted,
                                      fontFeatures: _tabularFigures,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
