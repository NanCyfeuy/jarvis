import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/theme.dart';
import '../../core/utils/action_labels.dart';
import '../../shared/widgets/app_ui.dart';
import 'profile_controller.dart';

/// What JARVIS and the user did, the newest first.
class AuditLogPage extends StatefulWidget {
  const AuditLogPage({super.key, required this.controller});

  final ProfileController controller;

  @override
  State<AuditLogPage> createState() => _AuditLogPageState();
}

class _AuditLogPageState extends State<AuditLogPage> {
  ProfileController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // The page is still being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        controller.loadAuditLogs();
      }
    });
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
      padding: const EdgeInsets.fromLTRB(16, JarvisSpacing.sectionGap, 16, 0),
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
                    LucideIcons.circleAlert,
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
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: JarvisSpacing.buttonGap),
                        Flexible(child: Text(tr('Loading...', 'Memuat...'))),
                      ],
                    )
                  : Text(tr('Load more', 'Muat lagi')),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SubPageBar(
      title: tr('Activity', 'Riwayat aktivitas'),
      actions: [
        IconButton(
          tooltip: tr('Reload', 'Muat ulang'),
          onPressed: controller.loadAuditLogs,
          icon: const Icon(LucideIcons.refreshCw, size: 20),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final logs = controller.auditLogs;
          final error = controller.auditError;
          final hasFooter = error != null || controller.hasMoreAuditLogs;
          if (logs.isEmpty && !hasFooter) {
            return EmptyText(
              tr('No activity yet.', 'Belum ada aktivitas yang tercatat.'),
            );
          }
          return ListView.separated(
            key: const Key('audit_list'),
            padding: const EdgeInsets.only(bottom: 24),
            itemCount: logs.length + (hasFooter ? 1 : 0),
            separatorBuilder: (_, _) =>
                const Divider(indent: 16, endIndent: 16),
            itemBuilder: (context, index) {
              if (index == logs.length) {
                return _buildFooter(context, error);
              }
              final entry = logs[index];
              final time = entry.createdAt.toLocal();
              return AppRow(
                title: actionName(entry.actionType),
                subtitle: [
                  entry.actor == 'user' ? tr('You', 'Anda') : assistantName,
                  formatDay(time),
                  formatTime(time),
                ].join(' · '),
                trailing: MutedText(
                  statusName(entry.status),
                  color: _statusColor(context.jarvis, entry.status),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}
