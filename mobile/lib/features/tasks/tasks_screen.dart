import 'package:flutter/material.dart';

import '../../core/models/domain_models.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import 'confirm_delete_dialog.dart';
import 'reminder_form_sheet.dart';
import 'task_filter_sheet.dart';
import 'task_form_sheet.dart';
import 'tasks_controller.dart';
import 'tasks_format.dart';

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key, required this.controller});

  final TasksController controller;

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> with WidgetsBindingObserver {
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

  String _formatTaskSubtitle(TaskItem task) {
    final parts = <String>[];
    final parentId = task.parentTaskId;
    if (parentId != null) {
      parts.add(widget.controller.taskById(parentId)?.title ?? 'Subtask');
    }
    final tag = task.projectTag?.trim();
    if (tag != null && tag.isNotEmpty) {
      parts.add(tag);
    }
    if (task.isDone) {
      parts.add('Completed');
    } else if (task.status == 'archived') {
      parts.add('Archived');
    } else {
      if (task.status == 'in_progress') {
        parts.add('In progress');
      }
      if (task.dueAt != null) {
        parts.add(formatRelativeDateTime(task.dueAt!));
      } else if (task.status != 'in_progress') {
        parts.add(task.status.replaceAll('_', ' '));
      }
    }
    return parts.join(' · ');
  }

  Future<void> _openCreateModal() {
    final controller = widget.controller;
    return showTasksSheet(
      context,
      controller.segment == TasksTabSegment.tasks
          ? TaskFormSheet(controller: controller)
          : ReminderFormSheet(controller: controller),
    );
  }

  Future<void> _deleteTask(TaskItem task) async {
    if (await confirmDelete(context, kind: 'task', name: task.title)) {
      await widget.controller.deleteTask(task.id);
    }
  }

  Future<void> _deleteReminder(ReminderItem reminder) async {
    if (await confirmDelete(context, kind: 'reminder', name: reminder.title)) {
      await widget.controller.deleteReminder(reminder.id);
    }
  }

  /// Completes or skips a reminder and, when it repeats, says when it is next.
  Future<void> _closeOccurrence(
    Future<ReminderItem?> Function() send,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final updated = await send();
    if (!mounted ||
        updated == null ||
        updated.status != 'scheduled' ||
        !updated.isRepeating) {
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$done. Next: ${formatRelativeDateTime(updated.nextTime)}',
        ),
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
                    tasksCount: controller.unarchivedCount,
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
                    if (controller.activePropertyFilterCount > 0)
                      _buildActiveFilterNote(tokens, textTheme, controller),
                    const SizedBox(height: 14),
                    _buildTasksContent(
                      tokens: tokens,
                      textTheme: textTheme,
                      controller: controller,
                    ),
                    if (controller.taskTotal > controller.tasks.length)
                      _buildTruncatedNote(
                        const Key('tasks_truncated_note'),
                        'Showing ${controller.tasks.length} of '
                        '${controller.taskTotal} tasks.',
                      ),
                  ] else ...[
                    const SizedBox(height: 14),
                    _buildRemindersContent(
                      tokens: tokens,
                      textTheme: textTheme,
                      controller: controller,
                    ),
                    if (controller.reminderTotal > reminders.length)
                      _buildTruncatedNote(
                        const Key('reminders_truncated_note'),
                        'Showing ${reminders.length} of '
                        '${controller.reminderTotal} reminders.',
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
    final controller = widget.controller;
    final activeCount = controller.activePropertyFilterCount;
    final pills = <(TaskFilter, String, String)>[
      (TaskFilter.all, 'all', 'All'),
      (TaskFilter.todo, 'todo', 'Todo'),
      (TaskFilter.inProgress, 'in_progress', 'In progress'),
      (TaskFilter.overdue, 'overdue', 'Overdue ($overdueCount)'),
      (TaskFilter.done, 'done', 'Done'),
      if (controller.hasArchivedTasks)
        (TaskFilter.archived, 'archived', 'Archived'),
    ];

    // Wraps instead of scrolling, so that no filter is hidden off screen.
    return Wrap(
      spacing: 6,
      children: [
        for (final (filter, key, label) in pills)
          _FilterPill(
            buttonKey: Key('tasks_filter_$key'),
            label: label,
            selected: selected == filter,
            isDangerAccent: filter == TaskFilter.overdue && overdueCount > 0,
            tokens: tokens,
            textTheme: textTheme,
            onTap: () => controller.setTaskFilter(filter),
          ),
        _FilterPill(
          buttonKey: const Key('tasks_filter_more'),
          label: activeCount == 0 ? 'Filter' : 'Filter ($activeCount)',
          icon: activeCount == 0 ? Icons.tune : Icons.filter_alt,
          selected: activeCount > 0,
          tokens: tokens,
          textTheme: textTheme,
          onTap: () =>
              showTasksSheet(context, TaskFilterSheet(controller: controller)),
        ),
      ],
    );
  }

  Widget _buildActiveFilterNote(
    JarvisTokens tokens,
    TextTheme textTheme,
    TasksController controller,
  ) {
    final priority = controller.priorityFilter;
    final project = controller.projectFilter;
    final parts = <String>[
      if (priority != null) 'priority ${priority.toUpperCase()}',
      if (project != null) 'project $project',
    ];
    final isStale =
        project != null && !controller.projectTags.contains(project);

    return Row(
      key: const Key('tasks_active_filter_note'),
      children: [
        Expanded(
          child: Text(
            isStale
                ? 'No task uses project $project anymore.'
                : 'Filtered by ${parts.join(', ')}',
            style: textTheme.bodySmall?.copyWith(
              color: isStale ? tokens.semanticWarning : tokens.textSecondary,
            ),
          ),
        ),
        TextButton(
          key: const Key('tasks_filter_reset'),
          onPressed: () => controller.setPropertyFilters(),
          child: const Text('Clear'),
        ),
      ],
    );
  }

  Widget _buildTruncatedNote(Key key, String message) {
    return Padding(
      padding: const EdgeInsets.only(top: JarvisSpacing.sectionGap),
      child: Text(
        message,
        key: key,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }

  Widget _buildTasksContent({
    required JarvisTokens tokens,
    required TextTheme textTheme,
    required TasksController controller,
  }) {
    final visible = controller.filteredTasks;
    final isUnfiltered =
        controller.taskFilter == TaskFilter.all &&
        controller.activePropertyFilterCount == 0;
    if (visible.isEmpty) {
      return _buildEmptyCard(
        tokens: tokens,
        textTheme: textTheme,
        icon: Icons.check_circle_outline,
        title: isUnfiltered ? 'No tasks yet' : 'No matching tasks',
        subtitle: isUnfiltered
            ? 'Tap + New to add a task or create one in Chat.'
            : 'Try another filter or add a new task.',
      );
    }

    if (controller.taskFilter == TaskFilter.all) {
      final overdueTasks = visible.where(isTaskOverdue).toList(growable: false);
      final activeUpcoming = visible
          .where((task) => !isTaskOverdue(task))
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
              onDelete: () => _deleteTask(tasks[i]),
              onOpen: () => showTasksSheet(
                context,
                TaskFormSheet(controller: controller, task: tasks[i]),
              ),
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
    required VoidCallback onOpen,
  }) {
    final isDone = task.isDone;
    final isOverdue = isTaskOverdue(task);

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
                      ? Icon(Icons.check, size: 16, color: tokens.brandOnAccent)
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              button: true,
              hint: 'Opens the task editor',
              child: InkWell(
                key: Key('tasks_row_${task.id}'),
                borderRadius: BorderRadius.circular(JarvisRadii.button),
                onTap: onOpen,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: JarvisSpacing.minTouchTarget,
                  ),
                  child: Row(
                    children: [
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
                                color: isDone
                                    ? tokens.textMuted
                                    : tokens.textPrimary,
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
                      _buildPriorityTag(
                        tokens: tokens,
                        textTheme: textTheme,
                        task: task,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: Key('tasks_delete_${task.id}'),
            onPressed: isBusy ? null : onDelete,
            tooltip: 'Delete task',
            constraints: const BoxConstraints(
              minWidth: JarvisSpacing.minTouchTarget,
              minHeight: JarvisSpacing.minTouchTarget,
            ),
            icon: Icon(Icons.delete_outline, size: 18, color: tokens.textMuted),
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
    return Text(label, style: textTheme.labelSmall?.copyWith(color: color));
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
            onDismiss: () => _closeOccurrence(
              () => controller.dismissReminder(reminders[i]),
              'Skipped',
            ),
            onComplete: () => _closeOccurrence(
              () => controller.completeReminder(reminders[i]),
              'Completed',
            ),
            onDelete: () => _deleteReminder(reminders[i]),
            onOpen: () => showTasksSheet(
              context,
              ReminderFormSheet(controller: controller, reminder: reminders[i]),
            ),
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
    required VoidCallback onComplete,
    required VoidCallback onDelete,
    required VoidCallback onOpen,
  }) {
    final isScheduled = reminder.status == 'scheduled';
    final isRepeating = isScheduled && reminder.isRepeating;
    final isMissed = reminder.isMissed;
    final actions = <(String, String, VoidCallback)>[
      if (!isRepeating) ...[
        ('reminder_complete', 'Complete', onComplete),
        ('reminder_dismiss', 'Dismiss', onDismiss),
      ] else if (isMissed)
        ('reminder_complete', 'Complete', onComplete)
      else
        ('reminder_skip', 'Skip next', onDismiss),
    ];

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
              Expanded(
                child: Semantics(
                  button: true,
                  hint: 'Opens the reminder editor',
                  child: InkWell(
                    key: Key('reminder_row_${reminder.id}'),
                    borderRadius: BorderRadius.circular(JarvisRadii.button),
                    onTap: onOpen,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: JarvisSpacing.minTouchTarget,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: isScheduled
                                  ? tokens.brandAccentContainer
                                  : tokens.bgSurfaceRaised,
                              borderRadius: BorderRadius.circular(
                                JarvisRadii.button,
                              ),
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
                                  '${formatRelativeDateTime(reminder.nextTime)} · '
                                  '${isRepeating ? formatRepeat(reminder.recurrenceRule!) : reminder.status}',
                                  maxLines: isRepeating ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: tokens.textSecondary,
                                    fontFeatures: _tabularFigures,
                                  ),
                                ),
                                if (isMissed)
                                  Text(
                                    'Due since ${formatRelativeDateTime(reminder.remindAt)}',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: tokens.semanticWarning,
                                      fontFeatures: _tabularFigures,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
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
            Wrap(
              alignment: WrapAlignment.end,
              spacing: JarvisSpacing.buttonGap,
              children: [
                for (final (key, label, onPressed) in actions)
                  OutlinedButton(
                    key: Key('${key}_${reminder.id}'),
                    onPressed: isBusy ? null : onPressed,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                    ),
                    child: Text(label),
                  ),
              ],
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
    this.icon,
  });

  final Key buttonKey;
  final String label;
  final bool selected;
  final bool isDangerAccent;
  final IconData? icon;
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

    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(JarvisRadii.button),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: JarvisSpacing.minTouchTarget,
            minHeight: JarvisSpacing.minTouchTarget,
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Container(
              constraints: const BoxConstraints(minHeight: 36),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(JarvisRadii.button),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: textColor),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(
                        color: textColor,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
