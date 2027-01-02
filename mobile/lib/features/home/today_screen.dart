import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/event_item.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/action_cards.dart';
import '../../shared/widgets/app_ui.dart';
import '../classes/class_labels.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../habits/habit_labels.dart';
import '../habits/habits_controller.dart';
import '../habits/habits_screen.dart';
import '../tasks/task_labels.dart';
import '../tasks/task_row.dart';
import '../tasks/tasks_controller.dart';
import '../weekly_summary/weekly_summary_controller.dart';
import '../workouts/workout_labels.dart';
import '../workouts/workouts_controller.dart';
import '../workouts/workouts_view.dart';
import 'home_controller.dart';
import 'home_failure_card.dart';

/// What the day holds: approvals, events and classes, the nearest tasks, to-dos,
/// the workout, habits.
class TodayScreen extends StatefulWidget {
  const TodayScreen({
    super.key,
    required this.controller,
    required this.tasksController,
    required this.habitsController,
    required this.classesController,
    required this.workoutsController,
    required this.onRefresh,
    required this.onAsk,
    required this.onSpeak,
    required this.onOpenFeatures,
    required this.onOpenSettings,
    required this.onOpenAiSettings,
    required this.onOpenCalendar,
    required this.onOpenEvent,
    required this.onOpenTask,
    required this.onOpenTodos,
    required this.onOpenHabits,
    required this.onOpenWeek,
    this.showsClassHint = true,
  });

  static const _nearestTasks = 3;
  static const _shownTodos = 4;

  final HomeController controller;
  final TasksController tasksController;
  final HabitsController habitsController;
  final ClassesController classesController;
  final WorkoutsController workoutsController;
  final Future<void> Function() onRefresh;
  final ValueChanged<String> onAsk;
  final VoidCallback onSpeak;
  final VoidCallback onOpenFeatures;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenCalendar;
  final ValueChanged<EventItem> onOpenEvent;
  final ValueChanged<TaskItem> onOpenTask;
  final VoidCallback onOpenTodos;
  final VoidCallback onOpenHabits;
  final VoidCallback onOpenWeek;

  /// Off when the schedule is hidden on the page with all features.
  final bool showsClassHint;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  late final AppLifecycleListener _lifecycle;
  DateTime _shownDay = dayOf(DateTime.now());

  HomeController get controller => widget.controller;
  TasksController get tasksController => widget.tasksController;
  HabitsController get habitsController => widget.habitsController;
  ClassesController get classesController => widget.classesController;
  WorkoutsController get workoutsController => widget.workoutsController;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshOnNewDay);
    _loadMissing();
  }

  @override
  void didUpdateWidget(covariant TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadMissing();
  }

  void _loadMissing() {
    if (!controller.hasLoaded && !controller.isLoading) {
      controller.load();
    }
    if (!habitsController.hasLoaded && !habitsController.isLoading) {
      habitsController.load();
    }
    if (!classesController.hasLoaded && !classesController.isLoading) {
      classesController.load();
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refreshOnNewDay() {
    final today = dayOf(DateTime.now());
    final isNewDay = today != _shownDay;
    // A class can be over by now.
    setState(() => _shownDay = today);
    if (isNewDay) {
      widget.onRefresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          controller,
          tasksController,
          habitsController,
          classesController,
          workoutsController,
        ]),
        builder: (context, _) => Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  _buildList(context),
                  // Rows fade out instead of being cut off at the field.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 28,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              context.jarvis.bgCanvas,
                              context.jarvis.bgCanvas.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _AskBox(onAsk: widget.onAsk, onSpeak: widget.onSpeak),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) => RefreshIndicator(
    onRefresh: widget.onRefresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        PageTitle(
          tr('Today', 'Hari ini'),
          subtitle: formatLongDay(DateTime.now()),
          actions: [
            IconButton(
              key: const Key('home_open_features'),
              tooltip: tr('All features', 'Semua fitur'),
              onPressed: widget.onOpenFeatures,
              icon: const Icon(LucideIcons.layoutGrid, size: 22),
            ),
            IconButton(
              key: const Key('home_open_settings'),
              tooltip: tr('Settings', 'Pengaturan'),
              onPressed: widget.onOpenSettings,
              icon: const Icon(LucideIcons.settings, size: 22),
            ),
          ],
        ),
        if (_brief() case final brief when brief.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: _Brief(brief),
          ),
        for (final card in _buildCards(context)) PageItem(child: card),
      ],
    ),
  );

  /// The day in a few words: what comes next, what is late or nearly due, and
  /// what is still open.
  List<({String lead, String text})> _brief() {
    if (!tasksController.hasLoaded || !habitsController.hasLoaded) {
      return const [];
    }
    final now = classesController.now;
    final today = habitsController.today;
    final next =
        scheduleOf(
              classesController.today,
              controller.todayEvents,
              classesController.classes,
            )
            .where(
              (entry) =>
                  (entry.lesson != null && !entry.lesson!.isOverAt(now)) ||
                  (entry.event != null &&
                      !entry.event!.allDay &&
                      entry.event!.start.isAfter(DateTime.now())),
            )
            .firstOrNull;
    final urgent = tasksController.nearestTasks.where(isDueSoon).length;
    final open = habitsController
        .dueOn(today)
        .where((habit) => !habit.isDoneOn(today))
        .length;
    final workout = workoutsController.openToday.firstOrNull;
    final brief = [
      if (next?.lesson case final lesson?)
        (lead: lesson.course, text: formatClassTime(lesson))
      else if (next?.event case final event?)
        (
          lead: event.summary,
          text: tr('at ', 'pukul ') + formatTime(event.start),
        ),
      if (urgent > 0)
        (
          lead: tr(urgent == 1 ? '1 task' : '$urgent tasks', '$urgent tugas'),
          text: tr('nearly due or late', 'mendesak'),
        ),
      if (workout != null)
        (lead: workout.name, text: tr('to train', 'untuk olahraga')),
      if (open > 0)
        (
          lead: tr(open == 1 ? '1 habit' : '$open habits', '$open kebiasaan'),
          text: tr('still open', 'belum ditandai'),
        ),
    ];
    return brief;
  }

  List<Widget> _buildCards(BuildContext context) {
    final calendar = controller.calendarEvents;
    final calendarFailure = controller.failureOf(HomePart.calendar);
    final tasksError = tasksController.errorMessage;
    final nearest = tasksController.nearestTasks;
    final todos = tasksController.todosOf('todo');
    final today = habitsController.today;
    final habits = habitsController.dueOn(today);
    final otherError =
        tasksError ??
        habitsController.errorMessage ??
        classesController.errorMessage;
    final isConnected =
        (calendar?.connected ?? false) || controller.todayEvents.isNotEmpty;
    final hasClasses = classesController.current.isNotEmpty;
    final workouts = workoutsController.openToday;
    final isEmpty =
        tasksController.hasLoaded &&
        habitsController.hasLoaded &&
        tasksError == null &&
        habitsController.errorMessage == null &&
        nearest.isEmpty &&
        todos.isEmpty &&
        habits.isEmpty &&
        workouts.isEmpty;
    return [
      if (controller.errorMessage != null)
        HomeErrorCard(controller: controller, onRetry: widget.onRefresh)
      else if (otherError != null)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('Something went wrong', 'Ada yang gagal'),
          subtitle: otherError,
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('home_retry'),
          onAction: widget.onRefresh,
        ),
      if (controller.smartSlotConfigured == false)
        NoticeCard(
          icon: LucideIcons.sparkles,
          hue: JarvisHue.blue,
          title: tr('Connect an AI model', 'Hubungkan model AI'),
          subtitle: tr(
            '$assistantName needs one to answer you',
            '$assistantName membutuhkannya untuk menjawab',
          ),
          action: tr('Set up', 'Atur'),
          actionKey: const Key('home_setup_ai'),
          onAction: widget.onOpenAiSettings,
        ),
      if (tasksController.showNotificationPermissionWarning ||
          habitsController.remindersAreBlocked ||
          classesController.remindersAreBlocked ||
          workoutsController.remindersAreBlocked)
        NoticeCard(
          icon: LucideIcons.bell,
          hue: JarvisHue.orange,
          title: tr('Reminders are off', 'Pengingat mati'),
          subtitle: tr(
            '$assistantName may not show notifications',
            '$assistantName belum boleh menampilkan notifikasi',
          ),
          action: tr('Turn on', 'Nyalakan'),
          actionKey: const Key('home_allow_reminders'),
          onAction: () async {
            await tasksController.requestNotificationPermission();
            await habitsController.allowReminders();
            await classesController.allowReminders();
            await workoutsController.allowReminders();
          },
        ),
      if (controller.pendingProposals.isNotEmpty) _buildApprovals(context),
      if (isConnected ||
          hasClasses ||
          (classesController.isKnown &&
              calendar != null &&
              calendarFailure == null))
        _buildSchedule(
          context,
          canAddClasses:
              widget.showsClassHint && !isConnected && !hasClasses,
        ),
      if (!isConnected &&
          calendarFailure != null &&
          calendarFailure != controller.errorMessage)
        HomeFailureCard(
          key: const Key('home_error_calendar'),
          part: HomePart.calendar,
          message: calendarFailure,
          hasData: false,
          isRetrying: controller.isRetrying(HomePart.calendar),
          onRetry: () => controller.retry(HomePart.calendar),
        ),
      if (isEmpty)
        AppCard(
          title: tr('Nothing to do yet', 'Belum ada yang perlu dikerjakan'),
          children: [
            EmptyText(
              tr(
                'Tell $assistantName below what you have to do, or add it in Plan '
                    'and Habits.',
                'Ceritakan ke $assistantName di bawah apa yang harus Anda kerjakan, '
                    'atau tambahkan di Rencana dan Kebiasaan.',
              ),
            ),
          ],
        ),
      if (nearest.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Nearest tasks', 'Tugas terdekat'),
          children: [
            for (final task in nearest.take(TodayScreen._nearestTasks))
              TaskRow(
                key: Key('home_task_${task.id}'),
                controller: tasksController,
                task: task,
                showsNote: false,
                onTap: () => widget.onOpenTask(task),
              ),
          ],
        ),
      if (todos.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('To-do', 'To-do'),
          trailing: _CardLink(
            key: const Key('home_open_todos'),
            label: tr('See all', 'Lihat semua'),
            onPressed: widget.onOpenTodos,
          ),
          children: [
            for (final todo in todos.take(TodayScreen._shownTodos))
              TodoRow(
                key: Key('home_todo_${todo.id}'),
                controller: tasksController,
                task: todo,
              ),
          ],
        ),
      if (workouts.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Workout', 'Olahraga'),
          children: [
            for (final workout in workouts)
              AppRow(
                key: Key('home_workout_${workout.id}'),
                minHeight: 60,
                leading: const IconBubble(
                  LucideIcons.dumbbell,
                  JarvisHue.violet,
                  size: 36,
                ),
                title: workout.name,
                subtitle: formatExerciseCount(workout.exercises.length),
                trailing: Icon(
                  LucideIcons.chevronRight,
                  size: 18,
                  color: context.jarvis.textSecondary,
                ),
                keepsTrailing: true,
                onTap: () =>
                    openWorkoutSession(context, workoutsController, workout),
              ),
          ],
        ),
      if (habits.isNotEmpty) _buildHabits(context, habits, today),
      if (isWeekReviewDay(today))
        AppCard(
          children: [
            ValueRow(
              key: const Key('home_week'),
              icon: LucideIcons.calendarCheck,
              label: tr('Look back at your week', 'Lihat minggu Anda'),
              onTap: widget.onOpenWeek,
            ),
          ],
        ),
    ];
  }

  Widget _buildApprovals(BuildContext context) {
    final proposals = controller.pendingProposals;
    final first = proposals.first;
    return NoticeCard(
      key: const Key('home_approvals'),
      icon: first.actionType.startsWith('delete')
          ? LucideIcons.trash2
          : LucideIcons.shieldCheck,
      hue: first.actionType.startsWith('delete')
          ? JarvisHue.red
          : JarvisHue.blue,
      title: proposals.length == 1
          ? first.displayTitle
          : tr(
              '${proposals.length} actions wait for you',
              '${proposals.length} tindakan menunggu Anda',
            ),
      subtitle: tr(
        '$assistantName asks for your permission',
        '$assistantName menunggu izin Anda',
      ),
      action: tr('Review', 'Tinjau'),
      actionKey: const Key('home_review'),
      onAction: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => _ApprovalsSheet(controller: controller),
      ),
    );
  }

  Widget _buildSchedule(BuildContext context, {required bool canAddClasses}) {
    final now = classesController.now;
    final schedule = scheduleOf(
      classesController.today,
      controller.todayEvents,
      classesController.classes,
    );
    return AppCard(
      isPlain: true,
      key: const Key('home_calendar_card'),
      title: tr('Schedule', 'Jadwal'),
      trailing: _CardLink(
        key: const Key('home_calendar_week'),
        label: tr('Calendar', 'Kalender'),
        onPressed: widget.onOpenCalendar,
      ),
      children: [
        if (canAddClasses)
          AppRow(
            key: const Key('home_add_classes'),
            leading: const IconBubble(
              LucideIcons.graduationCap,
              JarvisHue.blue,
              size: 36,
            ),
            title: tr('Enter your classes', 'Isi jadwal kelas'),
            subtitle: tr(
              'They show up here every week',
              'Kelas Anda muncul di sini setiap minggu',
            ),
            onTap: () => openClasses(context, classesController),
          )
        else if (schedule.isEmpty)
          EmptyText(tr('Nothing planned today', 'Tidak ada jadwal hari ini')),
        for (final (:event, :lesson) in schedule)
          if (lesson != null)
            ClassRow(
              key: Key('home_class_${lesson.id}'),
              item: lesson,
              isOver: lesson.isOverAt(now),
              onTap: () =>
                  openClassForm(context, classesController, item: lesson),
            )
          else if (event != null)
            AppRow(
              minHeight: 52,
              leading: const IconBubble(
                LucideIcons.calendarDays,
                JarvisHue.blue,
                size: 36,
              ),
              title: event.summary,
              subtitle: event.location?.trim(),
              trailing: MutedText(
                event.allDay
                    ? tr('All day', 'Seharian')
                    : formatTime(event.start),
              ),
              onTap: switch (event.own) {
                null => null,
                final own => () => widget.onOpenEvent(own),
              },
            ),
        if (controller.calendarEvents?.warningText case final warning?)
          EmptyText(warning),
      ],
    );
  }

  Widget _buildHabits(
    BuildContext context,
    List<HabitItem> habits,
    DateTime today,
  ) {
    final done = habits.where((habit) => habit.isDoneOn(today)).length;
    return AppCard(
      isPlain: true,
      title: tr('Habits', 'Kebiasaan'),
      trailing: _CardLink(
        key: const Key('home_open_habits'),
        label: formatDone(done, habits.length),
        isMuted: true,
        onPressed: widget.onOpenHabits,
      ),
      children: [
        LayoutBuilder(
          builder: (context, box) {
            // Few habits start at the left edge, like everything above them.
            final width = box.maxWidth / (habits.length <= 4 ? 4 : 4.4);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final habit in habits)
                    SizedBox(
                      width: width,
                      child: _HabitButton(
                        key: Key('home_habit_${habit.id}'),
                        habit: habit,
                        isDone: habit.isDoneOn(today),
                        onTap: () => toggleHabitDay(
                          context,
                          habitsController,
                          habit,
                          today,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// The day as one sentence, in which the things themselves stand out.
class _Brief extends StatelessWidget {
  const _Brief(this.parts);

  final List<({String lead, String text})> parts;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Text.rich(
      key: const Key('home_brief'),
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
      TextSpan(
        children: [
          for (final (index, part) in parts.indexed) ...[
            TextSpan(
              text: part.lead,
              style: TextStyle(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(
              text: ' ${part.text}${index == parts.length - 1 ? '.' : ', '}',
            ),
          ],
        ],
      ),
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        color: tokens.textSecondary,
        fontWeight: FontWeight.w400,
        height: 1.4,
      ),
    );
  }
}

class _CardLink extends StatelessWidget {
  const _CardLink({
    super.key,
    required this.label,
    required this.onPressed,
    this.isMuted = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool isMuted;

  @override
  Widget build(BuildContext context) {
    final color = isMuted ? context.jarvis.textSecondary : null;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        padding: const EdgeInsets.only(left: 12),
        textStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontWeight: isMuted ? FontWeight.w400 : FontWeight.w500,
        ),
      ),
      child: Text(label),
    );
  }
}

class _AskBox extends StatefulWidget {
  const _AskBox({required this.onAsk, required this.onSpeak});

  final ValueChanged<String> onAsk;
  final VoidCallback onSpeak;

  @override
  State<_AskBox> createState() => _AskBoxState();
}

class _AskBoxState extends State<_AskBox> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isNotEmpty) {
      _text.clear();
      FocusManager.instance.primaryFocus?.unfocus();
      widget.onAsk(text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Material(
      color: tokens.bgSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 2, 2),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('home_quick_chat_field'),
                controller: _text,
                textInputAction: TextInputAction.send,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => _send(),
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: tr(
                    'Ask or tell $assistantName',
                    'Tanya atau suruh $assistantName',
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            ListenableBuilder(
              listenable: _text,
              builder: (context, _) {
                final hasText = _text.text.trim().isNotEmpty;
                return IconButton(
                  key: Key(hasText ? 'home_quick_chat_send' : 'home_speak'),
                  tooltip: hasText
                      ? tr('Send', 'Kirim')
                      : tr('Speak', 'Bicara'),
                  onPressed: hasText ? _send : widget.onSpeak,
                  icon: CircleAvatar(
                    radius: 20,
                    backgroundColor: hasText
                        ? tokens.brandAccent
                        : tokens.brandAccentContainer,
                    child: Icon(
                      hasText ? LucideIcons.arrowUp : LucideIcons.mic,
                      size: 20,
                      color: hasText
                          ? tokens.brandOnAccent
                          : tokens.brandOnAccentContainer,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _HabitButton extends StatelessWidget {
  const _HabitButton({
    super.key,
    required this.habit,
    required this.isDone,
    required this.onTap,
  });

  final HabitItem habit;
  final bool isDone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final icon = habitIconOf(habit.icon);
    final tokens = context.jarvis;
    return Semantics(
      label: habit.name,
      button: true,
      checked: isDone,
      excludeSemantics: true,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Column(
            children: [
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDone ? tokens.brandAccent : tokens.bgSurface,
                  border: Border.all(
                    color: isDone ? tokens.brandAccent : tokens.borderSubtle,
                  ),
                ),
                child: Icon(
                  isDone ? LucideIcons.check : icon.icon,
                  size: 24,
                  color: isDone
                      ? tokens.brandOnAccent
                      : icon.hue.foreground(context),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                habit.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The actions that wait for permission. Closes itself after the last one.
class _ApprovalsSheet extends StatefulWidget {
  const _ApprovalsSheet({required this.controller});

  final HomeController controller;

  @override
  State<_ApprovalsSheet> createState() => _ApprovalsSheetState();
}

class _ApprovalsSheetState extends State<_ApprovalsSheet> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_closeWhenEmpty);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeWhenEmpty);
    super.dispose();
  }

  void _closeWhenEmpty() {
    if (mounted &&
        widget.controller.pendingProposals.isEmpty &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text(
            tr('Waiting for permission', 'Menunggu izin'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (controller.errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              controller.errorMessage!,
              style: TextStyle(color: context.jarvis.semanticDanger),
            ),
          ],
          for (final proposal in controller.pendingProposals) ...[
            const SizedBox(height: JarvisSpacing.sectionGap),
            ApprovalActionCard(
              proposalId: proposal.id,
              actionType: proposal.actionType,
              title: proposal.displayTitle,
              payload: proposal.payload,
              status: proposal.status,
              timestampLabel: formatTime(proposal.createdAt),
              isBusy: controller.busyProposalIds.contains(proposal.id),
              onApprove: () => controller.approveProposal(proposal.id),
              onEditApprove: (payload) => controller.approveProposal(
                proposal.id,
                payloadOverride: payload,
              ),
              onReject: () => controller.rejectProposal(proposal.id),
              newFinance: controller.newFinanceController,
            ),
          ],
        ],
      ),
    );
  }
}
