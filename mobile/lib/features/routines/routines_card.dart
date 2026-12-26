import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/utils/action_labels.dart';
import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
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
          tr('Delete "${routine.name}"? Its run history will also be removed.', 'Hapus "${routine.name}"? Riwayatnya ikut terhapus.'),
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

    return Container(
      key: const Key('home_routines_card'),
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 16,
                color: tokens.brandAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr('Routines', 'Rutinitas'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const Key('home_routines_new_btn'),
                onPressed: isSubmitting ? null : () => _openForm(context),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  visualDensity: VisualDensity.standard,
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                child: Text(tr('+ New', 'Tambah')),
              ),
            ],
          ),
          if (routines.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (var i = 0; i < routines.length; i++) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Divider(color: tokens.borderSubtle, height: 1),
                ),
              _buildRow(context, routines[i]),
            ],
          ],
          if (availablePresets.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              tr('Quick Presets', 'Contoh siap pakai'),
              style: textTheme.labelSmall?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in availablePresets)
                  OutlinedButton(
                    key: Key('home_routine_install_${preset.slug}'),
                    onPressed: isSubmitting
                        ? null
                        : () => controller.installRoutinePreset(preset.slug),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Text('+ ${preset.name}'),
                  ),
              ],
            ),
          ],
          if (controller.hasRoutines &&
              routines.isEmpty &&
              availablePresets.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              tr('No routines configured yet.', 'Belum ada rutinitas.'),
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            ),
          ],
          if (lastRun != null) ...[
            const SizedBox(height: 10),
            _buildLastRunBanner(context, lastRun),
          ],
        ],
      ),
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
      OutlinedButton(
        key: Key('home_routine_run_${routine.id}'),
        onPressed: (!routine.isEnabled || isBusy)
            ? null
            : () => controller.runRoutine(routine.id),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          visualDensity: VisualDensity.standard,
          tapTargetSize: MaterialTapTargetSize.padded,
        ),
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
        icon: Icon(Icons.delete_outline, size: 18, color: tokens.textMuted),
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
    final (fg, bg, border) = switch (normalizedStatus) {
      'FAILED' => (
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      'PARTIAL' => (
        tokens.semanticWarning,
        tokens.semanticWarningSurface,
        tokens.semanticWarningBorder,
      ),
      _ => (
        tokens.semanticSuccess,
        tokens.bgSurfaceRaised,
        tokens.borderSubtle,
      ),
    };

    return Container(
      key: const Key('home_routine_last_run_banner'),
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(JarvisRadii.pill),
                  border: Border.all(color: fg),
                ),
                child: Text(
                  statusName(run.status),
                  style: textTheme.labelSmall?.copyWith(color: fg),
                ),
              ),
              if (run.proposalsCreated > 0) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('${run.proposalsCreated} proposal(s) created', '${run.proposalsCreated} usulan dibuat'),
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
