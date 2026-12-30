import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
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
    required this.onOpenSettings,
    required this.onOpenAiSettings,
    required this.onOpenCalendar,
    required this.onOpenTask,
    required this.onOpenTodos,
    required this.onOpenHabits,
    required this.onOpenWeek,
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
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenAiSettings;
  final VoidCallback onOpenCalendar;
  final ValueChanged<TaskItem> onOpenTask;
  final VoidCallback onOpenTodos;
  final VoidCallback onOpenHabits;
  final VoidCallback onOpenWeek;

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
    final tokens = context.jarvis;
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
        builder: (context, _) => RefreshIndicator(
          onRefresh: widget.onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              PageTitle(
                tr('Today', 'Hari ini'),
                subtitle: formatLongDay(DateTime.now()),
                actions: [
                  IconButton(
                    key: const Key('home_open_settings'),
                    tooltip: tr('Settings', 'Pengaturan'),
                    onPressed: widget.onOpenSettings,
                    icon: CircleAvatar(
                      radius: 19,
                      backgroundColor: tokens.brandAccentContainer,
                      child: Icon(
                        LucideIcons.user,
                        size: 20,
                        color: tokens.brandOnAccentContainer,
                      ),
                    ),
                  ),
                ],
              ),
              for (final card in [
                _AskBox(onAsk: widget.onAsk, onSpeak: widget.onSpeak),
                ..._buildCards(context),
              ])
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: card,
                ),
            ],
          ),
        ),
      ),
    );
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
    final isConnected = calendar?.connected ?? false;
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
            'JARVIS needs one to answer you',
            'JARVIS membutuhkannya untuk menjawab',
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
            'JARVIS may not show notifications',
            'JARVIS belum boleh menampilkan notifikasi',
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
        _buildSchedule(context, canAddClasses: !isConnected && !hasClasses),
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
                'Tell JARVIS above what you have to do, or add it in Tasks '
                    'and Habits.',
                'Ceritakan ke JARVIS di atas apa yang harus Anda kerjakan, '
                    'atau tambahkan di Tugas dan Kebiasaan.',
              ),
            ),
          ],
        ),
      if (nearest.isNotEmpty)
        AppCard(
          title: tr('Nearest tasks', 'Tugas terdekat'),
          dividerIndent: 41,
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
          title: tr('To-do', 'To-do'),
          trailing: _CardLink(
            key: const Key('home_open_todos'),
            label: tr('See all', 'Lihat semua'),
            onPressed: widget.onOpenTodos,
          ),
          dividerIndent: 41,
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
          title: tr('Workout', 'Olahraga'),
          dividerIndent: 50,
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
      subtitle: tr('JARVIS asks for your permission', 'JARVIS menunggu izin Anda'),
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
      key: const Key('home_calendar_card'),
      title: tr('Schedule', 'Jadwal'),
      trailing: _CardLink(
        key: const Key('home_calendar_week'),
        label: tr('Week', 'Minggu ini'),
        onPressed: widget.onOpenCalendar,
      ),
      dividerIndent: 50,
      children: [
        if (canAddClasses)
          AppRow(
            key: const Key('home_add_classes'),
            leading: const IconBubble(
              LucideIcons.graduationCap,
              JarvisHue.blue,
              size: 36,
            ),
            title: tr('Enter your classes', 'Isi jadwal kuliah'),
            subtitle: tr(
              'They show up here every week',
              'Kuliah Anda muncul di sini setiap minggu',
            ),
            onTap: () => openClasses(context, classesController),
          )
        else if (schedule.isEmpty)
          EmptyText(
            controller.calendarEvents?.connected ?? false
                ? tr('No events today', 'Tidak ada acara hari ini')
                : tr('No classes today', 'Tidak ada kuliah hari ini'),
          ),
        for (final (:event, :lesson) in schedule)
          if (lesson != null)
            ClassRow(
              key: Key('home_class_${lesson.id}'),
              item: lesson,
              isOver: lesson.isOverAt(now),
              onTap: () => openClassForm(
                context,
                classesController,
                item: lesson,
              ),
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
            ),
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
            final width = habits.length <= 4
                ? box.maxWidth / habits.length
                : box.maxWidth / 4.4;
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
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 2, 2),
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
                  hintText: tr('Ask or tell JARVIS', 'Tanya atau suruh JARVIS'),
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
    return Semantics(
      label: habit.name,
      button: true,
      checked: isDone,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Column(
            children: [
              SizedBox(
                width: 56,
                height: 50,
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    IconBubble(icon.icon, icon.hue, size: 44),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: context.jarvis.bgSurface,
                        ),
                        child: CircleMark(
                          isDone ? CircleFill.full : CircleFill.empty,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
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
            ),
          ],
        ],
      ),
    );
  }
}
