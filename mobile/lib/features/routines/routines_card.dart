import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/utils/action_labels.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../home/home_controller.dart';
import '../tasks/tasks_format.dart';
import 'routine_form_sheet.dart';
import 'routine_labels.dart';

/// The routines on Home. It rebuilds together with its parent, which listens to
/// [controller].
class RoutinesCard extends StatelessWidget {
  const RoutinesCard({super.key, required this.controller});

  final HomeController controller;

  Future<void> _openForm(BuildContext context, [RoutineItem? routine]) {
    return showTasksSheet(
      context,
      RoutineFormSheet(controller: controller, routine: routine),
    );
  }

  Future<void> _confirmDelete(BuildContext context, RoutineItem routine) async {
    final tokens = context.jarvis;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('delete_routine_dialog'),
        backgroundColor: tokens.bgSurface,
        title: Text(tr('Delete Routine', 'Hapus rutinitas')),
        content: Text(
          tr(
            'Delete "${routine.name}"? Its run history will also be removed.',
            'Hapus "${routine.name}"? Riwayatnya ikut terhapus.',
          ),
        ),
        actions: [
          TextButton(
            key: const Key('delete_routine_cancel_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel', 'Batal')),
          ),
          FilledButton(
            key: const Key('delete_routine_confirm_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.semanticDanger,
              foregroundColor: tokens.brandOnAccent,
            ),
            child: Text(tr('Delete', 'Hapus')),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await controller.deleteRoutine(routine.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final routines = controller.routines;
    // Before the routines arrived, a preset could already be installed.
    final presets = controller.hasRoutines
        ? controller.routinePresets
        : const <RoutinePresetItem>[];
    final lastRun = controller.lastRoutineRun;
    final isSubmitting = controller.isSubmittingRoutine;
    final installedSlugs = routines
        .map((r) => r.slug)
        .whereType<String>()
        .toSet();
    final availablePresets = presets
        .where((preset) => !installedSlugs.contains(preset.slug))
        .toList();

    return AppCard(
      key: const Key('home_routines_card'),
      title: tr('Routines', 'Rutinitas'),
      trailing: TextButton(
        key: const Key('home_routines_new_btn'),
        style: TextButton.styleFrom(padding: const EdgeInsets.only(left: 12)),
        onPressed: isSubmitting ? null : () => _openForm(context),
        child: Text(tr('+ New', 'Tambah')),
      ),
      children: [
        for (final routine in routines)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: _buildRow(context, routine),
          ),
        if (availablePresets.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Text(
              tr('Quick Presets', 'Contoh siap pakai'),
              style: textTheme.bodySmall,
            ),
          ),
          for (final preset in availablePresets)
            AppRow(
              key: Key('home_routine_install_${preset.slug}'),
              title: preset.name,
              trailing: Icon(
                LucideIcons.plus,
                size: 20,
                color: tokens.brandAccent,
              ),
              onTap: isSubmitting
                  ? null
                  : () => controller.installRoutinePreset(preset.slug),
            ),
        ],
        if (controller.hasRoutines &&
            routines.isEmpty &&
            availablePresets.isEmpty)
          EmptyText(tr('No routines configured yet.', 'Belum ada rutinitas.')),
        if (lastRun != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: _buildLastRunBanner(context, lastRun),
          ),
      ],
    );
  }

  Widget _buildRow(BuildContext context, RoutineItem routine) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isBusy = controller.busyRoutineIds.contains(routine.id);
    final details = InkWell(
      key: Key('home_routine_edit_${routine.id}'),
      onTap: () => _openForm(context, routine),
      borderRadius: BorderRadius.circular(JarvisRadii.button),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: double.infinity,
          minHeight: JarvisSpacing.minTouchTarget,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              routine.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(
                color: routine.isEnabled
                    ? tokens.textPrimary
                    : tokens.textMuted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              formatRoutineSubtitle(routine),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
    final controls = <Widget>[
      Switch(
        key: Key('home_routine_toggle_${routine.id}'),
        value: routine.isEnabled,
        onChanged: isBusy
            ? null
            : (_) => controller.toggleRoutineEnabled(routine),
        materialTapTargetSize: MaterialTapTargetSize.padded,
      ),
      const SizedBox(width: 4),
      TextButton(
        key: Key('home_routine_run_${routine.id}'),
        onPressed: (!routine.isEnabled || isBusy)
            ? null
            : () => controller.runRoutine(routine.id),
        child: isBusy
            ? SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: tokens.brandAccent,
                ),
              )
            : Text(tr('Run', 'Jalankan')),
      ),
      const SizedBox(width: 4),
      IconButton(
        key: Key('home_routine_delete_${routine.id}'),
        onPressed: isBusy ? null : () => _confirmDelete(context, routine),
        tooltip: tr('Delete routine', 'Hapus rutinitas'),
        icon: Icon(LucideIcons.trash2, size: 20, color: tokens.textMuted),
        constraints: const BoxConstraints(
          minWidth: JarvisSpacing.minTouchTarget,
          minHeight: JarvisSpacing.minTouchTarget,
        ),
        padding: EdgeInsets.zero,
      ),
    ];

    // Large text or a narrow card leaves no room for the name beside the
    // controls, so they move to a second line.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth / scale < 300) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              details,
              Row(mainAxisAlignment: MainAxisAlignment.end, children: controls),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: details),
            const SizedBox(width: 4),
            ...controls,
          ],
        );
      },
    );
  }

  Widget _buildLastRunBanner(BuildContext context, RoutineRunItem run) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final normalizedStatus = run.status.toUpperCase();
    final hue = switch (normalizedStatus) {
      'FAILED' => JarvisHue.red,
      'PARTIAL' => JarvisHue.orange,
      _ => JarvisHue.green,
    };

    return SizedBox(
      key: const Key('home_routine_last_run_banner'),
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              HueTag(statusName(run.status), hue),
              if (run.proposalsCreated > 0) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      '${run.proposalsCreated} proposal(s) created',
                      '${run.proposalsCreated} usulan dibuat',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: tokens.brandAccent,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (run.summaryText.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              run.summaryText.trim(),
              style: textTheme.bodySmall?.copyWith(color: tokens.textPrimary),
            ),
          ],
        ],
      ),
    );
  }
}
