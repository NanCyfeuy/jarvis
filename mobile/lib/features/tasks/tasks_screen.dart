import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import 'tasks_controller.dart';

enum _ReminderTimePreset { in15m, in1h, tomorrowMorning, custom }

String _formatLocalDateTime(DateTime dt) {
  final local = dt.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hh:$mm';
}

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, required this.controller});

  final TasksController controller;

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen>
    with WidgetsBindingObserver {
  static const List<FontFeature> _tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.controller.hasLoaded && !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.controller.refreshNotificationSync();
    }
  }

  @override
  void didUpdateWidget(covariant TasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        !widget.controller.hasLoaded &&
        !widget.controller.isLoading) {
      widget.controller.load();
    }
  }

  String _formatDateTime(DateTime dt) {
    final local = dt.toLocal();
    final nowLocal = DateTime.now();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');

    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final targetDay = DateTime(local.year, local.month, local.day);
    final diffDays = targetDay.difference(today).inDays;

    if (diffDays == 0) {
      return 'Today $hh:$mm';
    }
    if (diffDays == 1) {
      return 'Tomorrow $hh:$mm';
    }
    if (diffDays == -1) {
      return 'Yesterday $hh:$mm';
    }
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hh:$mm';
  }

  String _formatTaskSubtitle(TaskItem task) {
    final parts = <String>[];
    final tag = task.projectTag?.trim();
    if (tag != null && tag.isNotEmpty) {
      parts.add(tag);
    }
    if (task.isDone) {
      parts.add('Completed');
    } else if (task.dueAt != null) {
      parts.add(_formatDateTime(task.dueAt!));
    } else {
      parts.add(task.status.replaceAll('_', ' '));
    }
    return parts.join(' · ');
  }

  DateTime _resolvePresetTime(_ReminderTimePreset preset) {
    final now = DateTime.now();
    return switch (preset) {
      _ReminderTimePreset.in15m => now.toUtc().add(const Duration(minutes: 15)),
      _ReminderTimePreset.in1h => now.toUtc().add(const Duration(hours: 1)),
      _ReminderTimePreset.tomorrowMorning => DateTime(
        now.year,
        now.month,
        now.day + 1,
        9,
        0,
      ).toUtc(),
      _ReminderTimePreset.custom => now.toUtc().add(const Duration(hours: 1)),
    };
  }

  Future<void> _openCreateModal() async {
    final isTasksSegment = widget.controller.segment == TasksTabSegment.tasks;
    if (isTasksSegment) {
      await _showCreateTaskSheet();
    } else {
      await _showCreateReminderSheet();
    }
  }

  Future<void> _showCreateTaskSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _CreateTaskSheet(controller: widget.controller),
    );
  }

  Future<void> _showCreateReminderSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: context.jarvis.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(JarvisRadii.card),
        ),
      ),
      builder: (_) => _CreateReminderSheet(
        controller: widget.controller,
        resolvePresetTime: _resolvePresetTime,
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
        final controller = widget.controller;
        final tasks = controller.tasks;
        final reminders = controller.reminders;

        return SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: tokens.brandAccent,
            onRefresh: controller.load,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                JarvisSpacing.screenHorizontal,
                12,
                JarvisSpacing.screenHorizontal,
                20,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context, tokens, textTheme),
                  const SizedBox(height: 14),
                  _buildSegmentedSwitcher(
                    tokens: tokens,
                    textTheme: textTheme,
                    segment: controller.segment,
                    tasksCount: tasks.length,
                    remindersCount: reminders.length,
                  ),
                  if (controller.errorMessage != null) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildErrorBanner(
                      tokens: tokens,
                      textTheme: textTheme,
                      message: controller.errorMessage!,
                    ),
                  ],
                  if (controller.isLoading && !controller.hasLoaded) ...[
                    const SizedBox(height: 24),
                    Center(
                      child: CircularProgressIndicator(
                        color: tokens.brandAccent,
                      ),
                    ),
                  ] else if (controller.segment == TasksTabSegment.tasks) ...[
                    const SizedBox(height: JarvisSpacing.sectionGap),
                    _buildFilterRow(
                      tokens: tokens,
                      textTheme: textTheme,
                      selected: controller.taskFilter,
                      overdueCount: controller.overdueCount,
                    ),
                    const SizedBox(height: 14),
                    _buildTasksContent(
                      tokens: tokens,
                      textTheme: textTheme,
                      controller: controller,
                    ),
                  ] else ...[
                    const SizedBox(height: 14),
                    _buildRemindersContent(
                      tokens: tokens,
                      textTheme: textTheme,
                      controller: controller,
                    ),
                  ],
                  if (controller.showNotificationPermissionWarning) ...[
                    const SizedBox(height: 14),
                    _buildPermissionWarningBanner(
                      tokens: tokens,
                      textTheme: textTheme,
                      onEnable: controller.requestNotificationPermission,
                    ),
                  ] else if (controller.notificationPermissionStatus ==
                      ReminderNotificationPermissionStatus.granted) ...[
                    const SizedBox(height: 14),
                    _buildLocalSyncBanner(
                      tokens: tokens,
                      textTheme: textTheme,
                      syncedCount: controller.syncedAlarmsCount,
                      upcomingCount: controller.upcomingRemindersCount,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    JarvisTokens tokens,
    TextTheme textTheme,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Tasks & Reminders',
            style: textTheme.titleLarge,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          key: const Key('tasks_new_button'),
          onPressed: _openCreateModal,
          style: FilledButton.styleFrom(
            backgroundColor: tokens.brandAccent,
            foregroundColor: tokens.brandOnAccent,
            minimumSize: const Size(0, 42),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(JarvisRadii.pill),
            ),
          ),
          child: const Text('+ New'),
        ),
      ],
    );
  }

  Widget _buildSegmentedSwitcher({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TasksTabSegment segment,
    required int tasksCount,
    required int remindersCount,
  }) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              buttonKey: const Key('tasks_segment_tasks'),
              label: 'Tasks ($tasksCount)',
              selected: segment == TasksTabSegment.tasks,
              tokens: tokens,
              textTheme: textTheme,
              onTap: () => widget.controller.setSegment(TasksTabSegment.tasks),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SegmentButton(
              buttonKey: const Key('tasks_segment_reminders'),
              label: 'Reminders ($remindersCount)',
              selected: segment == TasksTabSegment.reminders,
              tokens: tokens,
              textTheme: textTheme,
              onTap: () =>
                  widget.controller.setSegment(TasksTabSegment.reminders),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterRow({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TaskFilter selected,
    required int overdueCount,
  }) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _FilterPill(
            buttonKey: const Key('tasks_filter_all'),
            label: 'All',
            selected: selected == TaskFilter.all,
            tokens: tokens,
            textTheme: textTheme,
            onTap: () => widget.controller.setTaskFilter(TaskFilter.all),
          ),
          const SizedBox(width: 6),
          _FilterPill(
            buttonKey: const Key('tasks_filter_todo'),
            label: 'Todo',
            selected: selected == TaskFilter.todo,
            tokens: tokens,
            textTheme: textTheme,
            onTap: () => widget.controller.setTaskFilter(TaskFilter.todo),
          ),
          const SizedBox(width: 6),
          _FilterPill(
            buttonKey: const Key('tasks_filter_overdue'),
            label: 'Overdue ($overdueCount)',
            selected: selected == TaskFilter.overdue,
            isDangerAccent: overdueCount > 0,
            tokens: tokens,
            textTheme: textTheme,
            onTap: () => widget.controller.setTaskFilter(TaskFilter.overdue),
          ),
          const SizedBox(width: 6),
          _FilterPill(
            buttonKey: const Key('tasks_filter_done'),
            label: 'Done',
            selected: selected == TaskFilter.done,
            tokens: tokens,
            textTheme: textTheme,
            onTap: () => widget.controller.setTaskFilter(TaskFilter.done),
          ),
        ],
      ),
    );
  }

  Widget _buildTasksContent({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TasksController controller,
  }) {
    final visible = controller.filteredTasks;
    if (visible.isEmpty) {
      return _buildEmptyCard(
        tokens: tokens,
        textTheme: textTheme,
        icon: Icons.check_circle_outline,
        title: controller.taskFilter == TaskFilter.all
            ? 'No tasks yet'
            : 'No matching tasks',
        subtitle: controller.taskFilter == TaskFilter.all
            ? 'Tap + New to add a task or create one in Chat.'
            : 'Try another filter or add a new task.',
      );
    }

    if (controller.taskFilter == TaskFilter.all) {
      final overdueTasks = visible
          .where((task) => task.isOverdue)
          .toList(growable: false);
      final activeUpcoming = visible
          .where((task) => !task.isOverdue)
          .toList(growable: false);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (overdueTasks.isNotEmpty) ...[
            Text(
              'Overdue',
              style: textTheme.titleSmall?.copyWith(
                color: tokens.semanticDanger,
              ),
            ),
            const SizedBox(height: 8),
            _buildTaskGroupCard(
              tokens: tokens,
              textTheme: textTheme,
              tasks: overdueTasks,
              borderColor: tokens.semanticDangerBorder,
              controller: controller,
            ),
            if (activeUpcoming.isNotEmpty) const SizedBox(height: 16),
          ],
          if (activeUpcoming.isNotEmpty) ...[
            Text(
              'Active & Upcoming',
              style: textTheme.titleSmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            _buildTaskGroupCard(
              tokens: tokens,
              textTheme: textTheme,
              tasks: activeUpcoming,
              borderColor: tokens.borderSubtle,
              controller: controller,
            ),
          ],
        ],
      );
    }

    final borderColor = controller.taskFilter == TaskFilter.overdue
        ? tokens.semanticDangerBorder
        : tokens.borderSubtle;
    return _buildTaskGroupCard(
      tokens: tokens,
      textTheme: textTheme,
      tasks: visible,
      borderColor: borderColor,
      controller: controller,
    );
  }

  Widget _buildTaskGroupCard({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required List<TaskItem> tasks,
    required Color borderColor,
    required TasksController controller,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        children: [
          for (var i = 0; i < tasks.length; i++) ...[
            _buildTaskRow(
              tokens: tokens,
              textTheme: textTheme,
              task: tasks[i],
              isBusy: controller.busyTaskIds.contains(tasks[i].id),
              onToggle: () => controller.toggleTaskDone(tasks[i]),
              onDelete: () => controller.deleteTask(tasks[i].id),
            ),
            if (i < tasks.length - 1)
              Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
          ],
        ],
      ),
    );
  }

  Widget _buildTaskRow({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TaskItem task,
    required bool isBusy,
    required VoidCallback onToggle,
    required VoidCallback onDelete,
  }) {
    final isDone = task.isDone;
    final isOverdue = task.isOverdue;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: JarvisSpacing.minTouchTarget,
            height: JarvisSpacing.minTouchTarget,
            child: InkWell(
              key: Key('tasks_checkbox_${task.id}'),
              borderRadius: BorderRadius.circular(JarvisRadii.button),
              onTap: isBusy ? null : onToggle,
              child: Center(
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: isDone ? tokens.semanticSuccess : Colors.transparent,
                    borderRadius: BorderRadius.circular(JarvisRadii.checkbox),
                    border: Border.all(
                      color: isDone
                          ? tokens.semanticSuccess
                          : isOverdue
                          ? tokens.semanticDanger
                          : tokens.borderStrong,
                      width: 1.6,
                    ),
                  ),
                  child: isDone
                      ? Icon(
                          Icons.check,
                          size: 16,
                          color: tokens.brandOnAccent,
                        )
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  task.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyLarge?.copyWith(
                    color: isDone ? tokens.textMuted : tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatTaskSubtitle(task),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: isOverdue
                        ? tokens.semanticDanger
                        : isDone
                        ? tokens.textMuted
                        : tokens.textSecondary,
                    fontFeatures: _tabularFigures,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _buildPriorityTag(tokens: tokens, textTheme: textTheme, task: task),
          IconButton(
            key: Key('tasks_delete_${task.id}'),
            onPressed: isBusy ? null : onDelete,
            tooltip: 'Delete task',
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(
              minWidth: 40,
              minHeight: JarvisSpacing.minTouchTarget,
            ),
            icon: Icon(
              Icons.delete_outline,
              size: 18,
              color: tokens.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriorityTag({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TaskItem task,
  }) {
    if (task.isDone) {
      return Text(
        'DONE',
        style: textTheme.labelSmall?.copyWith(color: tokens.semanticSuccess),
      );
    }

    final normalized = task.priority.toLowerCase();
    if (normalized == 'urgent') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tokens.semanticDangerSurface,
          borderRadius: BorderRadius.circular(JarvisRadii.badge),
          border: Border.all(color: tokens.semanticDangerBorder),
        ),
        child: Text(
          'URGENT',
          style: textTheme.labelSmall?.copyWith(color: tokens.semanticDanger),
        ),
      );
    }

    final (label, color) = switch (normalized) {
      'high' => ('HIGH', tokens.semanticWarning),
      'medium' => ('MED', tokens.textSecondary),
      _ => ('LOW', tokens.textMuted),
    };
    return Text(
      label,
      style: textTheme.labelSmall?.copyWith(color: color),
    );
  }

  Widget _buildRemindersContent({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TasksController controller,
  }) {
    final reminders = controller.reminders;
    if (reminders.isEmpty) {
      return _buildEmptyCard(
        tokens: tokens,
        textTheme: textTheme,
        icon: Icons.notifications_none_outlined,
        title: 'No reminders yet',
        subtitle: 'Tap + New to schedule a local Android alarm.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < reminders.length; i++) ...[
          _buildReminderCard(
            tokens: tokens,
            textTheme: textTheme,
            reminder: reminders[i],
            isBusy: controller.busyReminderIds.contains(reminders[i].id),
            onDismiss: () => controller.dismissReminder(reminders[i]),
            onDelete: () => controller.deleteReminder(reminders[i].id),
          ),
          if (i < reminders.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildReminderCard({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required ReminderItem reminder,
    required bool isBusy,
    required VoidCallback onDismiss,
    required VoidCallback onDelete,
  }) {
    final isScheduled = reminder.status == 'scheduled';

    return Container(
      padding: const EdgeInsets.all(JarvisSpacing.cardPadding),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isScheduled
                      ? tokens.brandAccentContainer
                      : tokens.bgSurfaceRaised,
                  borderRadius: BorderRadius.circular(JarvisRadii.button),
                ),
                child: Icon(
                  Icons.notifications_none_outlined,
                  size: 20,
                  color: isScheduled
                      ? tokens.brandOnAccentContainer
                      : tokens.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      reminder.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyLarge?.copyWith(
                        color: isScheduled
                            ? tokens.textPrimary
                            : tokens.textMuted,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_formatDateTime(reminder.remindAt)} · ${reminder.status}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                        fontFeatures: _tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: Key('reminder_delete_${reminder.id}'),
                onPressed: isBusy ? null : onDelete,
                tooltip: 'Delete reminder',
                constraints: const BoxConstraints(
                  minWidth: 44,
                  minHeight: JarvisSpacing.minTouchTarget,
                ),
                icon: Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
          if (isScheduled) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton(
                key: Key('reminder_dismiss_${reminder.id}'),
                onPressed: isBusy ? null : onDismiss,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                ),
                child: const Text('Dismiss'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPermissionWarningBanner({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required VoidCallback onEnable,
  }) {
    return Container(
      key: const Key('reminder_permission_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.semanticWarningSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: tokens.semanticWarningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.notifications_off_outlined,
                size: 20,
                color: tokens.semanticWarning,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notifications are turned off',
                      style: textTheme.titleSmall?.copyWith(
                        color: tokens.semanticWarning,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Enable notification permission so scheduled reminders can alert you on this device.',
                      style: textTheme.bodySmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              key: const Key('reminder_permission_enable_button'),
              onPressed: onEnable,
              style: OutlinedButton.styleFrom(
                foregroundColor: tokens.semanticWarning,
                side: BorderSide(color: tokens.semanticWarningBorder),
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              ),
              child: const Text('Enable notifications'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLocalSyncBanner({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required int syncedCount,
    required int upcomingCount,
  }) {
    final hasFailures = syncedCount < upcomingCount;
    final reminderWord = syncedCount == 1 ? 'reminder' : 'reminders';
    final message = hasFailures
        ? 'Only $syncedCount of $upcomingCount upcoming reminders could be scheduled on this device.'
        : '$syncedCount scheduled $reminderWord synced to Android local alarms.';
    final foreground = hasFailures
        ? tokens.semanticWarning
        : tokens.semanticSuccess;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: hasFailures
            ? tokens.semanticWarningSurface
            : tokens.semanticSuccessSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(
          color: hasFailures
              ? tokens.semanticWarningBorder
              : tokens.semanticSuccessBorder,
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasFailures
                ? Icons.notifications_off_outlined
                : Icons.notifications_none_outlined,
            size: 20,
            color: foreground,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w500,
                fontFeatures: _tabularFigures,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required String message,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.semanticDangerSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.banner),
        border: Border.all(color: tokens.semanticDangerBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: tokens.semanticDanger),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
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
    );
  }

  Widget _buildEmptyCard({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: tokens.bgSurface,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 28, color: tokens.textMuted),
          const SizedBox(height: 10),
          Text(title, style: textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.buttonKey,
    required this.label,
    required this.selected,
    required this.tokens,
    required this.textTheme,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final bool selected;
  final JarvisTokens tokens;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: buttonKey,
      borderRadius: BorderRadius.circular(JarvisRadii.button),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? tokens.bgSurface : Colors.transparent,
          borderRadius: BorderRadius.circular(JarvisRadii.button),
          border: selected ? Border.all(color: tokens.borderStrong) : null,
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelLarge?.copyWith(
            color: selected ? tokens.textPrimary : tokens.textSecondary,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.buttonKey,
    required this.label,
    required this.selected,
    required this.tokens,
    required this.textTheme,
    required this.onTap,
    this.isDangerAccent = false,
  });

  final Key buttonKey;
  final String label;
  final bool selected;
  final bool isDangerAccent;
  final JarvisTokens tokens;
  final TextTheme textTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color backgroundColor;
    final Color borderColor;
    final Color textColor;

    if (selected && isDangerAccent) {
      backgroundColor = tokens.semanticDangerSurface;
      borderColor = tokens.semanticDanger;
      textColor = tokens.semanticDanger;
    } else if (selected) {
      backgroundColor = tokens.brandAccentContainer;
      borderColor = tokens.brandAccent;
      textColor = tokens.brandOnAccentContainer;
    } else if (isDangerAccent) {
      backgroundColor = tokens.semanticDangerSurface;
      borderColor = tokens.semanticDangerBorder;
      textColor = tokens.semanticDanger;
    } else {
      backgroundColor = tokens.bgSurface;
      borderColor = tokens.borderSubtle;
      textColor = tokens.textSecondary;
    }

    return InkWell(
      key: buttonKey,
      borderRadius: BorderRadius.circular(JarvisRadii.button),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(JarvisRadii.button),
          border: Border.all(color: borderColor),
        ),
        child: Text(
          label,
          style: textTheme.labelMedium?.copyWith(
            color: textColor,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _CreateTaskSheet extends StatefulWidget {
  const _CreateTaskSheet({required this.controller});

  final TasksController controller;

  @override
  State<_CreateTaskSheet> createState() => _CreateTaskSheetState();
}

class _CreateTaskSheetState extends State<_CreateTaskSheet> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _projectController = TextEditingController();
  String _selectedPriority = 'medium';
  DateTime? _selectedDueAt;
  String? _validationError;
  bool _submitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    _projectController.dispose();
    super.dispose();
  }

  Future<void> _pickDueDateTime() async {
    final now = DateTime.now();
    final firstDate = now.subtract(const Duration(days: 365));
    final lastDate = now.add(const Duration(days: 365 * 5));
    final rawInitialDate = _selectedDueAt ?? now;
    final initialDate = rawInitialDate.isBefore(firstDate)
        ? firstDate
        : (rawInitialDate.isAfter(lastDate) ? lastDate : rawInitialDate);

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (pickedDate == null || !mounted) {
      return;
    }

    final initialTime = TimeOfDay.fromDateTime(
      _selectedDueAt ?? now.add(const Duration(hours: 1)),
    );
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: initialTime,
    );
    if (pickedTime == null || !mounted) {
      return;
    }

    setState(() {
      _selectedDueAt = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
    });
  }

  Future<void> _submit() async {
    final trimmed = _titleController.text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _validationError = 'Title is required';
      });
      return;
    }
    setState(() {
      _submitting = true;
    });
    final created = await widget.controller.createTask(
      title: trimmed,
      priority: _selectedPriority,
      dueAt: _selectedDueAt?.toUtc(),
      projectTag: _projectController.text.trim(),
    );
    if (!mounted) {
      return;
    }
    if (created != null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _validationError =
            widget.controller.errorMessage ?? 'Unable to create task';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        JarvisSpacing.topBarHorizontal,
        20,
        JarvisSpacing.topBarHorizontal,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New Task', style: textTheme.titleMedium),
            const SizedBox(height: 14),
            TextField(
              key: const Key('create_task_title_field'),
              controller: _titleController,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: 'Title',
                hintText: 'What needs to be done?',
                errorText: _validationError,
              ),
              onChanged: (_) {
                if (_validationError != null) {
                  setState(() {
                    _validationError = null;
                  });
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('create_task_project_field'),
              controller: _projectController,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Project Tag',
                hintText: 'Optional (e.g. jarvis, ops)',
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Priority',
              style: textTheme.labelMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in const <String>[
                  'low',
                  'medium',
                  'high',
                  'urgent',
                ])
                  ChoiceChip(
                    label: Text(option.toUpperCase()),
                    selected: _selectedPriority == option,
                    onSelected: _submitting
                        ? null
                        : (_) {
                            setState(() {
                              _selectedPriority = option;
                            });
                          },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Due Date (Optional)',
              style: textTheme.labelMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('create_task_pick_due_button'),
                    onPressed: _submitting ? null : _pickDueDateTime,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      alignment: Alignment.centerLeft,
                    ),
                    icon: const Icon(Icons.event_outlined, size: 18),
                    label: Text(
                      _selectedDueAt == null
                          ? 'Select date & time'
                          : _formatLocalDateTime(_selectedDueAt!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_selectedDueAt != null) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: const Key('create_task_clear_due_button'),
                    tooltip: 'Clear due date',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: _submitting
                        ? null
                        : () {
                            setState(() {
                              _selectedDueAt = null;
                            });
                          },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              key: const Key('create_task_submit_button'),
              onPressed: _submitting ? null : _submit,
              child: Text(_submitting ? 'Creating...' : 'Create Task'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CreateReminderSheet extends StatefulWidget {
  const _CreateReminderSheet({
    required this.controller,
    required this.resolvePresetTime,
  });

  final TasksController controller;
  final DateTime Function(_ReminderTimePreset preset) resolvePresetTime;

  @override
  State<_CreateReminderSheet> createState() => _CreateReminderSheetState();
}

class _CreateReminderSheetState extends State<_CreateReminderSheet> {
  final TextEditingController _titleController = TextEditingController();
  _ReminderTimePreset _selectedPreset = _ReminderTimePreset.in1h;
  DateTime? _customRemindAt;
  String? _validationError;
  bool _submitting = false;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickCustomDateTime() async {
    final now = DateTime.now();
    final firstDate = now.subtract(const Duration(days: 1));
    final lastDate = now.add(const Duration(days: 365 * 5));
    final rawInitialDate = _customRemindAt ?? now;
    final initialDate = rawInitialDate.isBefore(firstDate)
        ? firstDate
        : (rawInitialDate.isAfter(lastDate) ? lastDate : rawInitialDate);

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (pickedDate == null || !mounted) {
      return;
    }

    final initialTime = TimeOfDay.fromDateTime(
      _customRemindAt ?? now.add(const Duration(hours: 1)),
    );
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: initialTime,
    );
    if (pickedTime == null || !mounted) {
      return;
    }

    setState(() {
      _customRemindAt = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
      _selectedPreset = _ReminderTimePreset.custom;
      if (_validationError == 'Please choose a custom date and time') {
        _validationError = null;
      }
    });
  }

  Future<void> _submit() async {
    final trimmed = _titleController.text.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _validationError = 'Title is required';
      });
      return;
    }
    if (_selectedPreset == _ReminderTimePreset.custom &&
        _customRemindAt == null) {
      setState(() {
        _validationError = 'Please choose a custom date and time';
      });
      return;
    }
    setState(() {
      _submitting = true;
    });
    final remindAt = _selectedPreset == _ReminderTimePreset.custom
        ? _customRemindAt!.toUtc()
        : widget.resolvePresetTime(_selectedPreset);
    final created = await widget.controller.createReminder(
      title: trimmed,
      remindAt: remindAt,
    );
    if (!mounted) {
      return;
    }
    if (created != null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _submitting = false;
        _validationError =
            widget.controller.errorMessage ?? 'Unable to create reminder';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        JarvisSpacing.topBarHorizontal,
        20,
        JarvisSpacing.topBarHorizontal,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New Reminder', style: textTheme.titleMedium),
            const SizedBox(height: 14),
            TextField(
              key: const Key('create_reminder_title_field'),
              controller: _titleController,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'Title',
                hintText: 'What should JARVIS remind you about?',
                errorText: _validationError,
              ),
              onChanged: (_) {
                if (_validationError != null) {
                  setState(() {
                    _validationError = null;
                  });
                }
              },
            ),
            const SizedBox(height: 14),
            Text(
              'Remind At',
              style: textTheme.labelMedium?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('In 15m'),
                  selected: _selectedPreset == _ReminderTimePreset.in15m,
                  onSelected: _submitting
                      ? null
                      : (_) {
                          setState(() {
                            _selectedPreset = _ReminderTimePreset.in15m;
                          });
                        },
                ),
                ChoiceChip(
                  label: const Text('In 1h'),
                  selected: _selectedPreset == _ReminderTimePreset.in1h,
                  onSelected: _submitting
                      ? null
                      : (_) {
                          setState(() {
                            _selectedPreset = _ReminderTimePreset.in1h;
                          });
                        },
                ),
                ChoiceChip(
                  label: const Text('Tomorrow 09:00'),
                  selected:
                      _selectedPreset == _ReminderTimePreset.tomorrowMorning,
                  onSelected: _submitting
                      ? null
                      : (_) {
                          setState(() {
                            _selectedPreset =
                                _ReminderTimePreset.tomorrowMorning;
                          });
                        },
                ),
                ChoiceChip(
                  key: const Key('create_reminder_custom_chip'),
                  label: Text(
                    _customRemindAt == null
                        ? 'Custom'
                        : 'Custom · ${_formatLocalDateTime(_customRemindAt!)}',
                  ),
                  selected: _selectedPreset == _ReminderTimePreset.custom,
                  onSelected: _submitting ? null : (_) => _pickCustomDateTime(),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              key: const Key('create_reminder_submit_button'),
              onPressed: _submitting ? null : _submit,
              child: Text(_submitting ? 'Scheduling...' : 'Create Reminder'),
            ),
          ],
        ),
      ),
    );
  }
}
