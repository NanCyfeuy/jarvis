import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/action_cards.dart';
import 'home_controller.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.controller,
    this.onQuickChatSubmit,
    this.onOpenAiSettings,
  });

  final HomeController controller;
  final ValueChanged<String>? onQuickChatSubmit;
  final VoidCallback? onOpenAiSettings;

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
