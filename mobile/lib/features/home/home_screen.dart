import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../shared/widgets/action_cards.dart';
import 'home_controller.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onQuickChatSubmit,
    this.onOpenAiSettings,
    this.onScanReceipt,
  });

  final HomeController controller;
  final ValueChanged<String>? onQuickChatSubmit;
  final VoidCallback? onOpenAiSettings;
  final ValueChanged<VisionImageSource>? onScanReceipt;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _quickChatController = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        !widget.controller.hasLoaded &&
        !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void dispose() {
    _quickChatController.dispose();
    super.dispose();
  }

  void _submitQuickChat() {
    final trimmed = _quickChatController.text.trim();
    if (trimmed.isEmpty) {
      return;
    }
    _quickChatController.clear();
    widget.onQuickChatSubmit?.call(trimmed);
  }

  String _formatClock(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatTaskSubtitle(TaskItem task) {
    final parts = <String>[];
    if (task.projectTag != null && task.projectTag!.trim().isNotEmpty) {
      parts.add(task.projectTag!.trim());
    }
    if (task.dueAt != null) {
      if (task.isOverdue) {
        parts.add('Overdue · ${_formatClock(task.dueAt!)}');
      } else {
        parts.add('Due ${_formatClock(task.dueAt!)}');
      }
    }
    if (parts.isEmpty) {
      return task.status.replaceAll('_', ' ');
    }
    return parts.join(' · ');
  }

  Color _priorityColor(String priority, JarvisTokens tokens) {
    return switch (priority.toLowerCase()) {
      'urgent' => tokens.semanticDanger,
      'high' => tokens.semanticWarning,
      'medium' => tokens.textSecondary,
      _ => tokens.textMuted,
    };
  }

  Widget _buildBriefingCard(
    DailyBriefingItem briefing,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final isRefreshing = widget.controller.isRefreshingBriefing;
    final sourceLabel = briefing.generatedBy == 'llm' ? 'AI' : 'Summary';
    final highlights = briefing.highlights.take(3).toList();

    return Container(
      key: const Key('home_daily_briefing_card'),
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
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Daily Briefing', style: textTheme.titleSmall),
                    _buildBriefingBadge(
                      label: sourceLabel,
                      fg: tokens.brandOnAccentContainer,
                      bg: tokens.brandAccentContainer,
                      border: tokens.brandAccent,
                      textTheme: textTheme,
                    ),
                    if (briefing.quietHoursActive)
                      _buildBriefingBadge(
                        label: 'Quiet Hours',
                        fg: tokens.textSecondary,
                        bg: tokens.bgSurfaceRaised,
                        border: tokens.borderStrong,
                        textTheme: textTheme,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const Key('home_briefing_refresh_button'),
                onPressed: isRefreshing
                    ? null
                    : widget.controller.refreshBriefing,
                tooltip: 'Refresh briefing',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                padding: EdgeInsets.zero,
                icon: isRefreshing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandAccent,
                        ),
                      )
                    : Icon(Icons.refresh, size: 18, color: tokens.brandAccent),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(briefing.summaryText, style: textTheme.bodyMedium),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < highlights.length; i++) ...[
              if (i > 0) const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '• ',
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.brandAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      highlights[i],
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
          if (briefing.insights.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final insight in briefing.insights)
                  _buildInsightChip(insight, tokens, textTheme),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBriefingBadge({
    required String label,
    required Color fg,
    required Color bg,
    required Color border,
    required TextTheme textTheme,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(label, style: textTheme.labelSmall?.copyWith(color: fg)),
    );
  }

  Widget _buildInsightChip(
    ProactiveInsightItem insight,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final (fg, bg, border) = switch (insight.severity.toLowerCase()) {
      'high' => (
        tokens.semanticDanger,
        tokens.semanticDangerSurface,
        tokens.semanticDangerBorder,
      ),
      'medium' => (
        tokens.semanticWarning,
        tokens.semanticWarningSurface,
        tokens.semanticWarningBorder,
      ),
      _ => (
        tokens.brandAccent,
        tokens.brandAccentContainer,
        tokens.brandAccent,
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(JarvisRadii.pill),
        border: Border.all(color: border),
      ),
      child: Text(
        insight.title,
        style: textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }

  Widget _buildCalendarCard(
    CalendarEventsSnapshot calendar,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final events = calendar.items;

    return Container(
      key: const Key('home_calendar_card'),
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
                Icons.calendar_today_outlined,
                size: 16,
                color: tokens.brandAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text("Today's Calendar", style: textTheme.titleSmall),
                    if (calendar.isReadOnly)
                      _buildBriefingBadge(
                        label: 'Read-only',
                        fg: tokens.textSecondary,
                        bg: tokens.bgSurfaceRaised,
                        border: tokens.borderStrong,
                        textTheme: textTheme,
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (events.isEmpty)
            Text(
              'No events scheduled today',
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            )
          else
            Column(
              children: [
                for (var i = 0; i < events.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Divider(color: tokens.borderSubtle, height: 1),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 86,
                        child: Text(
                          events[i].allDay
                              ? 'All day'
                              : '${_formatClock(events[i].start)}–${_formatClock(events[i].end)}',
                          style: textTheme.labelSmall?.copyWith(
                            color: tokens.brandAccent,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              events[i].summary,
                              style: textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (events[i].location != null &&
                                events[i].location!.trim().isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                events[i].location!.trim(),
                                style: textTheme.bodySmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _openQuickRecordSheet(String currency) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _QuickRecordSheet(
        controller: widget.controller,
        currency: currency,
      ),
    );
  }

  Future<void> _openFinanceHistorySheet(String currency) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _FinanceHistorySheet(
        key: const Key('finance_history_sheet'),
        controller: widget.controller,
        currency: currency,
      ),
    );
  }

  Future<void> _openUpsertBudgetDialog(String currency) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _UpsertBudgetDialog(
        controller: widget.controller,
        currency: currency,
      ),
    );
  }

  Future<void> _openScanReceiptSheet() async {
    final tokens = context.jarvis;
    final source = await showModalBottomSheet<VisionImageSource>(
      context: context,
      backgroundColor: tokens.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (sheetContext) {
        final sheetTextTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: Column(
              key: const Key('home_scan_receipt_sheet'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Scan Receipt', style: sheetTextTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  'Choose a receipt photo to extract and record a transaction in Chat.',
                  style: sheetTextTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('home_scan_receipt_camera_btn'),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(VisionImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Take Receipt Photo'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('home_scan_receipt_gallery_btn'),
                  onPressed: () =>
                      Navigator.of(sheetContext).pop(VisionImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Choose from Gallery'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (source != null && mounted) {
      widget.onScanReceipt?.call(source);
    }
  }

  Future<void> _openCreateRoutineSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _CreateRoutineSheet(controller: widget.controller),
    );
  }

  Future<void> _confirmDeleteRoutine(RoutineItem routine) async {
    final tokens = context.jarvis;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('delete_routine_dialog'),
        backgroundColor: tokens.bgSurface,
        title: const Text('Delete Routine'),
        content: Text(
          'Delete "${routine.name}"? Its run history will also be removed.',
        ),
        actions: [
          TextButton(
            key: const Key('delete_routine_cancel_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('delete_routine_confirm_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.semanticDanger,
              foregroundColor: tokens.brandOnAccent,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await widget.controller.deleteRoutine(routine.id);
    }
  }

  String _formatRoutineSubtitle(RoutineItem routine) {
    final stepCount = routine.steps.length;
    final stepLabel = stepCount == 1 ? '1 step' : '$stepCount steps';
    final scheduleTime = routine.scheduleTime?.trim();
    if (routine.triggerType == 'schedule' &&
        scheduleTime != null &&
        scheduleTime.isNotEmpty) {
      return '$scheduleTime · $stepLabel';
    }
    return 'Manual · $stepLabel';
  }

  Widget _buildRoutinesCard(JarvisTokens tokens, TextTheme textTheme) {
    final routines = widget.controller.routines;
    final presets = widget.controller.routinePresets;
    final lastRun = widget.controller.lastRoutineRun;
    final isSubmitting = widget.controller.isSubmittingRoutine;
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
                  'Routines',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const Key('home_routines_new_btn'),
                onPressed: isSubmitting ? null : _openCreateRoutineSheet,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('+ New'),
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
              _buildRoutineRow(routines[i], tokens, textTheme),
            ],
          ],
          if (availablePresets.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Quick Presets',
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
                        : () => widget.controller.installRoutinePreset(
                            preset.slug,
                          ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text('+ ${preset.name}'),
                  ),
              ],
            ),
          ],
          if (routines.isEmpty && availablePresets.isEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'No routines configured yet.',
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
            ),
          ],
          if (lastRun != null) ...[
            const SizedBox(height: 10),
            _buildLastRoutineRunBanner(lastRun, tokens, textTheme),
          ],
        ],
      ),
    );
  }

  Widget _buildRoutineRow(
    RoutineItem routine,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final isBusy = widget.controller.busyRoutineIds.contains(routine.id);
    return Row(
      children: [
        Expanded(
          child: Column(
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
                _formatRoutineSubtitle(routine),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        Switch(
          key: Key('home_routine_toggle_${routine.id}'),
          value: routine.isEnabled,
          onChanged: isBusy
              ? null
              : (_) => widget.controller.toggleRoutineEnabled(routine),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        const SizedBox(width: 4),
        OutlinedButton(
          key: Key('home_routine_run_${routine.id}'),
          onPressed: (!routine.isEnabled || isBusy)
              ? null
              : () => widget.controller.runRoutine(routine.id),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 34),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
              : const Text('Run'),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: Key('home_routine_delete_${routine.id}'),
          onPressed: isBusy ? null : () => _confirmDeleteRoutine(routine),
          tooltip: 'Delete routine',
          icon: Icon(
            Icons.delete_outline,
            size: 18,
            color: tokens.textMuted,
          ),
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          padding: EdgeInsets.zero,
        ),
      ],
    );
  }

  Widget _buildLastRoutineRunBanner(
    RoutineRunItem run,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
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
              _buildBriefingBadge(
                label: normalizedStatus,
                fg: fg,
                bg: bg,
                border: fg,
                textTheme: textTheme,
              ),
              if (run.proposalsCreated > 0) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${run.proposalsCreated} proposal(s) created',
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

  Widget _buildFinanceCard(
    FinanceSummaryItem finance,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final currency = finance.currency.isNotEmpty ? finance.currency : 'IDR';
    final netColor = finance.netCashflow >= 0
        ? tokens.semanticSuccess
        : tokens.semanticDanger;

    Widget buildMetricCell({
      required String label,
      required String value,
      required Color valueColor,
    }) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: tokens.bgSurfaceRaised,
            borderRadius: BorderRadius.circular(JarvisRadii.button),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(color: tokens.textMuted),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  maxLines: 1,
                  style: textTheme.labelMedium?.copyWith(
                    color: valueColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      key: const Key('home_finance_card'),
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
                Icons.account_balance_wallet_outlined,
                size: 16,
                color: tokens.brandAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Finance Snapshot',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall,
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton(
                key: const Key('home_finance_budget_btn'),
                onPressed: widget.controller.isSubmittingFinance
                    ? null
                    : () => _openUpsertBudgetDialog(currency),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Budget'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                key: const Key('home_finance_add_btn'),
                onPressed: widget.controller.isSubmittingFinance
                    ? null
                    : () => _openQuickRecordSheet(currency),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('+ Record'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              buildMetricCell(
                label: 'Spent',
                value: formatMoney(finance.totalExpense, currency),
                valueColor: tokens.textPrimary,
              ),
              const SizedBox(width: 6),
              buildMetricCell(
                label: 'Income',
                value: formatMoney(finance.totalIncome, currency),
                valueColor: tokens.semanticSuccess,
              ),
              const SizedBox(width: 6),
              buildMetricCell(
                label: 'Net',
                value: formatMoney(finance.netCashflow, currency),
                valueColor: netColor,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.onScanReceipt != null) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('home_finance_scan_btn'),
                    onPressed: widget.controller.isSubmittingFinance
                        ? null
                        : _openScanReceiptSheet,
                    icon: const Icon(
                      Icons.document_scanner_outlined,
                      size: 16,
                    ),
                    label: const Text(
                      'Scan Receipt',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('home_finance_history_btn'),
                  onPressed: widget.controller.isSubmittingFinance
                      ? null
                      : () => _openFinanceHistorySheet(currency),
                  icon: const Icon(Icons.history_outlined, size: 16),
                  label: const Text(
                    'History',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
          if (finance.budgets.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Budgets',
              style: textTheme.labelMedium?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < finance.budgets.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildBudgetRow(finance.budgets[i], tokens, textTheme),
            ],
          ],
          if (finance.goals.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Savings Goals',
              style: textTheme.labelMedium?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            for (var i = 0; i < finance.goals.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildGoalRow(finance.goals[i], tokens, textTheme),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBudgetRow(
    FinanceBudgetStatusItem budget,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final isWarning = !budget.isOverBudget && budget.percentUsed >= 80;
    final barColor = budget.isOverBudget
        ? tokens.semanticDanger
        : isWarning
        ? tokens.semanticWarning
        : tokens.brandAccent;
    final progress = (budget.percentUsed / 100.0).clamp(0.0, 1.0);
    final budgetCurrency = budget.currency.isNotEmpty ? budget.currency : 'IDR';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    budget.category,
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (budget.isOverBudget)
                    _buildBriefingBadge(
                      label: 'Over budget',
                      fg: tokens.semanticDanger,
                      bg: tokens.semanticDangerSurface,
                      border: tokens.semanticDangerBorder,
                      textTheme: textTheme,
                    )
                  else if (isWarning)
                    _buildBriefingBadge(
                      label: '${budget.percentUsed.round()}%',
                      fg: tokens.semanticWarning,
                      bg: tokens.semanticWarningSurface,
                      border: tokens.semanticWarningBorder,
                      textTheme: textTheme,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${formatMoney(budget.spent, budgetCurrency)} / ${formatMoney(budget.monthlyLimit, budgetCurrency)}',
              style: textTheme.labelSmall?.copyWith(
                color: tokens.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: tokens.bgSurfaceRaised,
            valueColor: AlwaysStoppedAnimation<Color>(barColor),
          ),
        ),
      ],
    );
  }

  Widget _buildGoalRow(
    FinanceGoalItem goal,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    final progress = (goal.progressPercent / 100.0).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                goal.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${goal.progressPercent.round()}%',
              style: textTheme.labelSmall?.copyWith(
                color: tokens.semanticSuccess,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(JarvisRadii.pill),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 5,
            backgroundColor: tokens.bgSurfaceRaised,
            valueColor: AlwaysStoppedAnimation<Color>(tokens.semanticSuccess),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final summary = widget.controller.summary;
        final briefing = widget.controller.briefing;
        final calendar = widget.controller.calendarEvents;
        final finance = widget.controller.financeSummary;
        final tasks = summary?.todayTasks ?? const <TaskItem>[];
        final overdueCount = summary?.overdueCount ?? 0;
        final reminders = summary?.upcomingReminders ?? const <ReminderItem>[];
        final pendingProposals = widget.controller.pendingProposals;
        final visibleExecuted = widget.controller.recentExecuted
            .where((item) => item.canUndo || item.status == 'undone')
            .toList();
        final (slotPillLabel, slotPillColor) =
            switch (widget.controller.smartSlotConfigured) {
              true => ('AI Ready', tokens.brandAccent),
              false => ('Setup AI', tokens.semanticWarning),
              null => ('Online', tokens.textSecondary),
            };

        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: widget.controller.load,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                JarvisSpacing.screenHorizontal,
                12,
                JarvisSpacing.screenHorizontal,
                20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('JARVIS', style: textTheme.titleLarge),
                          const SizedBox(height: 2),
                          Text(
                            'JARVIS Command Center',
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: tokens.bgSurface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(JarvisRadii.pill),
                        side: BorderSide(color: tokens.borderSubtle),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const Key('home_slot_status_pill'),
                        onTap: widget.onOpenAiSettings,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Text(
                            slotPillLabel,
                            style: textTheme.labelSmall?.copyWith(
                              color: slotPillColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: JarvisSpacing.sectionGap),
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                  decoration: BoxDecoration(
                    color: tokens.bgInput,
                    borderRadius: BorderRadius.circular(JarvisRadii.card),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const Key('home_quick_chat_field'),
                          controller: _quickChatController,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _submitQuickChat(),
                          decoration: const InputDecoration(
                            hintText: 'Ask JARVIS or capture a task...',
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            contentPadding: EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: JarvisSpacing.minTouchTarget,
                        height: JarvisSpacing.minTouchTarget,
                        child: FilledButton(
                          key: const Key('home_quick_chat_send_button'),
                          onPressed: _submitQuickChat,
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                JarvisRadii.button,
                              ),
                            ),
                          ),
                          child: const Icon(Icons.arrow_forward, size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
                if (briefing != null) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildBriefingCard(briefing, tokens, textTheme),
                ],
                if (calendar != null && calendar.connected) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildCalendarCard(calendar, tokens, textTheme),
                ],
                if (finance != null) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildFinanceCard(finance, tokens, textTheme),
                ],
                const SizedBox(height: JarvisSpacing.sectionGap),
                _buildRoutinesCard(tokens, textTheme),
                if (widget.controller.errorMessage != null) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.semanticDangerSurface,
                      borderRadius: BorderRadius.circular(JarvisRadii.banner),
                      border: Border.all(color: tokens.semanticDangerBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: tokens.semanticDanger,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.controller.errorMessage!,
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.semanticDanger,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: widget.controller.load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (widget.controller.isLoading && summary == null) ...[
                  const SizedBox(height: 16),
                  Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: tokens.brandAccent,
                      ),
                    ),
                  ),
                ],
                for (final proposal in pendingProposals) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  ApprovalActionCard(
                    proposalId: proposal.id,
                    actionType: proposal.actionType,
                    title: proposal.displayTitle,
                    riskLevel: proposal.riskLevel,
                    payload: proposal.payload,
                    status: proposal.status,
                    timestampLabel: _formatClock(proposal.createdAt),
                    isBusy: widget.controller.busyProposalIds.contains(
                      proposal.id,
                    ),
                    onApprove: () =>
                        widget.controller.approveProposal(proposal.id),
                    onEditApprove: (overridePayload) =>
                        widget.controller.approveProposal(
                          proposal.id,
                          payloadOverride: overridePayload,
                        ),
                    onReject: () =>
                        widget.controller.rejectProposal(proposal.id),
                  ),
                ],
                for (final executed in visibleExecuted) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  ExecutedActionStrip(
                    proposalId: executed.id,
                    actionType: executed.actionType,
                    summary: executed.displayTitle,
                    canUndo: executed.canUndo,
                    status: executed.status,
                    isBusy: widget.controller.busyProposalIds.contains(
                      executed.id,
                    ),
                    onUndo: () => widget.controller.undoProposal(executed.id),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Today's Tasks (${tasks.length})",
                        style: textTheme.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    if (overdueCount > 0)
                      Text(
                        '$overdueCount Overdue',
                        style: textTheme.labelMedium?.copyWith(
                          color: tokens.semanticDanger,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: tokens.bgSurface,
                    borderRadius: BorderRadius.circular(JarvisRadii.card),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: tasks.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(
                            JarvisSpacing.cardPadding,
                          ),
                          child: Text(
                            'No tasks scheduled for today.',
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            for (var i = 0; i < tasks.length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              _TaskRow(
                                task: tasks[i],
                                subtitle: _formatTaskSubtitle(tasks[i]),
                                priorityColor: _priorityColor(
                                  tasks[i].priority,
                                  tokens,
                                ),
                                isBusy: widget.controller.busyTaskIds.contains(
                                  tasks[i].id,
                                ),
                                onToggle: () => widget.controller
                                    .toggleTaskDone(tasks[i]),
                              ),
                            ],
                          ],
                        ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Upcoming Reminders (48h)',
                        style: textTheme.titleMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      'Local Sync',
                      style: textTheme.labelMedium?.copyWith(
                        color: tokens.semanticSuccess,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: tokens.bgSurface,
                    borderRadius: BorderRadius.circular(JarvisRadii.card),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: reminders.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(
                            JarvisSpacing.cardPadding,
                          ),
                          child: Text(
                            'No upcoming reminders in the next 48 hours.',
                            style: textTheme.bodySmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            for (var i = 0; i < reminders.length; i++) ...[
                              if (i > 0) const Divider(height: 1),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: JarvisSpacing.cardPadding,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.notifications_none_outlined,
                                      size: 20,
                                      color: tokens.semanticSuccess,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            reminders[i].title,
                                            style: textTheme.bodyLarge,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            reminders[i].status == 'scheduled'
                                                ? 'Scheduled · Local Sync'
                                                : reminders[i].status,
                                            style: textTheme.bodySmall,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _formatClock(reminders[i].remindAt),
                                      style: textTheme.labelMedium?.copyWith(
                                        color: tokens.semanticSuccess,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                ),
              ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.task,
    required this.subtitle,
    required this.priorityColor,
    required this.isBusy,
    required this.onToggle,
  });

  final TaskItem task;
  final String subtitle;
  final Color priorityColor;
  final bool isBusy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, JarvisSpacing.cardPadding, 6),
      child: Row(
        children: [
          SizedBox(
            width: JarvisSpacing.minTouchTarget,
            height: JarvisSpacing.minTouchTarget,
            child: Checkbox(
              key: Key('home_task_checkbox_${task.id}'),
              value: task.isDone,
              onChanged: isBusy ? null : (_) => onToggle(),
              activeColor: tokens.brandAccent,
              checkColor: tokens.brandOnAccent,
              side: BorderSide(color: tokens.borderStrong, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(JarvisRadii.checkbox),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.title,
                  style: textTheme.bodyLarge?.copyWith(
                    color: task.isDone ? tokens.textMuted : tokens.textPrimary,
                    decoration: task.isDone
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            task.priority.toUpperCase(),
            style: textTheme.labelSmall?.copyWith(color: priorityColor),
          ),
        ],
      ),
    );
  }
}

class _QuickRecordSheet extends StatefulWidget {
  const _QuickRecordSheet({
    required this.controller,
    required this.currency,
  });

  final HomeController controller;
  final String currency;

  @override
  State<_QuickRecordSheet> createState() => _QuickRecordSheetState();
}

class _QuickRecordSheetState extends State<_QuickRecordSheet> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _descriptionController = TextEditingController();
  final TextEditingController _categoryController = TextEditingController();

  String _txType = 'expense';
  String? _amountError;
  String? _descriptionError;
  bool _submitting = false;

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final rawAmount = _amountController.text.replaceAll(',', '').trim();
    final parsedAmount = double.tryParse(rawAmount);
    final description = _descriptionController.text.trim();

    String? amountErr;
    String? descErr;
    if (parsedAmount == null || !parsedAmount.isFinite || parsedAmount <= 0) {
      amountErr = 'Enter an amount greater than 0.';
    }
    if (description.isEmpty) {
      descErr = 'Description is required.';
    }

    if (amountErr != null || descErr != null) {
      setState(() {
        _amountError = amountErr;
        _descriptionError = descErr;
      });
      return;
    }

    setState(() {
      _amountError = null;
      _descriptionError = null;
      _submitting = true;
    });

    final ok = await widget.controller.recordQuickTransaction(
      txType: _txType,
      amount: parsedAmount!,
      description: description,
      category: _categoryController.text.trim(),
      currency: widget.currency,
    );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        JarvisSpacing.screenHorizontal,
        16,
        JarvisSpacing.screenHorizontal,
        16 + bottomInset,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Record Transaction', style: textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Expense'),
                  selected: _txType == 'expense',
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _txType = 'expense'),
                ),
                ChoiceChip(
                  label: const Text('Income'),
                  selected: _txType == 'income',
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _txType = 'income'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('finance_amount_input'),
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Amount (${widget.currency})',
                hintText: 'e.g. 35000',
                errorText: _amountError,
              ),
              onChanged: (_) {
                if (_amountError != null) {
                  setState(() => _amountError = null);
                }
              },
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('finance_description_input'),
              controller: _descriptionController,
              decoration: InputDecoration(
                labelText: 'Description',
                hintText: 'e.g. Kopi pagi',
                errorText: _descriptionError,
              ),
              onChanged: (_) {
                if (_descriptionError != null) {
                  setState(() => _descriptionError = null);
                }
              },
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('finance_category_input'),
              controller: _categoryController,
              decoration: const InputDecoration(
                labelText: 'Category (optional)',
                hintText: 'e.g. food, transport',
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('finance_submit_btn'),
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.brandAccent,
                  foregroundColor: tokens.brandOnAccent,
                ),
                child: _submitting
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandOnAccent,
                        ),
                      )
                    : const Text('Save Transaction'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UpsertBudgetDialog extends StatefulWidget {
  const _UpsertBudgetDialog({
    required this.controller,
    required this.currency,
  });

  final HomeController controller;
  final String currency;

  @override
  State<_UpsertBudgetDialog> createState() => _UpsertBudgetDialogState();
}

class _UpsertBudgetDialogState extends State<_UpsertBudgetDialog> {
  final TextEditingController _categoryController = TextEditingController();
  final TextEditingController _limitController = TextEditingController();

  String? _categoryError;
  String? _limitError;
  bool _submitting = false;

  @override
  void dispose() {
    _categoryController.dispose();
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final category = _categoryController.text.trim();
    final rawLimit = _limitController.text.replaceAll(',', '').trim();
    final parsedLimit = double.tryParse(rawLimit);

    String? catErr;
    String? limErr;
    if (category.isEmpty) {
      catErr = 'Category is required.';
    }
    if (parsedLimit == null || !parsedLimit.isFinite || parsedLimit <= 0) {
      limErr = 'Enter a monthly limit greater than 0.';
    }

    if (catErr != null || limErr != null) {
      setState(() {
        _categoryError = catErr;
        _limitError = limErr;
      });
      return;
    }

    setState(() {
      _categoryError = null;
      _limitError = null;
      _submitting = true;
    });

    final ok = await widget.controller.upsertBudget(
      category: category,
      monthlyLimit: parsedLimit!,
      currency: widget.currency,
    );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return AlertDialog(
      backgroundColor: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      title: Text('Monthly Budget', style: textTheme.titleMedium),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('finance_budget_category_input'),
                controller: _categoryController,
                decoration: InputDecoration(
                  labelText: 'Category',
                  hintText: 'e.g. food, transport',
                  errorText: _categoryError,
                ),
                onChanged: (_) {
                  if (_categoryError != null) {
                    setState(() => _categoryError = null);
                  }
                },
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('finance_budget_limit_input'),
                controller: _limitController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Monthly Limit (${widget.currency})',
                  hintText: 'e.g. 300000',
                  errorText: _limitError,
                ),
                onChanged: (_) {
                  if (_limitError != null) {
                    setState(() => _limitError = null);
                  }
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('finance_budget_submit_btn'),
          onPressed: _submitting ? null : _submit,
          child: const Text('Save Budget'),
        ),
      ],
    );
  }
}

class _CreateRoutineSheet extends StatefulWidget {
  const _CreateRoutineSheet({required this.controller});

  final HomeController controller;

  @override
  State<_CreateRoutineSheet> createState() => _CreateRoutineSheetState();
}

class _CreateRoutineSheetState extends State<_CreateRoutineSheet> {
  static final RegExp _scheduleTimePattern = RegExp(
    r'^([01]\d|2[0-3]):[0-5]\d$',
  );

  static const List<(String, String)> _stepOptions = <(String, String)>[
    ('summarize_tasks', 'Summarize Tasks'),
    ('check_calendar', 'Check Calendar'),
    ('summarize_unread_emails', 'Unread Emails'),
    ('finance_check', 'Finance Check'),
    ('daily_briefing', 'Daily Briefing'),
    ('propose_task', 'Propose Task'),
    ('propose_reminder', 'Propose Reminder'),
  ];

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _scheduleTimeController = TextEditingController(
    text: '08:00',
  );

  final Set<String> _selectedSteps = <String>{'summarize_tasks'};
  String _triggerType = 'manual';
  String? _nameError;
  String? _stepsError;
  String? _scheduleTimeError;
  bool _submitting = false;

  @override
  void dispose() {
    _nameController.dispose();
    _scheduleTimeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    final isScheduled = _triggerType == 'schedule';
    final rawScheduleTime = _scheduleTimeController.text.trim();

    String? nameErr;
    String? stepsErr;
    String? timeErr;

    if (name.isEmpty) {
      nameErr = 'Routine name is required.';
    }
    if (_selectedSteps.isEmpty) {
      stepsErr = 'Select at least one step.';
    }
    if (isScheduled && !_scheduleTimePattern.hasMatch(rawScheduleTime)) {
      timeErr = 'Enter time as HH:MM (00:00–23:59).';
    }

    if (nameErr != null || stepsErr != null || timeErr != null) {
      setState(() {
        _nameError = nameErr;
        _stepsError = stepsErr;
        _scheduleTimeError = timeErr;
      });
      return;
    }

    setState(() {
      _nameError = null;
      _stepsError = null;
      _scheduleTimeError = null;
      _submitting = true;
    });

    final orderedSteps = _stepOptions
        .map((entry) => entry.$1)
        .where(_selectedSteps.contains)
        .toList();

    final ok = await widget.controller.createCustomRoutine(
      name: name,
      stepTypes: orderedSteps,
      triggerType: _triggerType,
      scheduleTime: isScheduled ? rawScheduleTime : null,
    );

    if (!mounted) {
      return;
    }
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        JarvisSpacing.screenHorizontal,
        16,
        JarvisSpacing.screenHorizontal,
        16 + bottomInset,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('New Routine', style: textTheme.titleMedium),
            const SizedBox(height: 12),
            TextField(
              key: const Key('create_routine_name_field'),
              controller: _nameController,
              decoration: InputDecoration(
                labelText: 'Routine Name',
                hintText: 'e.g. Friday Pulse',
                errorText: _nameError,
              ),
              onChanged: (_) {
                if (_nameError != null) {
                  setState(() => _nameError = null);
                }
              },
            ),
            const SizedBox(height: 12),
            Text(
              'Steps',
              style: textTheme.labelMedium?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (stepType, label) in _stepOptions)
                  FilterChip(
                    key: Key('create_routine_step_$stepType'),
                    label: Text(label),
                    selected: _selectedSteps.contains(stepType),
                    onSelected: _submitting
                        ? null
                        : (selected) {
                            setState(() {
                              if (selected) {
                                _selectedSteps.add(stepType);
                              } else {
                                _selectedSteps.remove(stepType);
                              }
                              if (_stepsError != null &&
                                  _selectedSteps.isNotEmpty) {
                                _stepsError = null;
                              }
                            });
                          },
                  ),
              ],
            ),
            if (_stepsError != null) ...[
              const SizedBox(height: 6),
              Text(
                _stepsError!,
                style: textTheme.bodySmall?.copyWith(
                  color: tokens.semanticDanger,
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              'Trigger',
              style: textTheme.labelMedium?.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Manual'),
                  selected: _triggerType == 'manual',
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() {
                          _triggerType = 'manual';
                          _scheduleTimeError = null;
                        }),
                ),
                ChoiceChip(
                  label: const Text('Scheduled'),
                  selected: _triggerType == 'schedule',
                  onSelected: _submitting
                      ? null
                      : (_) => setState(() => _triggerType = 'schedule'),
                ),
              ],
            ),
            if (_triggerType == 'schedule') ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('create_routine_schedule_time_field'),
                controller: _scheduleTimeController,
                decoration: InputDecoration(
                  labelText: 'Schedule Time (HH:MM)',
                  hintText: '08:00',
                  errorText: _scheduleTimeError,
                ),
                onChanged: (_) {
                  if (_scheduleTimeError != null) {
                    setState(() => _scheduleTimeError = null);
                  }
                },
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('create_routine_submit_btn'),
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.brandAccent,
                  foregroundColor: tokens.brandOnAccent,
                ),
                child: _submitting
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.brandOnAccent,
                        ),
                      )
                    : const Text('Create Routine'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FinanceHistorySheet extends StatefulWidget {
  const _FinanceHistorySheet({
    super.key,
    required this.controller,
    required this.currency,
  });

  final HomeController controller;
  final String currency;

  @override
  State<_FinanceHistorySheet> createState() => _FinanceHistorySheetState();
}

class _FinanceHistorySheetState extends State<_FinanceHistorySheet> {
  static const List<String> _monthNames = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  late int _selectedYear;
  late int _selectedMonth;
  String? _selectedType;
  List<FinanceTransactionItem> _items = const <FinanceTransactionItem>[];
  bool _isLoading = true;
  String? _error;
  String? _actionError;
  final Set<String> _deletingIds = <String>{};
  final Set<String> _savingIds = <String>{};
  String? _editingTransactionId;
  final TextEditingController _editAmountController = TextEditingController();
  final TextEditingController _editCategoryController = TextEditingController();
  String? _editAmountError;
  String? _editCategoryError;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedYear = now.year;
    _selectedMonth = now.month;
    _load();
  }

  @override
  void dispose() {
    _editAmountController.dispose();
    _editCategoryController.dispose();
    super.dispose();
  }

  String get _monthParam =>
      '${_selectedYear.toString().padLeft(4, '0')}-${_selectedMonth.toString().padLeft(2, '0')}';

  String get _monthLabel => '${_monthNames[_selectedMonth - 1]} $_selectedYear';

  String _formatEditableAmount(double amount) {
    if (!amount.isFinite) {
      return '';
    }
    if ((amount - amount.truncateToDouble()).abs() < 0.005) {
      return amount.truncate().toString();
    }
    return amount.toStringAsFixed(2);
  }

  void _startEditing(FinanceTransactionItem tx) {
    if (_deletingIds.contains(tx.id) || _savingIds.contains(tx.id)) {
      return;
    }
    setState(() {
      _editingTransactionId = tx.id;
      _editAmountController.text = _formatEditableAmount(tx.amount);
      _editCategoryController.text = tx.category;
      _editAmountError = null;
      _editCategoryError = null;
      _actionError = null;
    });
  }

  void _cancelEditing() {
    if (_editingTransactionId == null &&
        _editAmountError == null &&
        _editCategoryError == null) {
      return;
    }
    setState(() {
      _editingTransactionId = null;
      _editAmountError = null;
      _editCategoryError = null;
    });
  }

  Future<void> _saveEdit(FinanceTransactionItem tx) async {
    if (_savingIds.contains(tx.id) || _deletingIds.contains(tx.id)) {
      return;
    }
    final rawAmount = _editAmountController.text.replaceAll(',', '').trim();
    final parsedAmount = double.tryParse(rawAmount);
    String? amountError;
    if (rawAmount.isEmpty ||
        parsedAmount == null ||
        !parsedAmount.isFinite ||
        parsedAmount <= 0) {
      amountError = 'Enter a positive amount';
    }
    final trimmedCategory = _editCategoryController.text.trim().toLowerCase();
    String? categoryError;
    if (trimmedCategory.isEmpty) {
      categoryError = 'Category is required';
    }
    if (amountError != null || categoryError != null) {
      setState(() {
        _editAmountError = amountError;
        _editCategoryError = categoryError;
      });
      return;
    }

    setState(() {
      _savingIds.add(tx.id);
      _editAmountError = null;
      _editCategoryError = null;
      _actionError = null;
    });

    final updated = await widget.controller.updateTransaction(
      tx.id,
      amount: parsedAmount,
      category: trimmedCategory,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _savingIds.remove(tx.id);
      if (updated != null) {
        _items = _items
            .map((item) => item.id == tx.id ? updated : item)
            .toList();
        if (_editingTransactionId == tx.id) {
          _editingTransactionId = null;
          _editAmountError = null;
          _editCategoryError = null;
        }
      } else {
        _actionError =
            widget.controller.errorMessage ?? 'Failed to update transaction.';
      }
    });
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _error = null;
      _actionError = null;
    });
    try {
      final items = await widget.controller.fetchTransactions(
        month: _monthParam,
        txType: _selectedType,
      );
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _items = items;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) {
        return;
      }
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  void _shiftMonth(int delta) {
    var year = _selectedYear;
    var month = _selectedMonth + delta;
    if (month < 1) {
      month = 12;
      year -= 1;
    } else if (month > 12) {
      month = 1;
      year += 1;
    }
    _cancelEditing();
    setState(() {
      _selectedYear = year;
      _selectedMonth = month;
    });
    _load();
  }

  void _selectType(String? txType) {
    if (_selectedType == txType) {
      return;
    }
    _cancelEditing();
    setState(() {
      _selectedType = txType;
    });
    _load();
  }

  String _formatLocalTime(DateTime dt) {
    final local = dt.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final mon = _monthNames[local.month - 1];
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day $mon · $hour:$minute';
  }

  Future<void> _confirmAndDelete(FinanceTransactionItem tx) async {
    if (_deletingIds.contains(tx.id) || _savingIds.contains(tx.id)) {
      return;
    }
    final itemCurrency = tx.currency.trim().isNotEmpty
        ? tx.currency
        : widget.currency;
    final titleText = tx.description.trim().isNotEmpty
        ? tx.description.trim()
        : tx.category;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final tokens = dialogContext.jarvis;
        return AlertDialog(
          key: const Key('delete_transaction_dialog'),
          title: const Text('Delete transaction?'),
          content: Text(
            'Remove "$titleText" (${formatMoney(tx.amount, itemCurrency)})? This cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: tokens.semanticDanger,
                foregroundColor: Colors.white,
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _deletingIds.add(tx.id);
      _actionError = null;
    });
    final ok = await widget.controller.deleteTransaction(tx.id);
    if (!mounted) {
      return;
    }
    setState(() {
      _deletingIds.remove(tx.id);
      if (ok) {
        _items = _items.where((item) => item.id != tx.id).toList();
        if (_editingTransactionId == tx.id) {
          _editingTransactionId = null;
          _editAmountError = null;
          _editCategoryError = null;
        }
      } else {
        _actionError =
            widget.controller.errorMessage ?? 'Failed to delete transaction.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final viewInsetsBottom = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsetsBottom),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              JarvisSpacing.screenHorizontal,
              16,
              JarvisSpacing.screenHorizontal,
              16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Transaction History',
                        style: textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, size: 20),
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.bgSurfaceRaised,
                    borderRadius: BorderRadius.circular(JarvisRadii.button),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        key: const Key('finance_history_prev_month'),
                        onPressed: () => _shiftMonth(-1),
                        icon: const Icon(Icons.chevron_left),
                        tooltip: 'Previous month',
                        visualDensity: VisualDensity.compact,
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            _monthLabel,
                            key: const Key('finance_history_month_label'),
                            style: textTheme.titleSmall,
                          ),
                        ),
                      ),
                      IconButton(
                        key: const Key('finance_history_next_month'),
                        onPressed: () => _shiftMonth(1),
                        icon: const Icon(Icons.chevron_right),
                        tooltip: 'Next month',
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('All'),
                      selected: _selectedType == null,
                      onSelected: (_) => _selectType(null),
                    ),
                    ChoiceChip(
                      label: const Text('Expense'),
                      selected: _selectedType == 'expense',
                      onSelected: (_) => _selectType('expense'),
                    ),
                    ChoiceChip(
                      label: const Text('Income'),
                      selected: _selectedType == 'income',
                      onSelected: (_) => _selectType('income'),
                    ),
                  ],
                ),
                if (_actionError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _actionError!,
                    key: const Key('finance_history_action_error'),
                    style: textTheme.bodySmall?.copyWith(
                      color: tokens.semanticDanger,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Flexible(
                  child: _buildBody(tokens, textTheme),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(JarvisTokens tokens, TextTheme textTheme) {
    if (_isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline,
              color: tokens.semanticDanger,
              size: 28,
            ),
            const SizedBox(height: 8),
            Text(
              'Could not load transactions.',
              style: textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              _error!,
              style: textTheme.bodySmall?.copyWith(color: tokens.textMuted),
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _load,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(
            'No transactions for $_monthLabel.',
            style: textTheme.bodyMedium?.copyWith(color: tokens.textMuted),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      itemCount: _items.length,
      separatorBuilder: (_, _) => Divider(
        height: 12,
        color: tokens.borderSubtle,
      ),
      itemBuilder: (context, index) {
        final tx = _items[index];
        final isIncome = tx.txType == 'income';
        final itemCurrency = tx.currency.trim().isNotEmpty
            ? tx.currency
            : widget.currency;
        final amountText =
            '${isIncome ? '+' : '-'}${formatMoney(tx.amount, itemCurrency)}';
        final isDeleting = _deletingIds.contains(tx.id);
        final isSaving = _savingIds.contains(tx.id);
        final isEditing = _editingTransactionId == tx.id;
        final title = tx.description.trim().isNotEmpty
            ? tx.description.trim()
            : tx.category;

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${tx.category} · ${_formatLocalTime(tx.occurredAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 136),
                  child: Text(
                    amountText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: isIncome
                          ? tokens.semanticSuccess
                          : tokens.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                IconButton(
                  key: Key('finance_tx_edit_${tx.id}'),
                  onPressed: (isDeleting || isSaving)
                      ? null
                      : () {
                          if (isEditing) {
                            _cancelEditing();
                          } else {
                            _startEditing(tx);
                          }
                        },
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: isEditing ? tokens.brandAccent : tokens.textMuted,
                  ),
                  tooltip: 'Edit transaction',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                ),
                IconButton(
                  key: Key('finance_tx_delete_${tx.id}'),
                  onPressed: (isDeleting || isSaving)
                      ? null
                      : () => _confirmAndDelete(tx),
                  icon: isDeleting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: tokens.textMuted,
                        ),
                  tooltip: 'Delete transaction',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            if (isEditing) ...[
              const SizedBox(height: 8),
              Container(
                key: Key('finance_tx_editor_${tx.id}'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: tokens.bgSurfaceRaised,
                  borderRadius: BorderRadius.circular(JarvisRadii.button),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: Key('finance_tx_edit_amount_${tx.id}'),
                      controller: _editAmountController,
                      enabled: !isSaving,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Amount ($itemCurrency)',
                        isDense: true,
                        errorText: _editAmountError,
                      ),
                      onChanged: (_) {
                        if (_editAmountError != null) {
                          setState(() => _editAmountError = null);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: Key('finance_tx_edit_category_${tx.id}'),
                      controller: _editCategoryController,
                      enabled: !isSaving,
                      decoration: InputDecoration(
                        labelText: 'Category',
                        isDense: true,
                        errorText: _editCategoryError,
                      ),
                      onChanged: (_) {
                        if (_editCategoryError != null) {
                          setState(() => _editCategoryError = null);
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          key: Key('finance_tx_edit_cancel_${tx.id}'),
                          onPressed: isSaving ? null : _cancelEditing,
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: Key('finance_tx_edit_save_${tx.id}'),
                          onPressed: isSaving ? null : () => _saveEdit(tx),
                          style: FilledButton.styleFrom(
                            backgroundColor: tokens.brandAccent,
                            foregroundColor: tokens.brandOnAccent,
                          ),
                          child: isSaving
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: tokens.brandOnAccent,
                                  ),
                                )
                              : const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
