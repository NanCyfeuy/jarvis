import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../shared/widgets/action_cards.dart';
import '../finance/activity_widgets.dart';
import '../finance/finance_shell.dart';
import '../routines/routines_card.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_format.dart';
import 'home_controller.dart';
import 'home_failure_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onQuickChatSubmit,
    this.onOpenAiSettings,
    this.onScanReceipt,
    this.onOpenFinance,
    this.onOpenCalendar,
    this.onEditCreated,
    this.onRefresh,
    this.tasksController,
  });

  final HomeController controller;
  final ValueChanged<String>? onQuickChatSubmit;
  final VoidCallback? onOpenAiSettings;
  final ValueChanged<VisionImageSource>? onScanReceipt;
  final ValueChanged<FinanceEntryPoint>? onOpenFinance;
  final VoidCallback? onOpenCalendar;

  /// Opens what an executed action created; without it there is no Edit button.
  final Future<void> Function(String proposalId, CreatedItem item)?
  onEditCreated;

  /// Reloads what Home shows; without it, only [controller] is reloaded.
  final Future<void> Function()? onRefresh;

  /// Tells whether reminder alarms can ring.
  final TasksController? tasksController;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _quickChatController = TextEditingController();
  bool _showAllHighlights = false;

  static const _highlightPreview = 3;
  ReminderNotificationPermissionStatus? _shownAlarmPermission;

  @override
  void initState() {
    super.initState();
    widget.tasksController?.addListener(_onTasksChanged);
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tasksController != widget.tasksController) {
      oldWidget.tasksController?.removeListener(_onTasksChanged);
      widget.tasksController?.addListener(_onTasksChanged);
    }
    if (oldWidget.controller != widget.controller &&
        !widget.controller.hasLoaded &&
        !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void dispose() {
    widget.tasksController?.removeListener(_onTasksChanged);
    _quickChatController.dispose();
    super.dispose();
  }

  Future<void> Function()? _editCallback(ActionProposalItem executed) {
    final edit = widget.onEditCreated;
    final created = executed.createdItem;
    if (edit == null || created == null) {
      return null;
    }
    return () => edit(executed.id, created);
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
        parts.add('Overdue · ${formatRelativeDateTime(task.dueAt!)}');
      } else {
        parts.add('Due ${_formatClock(task.dueAt!)}');
      }
    }
    if (parts.isEmpty) {
      return task.status.replaceAll('_', ' ');
    }
    return parts.join(' · ');
  }

  /// The failure card of [part], unless the error banner says the same.
  List<Widget> _failureCard(HomePart part) {
    final controller = widget.controller;
    final message = controller.failureOf(part);
    if (message == null || message == controller.errorMessage) {
      return const <Widget>[];
    }
    return [
      const SizedBox(height: JarvisSpacing.sectionGap),
      HomeFailureCard(
        key: Key('home_error_${part.name}'),
        part: part,
        message: message,
        hasData: controller.hasData(part),
        isRetrying: controller.isRetrying(part),
        onRetry: () => controller.retry(part),
      ),
    ];
  }

  ReminderNotificationPermissionStatus? get _alarmPermission =>
      widget.tasksController?.notificationPermissionStatus;

  // The tasks controller also notifies while the shell is building, so the
  // rebuild waits until that is over.
  void _onTasksChanged() {
    if (_alarmPermission != _shownAlarmPermission) {
      scheduleMicrotask(() {
        if (mounted) {
          setState(() {});
        }
      });
    }
  }

  Widget _buildAlarmStatus(JarvisTokens tokens, TextTheme textTheme) {
    final permission = _alarmPermission;
    _shownAlarmPermission = permission;
    final (label, color) = switch (permission) {
      ReminderNotificationPermissionStatus.granted => (
        'Alarms on',
        tokens.semanticSuccess,
      ),
      ReminderNotificationPermissionStatus.denied => (
        'Notifications off',
        tokens.semanticWarning,
      ),
      _ => (null, null),
    };
    if (label == null) {
      return const SizedBox.shrink();
    }
    return Text(label, style: textTheme.labelMedium?.copyWith(color: color));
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
    final canExpand = briefing.highlights.length > _highlightPreview;
    final highlights = _showAllHighlights
        ? briefing.highlights
        : briefing.highlights.take(_highlightPreview).toList();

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
                constraints: const BoxConstraints(
                  minWidth: JarvisSpacing.minTouchTarget,
                  minHeight: JarvisSpacing.minTouchTarget,
                ),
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
          if (canExpand)
            TextButton(
              key: const Key('home_briefing_highlights_toggle'),
              onPressed: () =>
                  setState(() => _showAllHighlights = !_showAllHighlights),
              style: TextButton.styleFrom(
                minimumSize: const Size.square(JarvisSpacing.minTouchTarget),
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
              ),
              child: Text(
                _showAllHighlights
                    ? 'Show less'
                    : 'Show all (${briefing.highlights.length})',
              ),
            ),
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
    final events = widget.controller.todayEvents;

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
              if (widget.onOpenCalendar != null)
                TextButton(
                  key: const Key('home_calendar_week'),
                  onPressed: widget.onOpenCalendar,
                  style: TextButton.styleFrom(
                    minimumSize: const Size.square(
                      JarvisSpacing.minTouchTarget,
                    ),
                    tapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                  ),
                  child: const Text('Week'),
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
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.account_balance_wallet_outlined,
                    size: 16,
                    color: tokens.brandAccent,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Finance Snapshot',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  OutlinedButton(
                    key: const Key('home_finance_budget_btn'),
                    onPressed: () =>
                        widget.onOpenFinance?.call(FinanceEntryPoint.budgets),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: const Text('Budget'),
                  ),
                  FilledButton(
                    key: const Key('home_finance_add_btn'),
                    onPressed: () =>
                        widget.onOpenFinance?.call(FinanceEntryPoint.addSheet),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 34),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: const Text('+ Record'),
                  ),
                ],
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
                    onPressed: _openScanReceiptSheet,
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
                      visualDensity: VisualDensity.standard,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('home_finance_history_btn'),
                  onPressed: () => widget.onOpenFinance?.call(
                    FinanceEntryPoint.transactions,
                  ),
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
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.padded,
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Savings Goals',
                    style: textTheme.labelMedium?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('home_goals_open'),
                  onPressed: () =>
                      widget.onOpenFinance?.call(FinanceEntryPoint.goals),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  ),
                  child: const Text('Manage'),
                ),
              ],
            ),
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
    final categoryLabel = budget.category == 'overall'
        ? 'Overall'
        : categoryFor(widget.controller.financeCategories, budget.category).name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  categoryLabel,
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
              '${goal.percentSaved}%',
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
            value: goal.percentSaved / 100,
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
            onRefresh: widget.onRefresh ?? widget.controller.load,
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
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: const Key('home_slot_status_pill'),
                        onTap: widget.onOpenAiSettings,
                        borderRadius: BorderRadius.circular(JarvisRadii.pill),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            minWidth: JarvisSpacing.minTouchTarget,
                            minHeight: JarvisSpacing.minTouchTarget,
                          ),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.bgSurface,
                                borderRadius: BorderRadius.circular(
                                  JarvisRadii.pill,
                                ),
                                border: Border.all(color: tokens.borderSubtle),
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
                ..._failureCard(HomePart.briefing),
                if (calendar != null && calendar.connected) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildCalendarCard(calendar, tokens, textTheme),
                ],
                ..._failureCard(HomePart.calendar),
                if (finance != null) ...[
                  const SizedBox(height: JarvisSpacing.sectionGap),
                  _buildFinanceCard(finance, tokens, textTheme),
                ],
                ..._failureCard(HomePart.finance),
                const SizedBox(height: JarvisSpacing.sectionGap),
                RoutinesCard(controller: widget.controller),
                ..._failureCard(HomePart.routines),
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
                          onPressed: widget.onRefresh ?? widget.controller.load,
                          style: TextButton.styleFrom(
                            minimumSize: const Size.square(
                              JarvisSpacing.minTouchTarget,
                            ),
                            tapTargetSize: MaterialTapTargetSize.padded,
                            visualDensity: VisualDensity.standard,
                          ),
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
                    summary:
                        executed.createdItem?.displayTitle ??
                        executed.displayTitle,
                    canUndo: executed.canUndo,
                    status: executed.status,
                    isBusy: widget.controller.busyProposalIds.contains(
                      executed.id,
                    ),
                    onUndo: () => widget.controller.undoProposal(executed.id),
                    onEdit: _editCallback(executed),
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
                    _buildAlarmStatus(tokens, textTheme),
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
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                                            formatRelativeDateTime(
                                              reminders[i].nextTime,
                                            ),
                                            style: textTheme.labelMedium
                                                ?.copyWith(
                                                  color: tokens.semanticSuccess,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                          if (reminders[i].status !=
                                              'scheduled') ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              reminders[i].status,
                                              style: textTheme.bodySmall,
                                            ),
                                          ],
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
