import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/theme.dart';
import '../home/home_controller.dart';
import '../tasks/tasks_format.dart';
import 'routine_labels.dart';

/// The latest runs of one routine; a run opens to show its steps.
class RoutineHistorySheet extends StatefulWidget {
  const RoutineHistorySheet({
    super.key,
    required this.controller,
    required this.routineId,
  });

  final HomeController controller;
  final String routineId;

  @override
  State<RoutineHistorySheet> createState() => _RoutineHistorySheetState();
}

class _RoutineHistorySheetState extends State<RoutineHistorySheet> {
  final Set<String> _openRuns = <String>{};
  RoutineRunPage? _page;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final page = await widget.controller.fetchRoutineRuns(widget.routineId);
      if (mounted) {
        setState(() => _page = page);
      }
    } on ApiException catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail(e.toString());
    }
  }

  void _fail(String message) {
    if (mounted) {
      setState(() => _error = message);
    }
  }

  void _retry() {
    setState(() => _error = null);
    _load();
  }

  static String _capitalize(String value) =>
      value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

  static String _originLabel(String triggeredBy) => switch (triggeredBy) {
    'schedule' => tr('Scheduled', 'Terjadwal'),
    _ => _capitalize(triggeredBy),
  };

  Color _statusColor(String status) {
    final tokens = context.jarvis;
    return switch (status) {
      'failed' => tokens.semanticDanger,
      'partial' => tokens.semanticWarning,
      'completed' => tokens.semanticSuccess,
      _ => tokens.textSecondary,
    };
  }

  Widget _buildRun(RoutineRunItem run) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isOpen = _openRuns.contains(run.id);
    final proposals = run.proposalsCreated;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: tokens.borderSubtle, height: 1),
        InkWell(
          key: Key('routine_run_${run.id}'),
          onTap: () => setState(() {
            if (!_openRuns.remove(run.id)) {
              _openRuns.add(run.id);
            }
          }),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: JarvisSpacing.minTouchTarget,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _capitalize(run.status),
                          style: textTheme.titleSmall?.copyWith(
                            color: _statusColor(run.status),
                          ),
                        ),
                        Text(
                          '${formatLocalDateTime(run.createdAt)} · '
                          '${_originLabel(run.triggeredBy)}',
                          style: textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (proposals > 0)
                          Text(
                            proposals == 1
                                ? tr('1 proposal', '1 usulan')
                                : tr('$proposals proposals', '$proposals usulan'),
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.brandAccent,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    isOpen ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (isOpen)
          for (final step in run.stepResults)
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      Text(
                        routineStepLabel(step.stepType),
                        style: textTheme.labelMedium,
                      ),
                      Text(
                        _capitalize(step.status),
                        style: textTheme.labelMedium?.copyWith(
                          color: _statusColor(step.status),
                        ),
                      ),
                    ],
                  ),
                  if (step.summary.isNotEmpty)
                    Text(
                      step.summary,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final page = _page;
    final error = _error;

    return TasksSheetBody(
      children: [
        Text(tr('Run history', 'Riwayat'), style: textTheme.titleMedium),
        const SizedBox(height: 12),
        if (error != null) ...[
          Text(
            error,
            style: textTheme.bodySmall?.copyWith(color: tokens.semanticDanger),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('routine_history_retry_btn'),
            onPressed: _retry,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
            ),
            child: Text(tr('Retry', 'Coba lagi')),
          ),
        ] else if (page == null)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(),
            ),
          )
        else if (page.items.isEmpty)
          Text(
            tr('No runs yet.', 'Belum pernah dijalankan.'),
            style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          )
        else ...[
          for (final run in page.items) _buildRun(run),
          if (page.total > page.items.length)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                tr('Showing the latest ${page.items.length} of ${page.total} runs', 'Menampilkan ${page.items.length} terbaru dari ${page.total}'),
                style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
              ),
            ),
        ],
      ],
    );
  }
}
