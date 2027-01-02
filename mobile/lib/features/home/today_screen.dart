import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/event_item.dart';
import '../../core/models/habit_item.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../shared/widgets/action_cards.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/leaving_card.dart';
import '../classes/class_labels.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../habits/habit_labels.dart';
import '../habits/habits_controller.dart';
import '../habits/habits_screen.dart';
import '../finance/finance_ui.dart';
import '../tasks/task_labels.dart';
import '../tasks/task_row.dart';
import '../tasks/tasks_controller.dart';
import '../weekly_summary/weekly_summary_controller.dart';
import '../../core/models/workout_models.dart';
import '../workouts/workout_labels.dart';
import '../workouts/workouts_controller.dart';
import '../workouts/workouts_view.dart';
import 'home_controller.dart';
import 'home_failure_card.dart';
import 'today_line.dart';
import 'today_sections.dart';
import 'today_tiles.dart';
import 'today_widgets.dart';

/// What the day holds: how far it is, what needs an answer, and the sections
/// that the user arranged: schedule, tasks, to-dos, workout, habits, spending.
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
    this.arrangement = const TodayArrangement(),
    this.onOpenMoney,
    this.onOpenPageSettings,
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

  final TodayArrangement arrangement;
  final VoidCallback? onOpenMoney;

  /// A long press on the title.
  final VoidCallback? onOpenPageSettings;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  late final AppLifecycleListener _lifecycle;
  DateTime _shownDay = dayOf(DateTime.now());

  /// Cards arrive only with the first things that the page shows.
  bool _hasArrived = false;

  /// Rings at the next full minute, for the layouts that tell the time.
  Timer? _minute;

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
    _followClock();
  }

  @override
  void didUpdateWidget(covariant TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadMissing();
    _followClock();
  }

  void _followClock() {
    _minute?.cancel();
    if (widget.arrangement.layout == TodayLayout.list) {
      return;
    }
    _minute = Timer(Duration(seconds: 60 - classesController.now.second), () {
      setState(() {});
      _followClock();
    });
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
    _minute?.cancel();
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

  Widget _buildList(BuildContext context) {
    final isArriving = !_hasArrived;
    if (isArriving &&
        controller.hasLoaded &&
        tasksController.hasLoaded &&
        habitsController.hasLoaded) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _hasArrived = true);
    }
    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          GestureDetector(
            key: const Key('home_title'),
            behavior: HitTestBehavior.opaque,
            onLongPress: widget.onOpenPageSettings,
            child: PageTitle(
              tr('Home', 'Beranda'),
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
          ),
          // One child, so that a card keeps its state when others come and go.
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _buildCards(context, isArriving: isArriving),
          ),
        ],
      ),
    );
  }

  /// The class that is on or comes next, or the event that comes next.
  ScheduleEntry? _nextEntry() {
    final now = classesController.now;
    return scheduleOf(
          classesController.today,
          controller.todayEvents,
          classesController.classes,
        )
        .where(
          (entry) =>
              (entry.lesson != null && !entry.lesson!.isOverAt(now)) ||
              (entry.event != null &&
                  !entry.event!.allDay &&
                  entry.event!.start.isAfter(now)),
        )
        .firstOrNull;
  }

  /// The next class or event of today, or else the workout.
  String? _nextUp() {
    final next = _nextEntry();
    if (next?.lesson case final lesson?) {
      return '${lesson.course}, ${formatClassTime(lesson)}';
    }
    if (next?.event case final event?) {
      return '${event.summary}, ${formatTime(event.start)}';
    }
    return workoutsController.openToday.firstOrNull?.name;
  }

  Widget? _buildRing({required bool isArriving}) {
    if (!tasksController.hasLoaded || !habitsController.hasLoaded) {
      return null;
    }
    final today = habitsController.today;
    final habits = habitsController.dueOn(today);
    final tasks = tasksController.dueToday;
    final total = tasks.total + habits.length;
    if (total == 0) {
      return null;
    }
    final done =
        tasks.done + habits.where((habit) => habit.isDoneOn(today)).length;
    final next = _nextUp();
    return DayRing(
      key: const Key('home_ring'),
      done: done,
      total: total,
      next: next != null
          ? tr('Next: $next', 'Berikutnya $next')
          : done == total
          ? tr('All done', 'Semua selesai')
          : null,
      fillsFromZero: isArriving,
    );
  }

  /// The last seven days, if anything was spent in them.
  Widget? _buildSpending({required bool isArriving}) {
    final spending = controller.weekSpending;
    if (spending == null) {
      return null;
    }
    final now = DateTime.now();
    final days = [
      for (var back = 6; back >= 0; back--)
        () {
          final day = DateTime(now.year, now.month, now.day - back);
          final name = day.toIso8601String().substring(0, 10);
          return (day: day, amount: spending.byDay[name] ?? 0);
        }(),
    ];
    if (days.every((item) => item.amount <= 0)) {
      return null;
    }
    return SpendingSection(
      key: const Key('home_spending'),
      days: days,
      currency: spending.currency,
      fillsFromZero: isArriving,
      onTap: widget.onOpenMoney,
    );
  }

  List<Widget> _buildCards(BuildContext context, {required bool isArriving}) {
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
    final arrangement = widget.arrangement;
    final isEmpty =
        tasksController.hasLoaded &&
        habitsController.hasLoaded &&
        tasksError == null &&
        habitsController.errorMessage == null &&
        nearest.isEmpty &&
        todos.isEmpty &&
        habits.isEmpty &&
        workouts.isEmpty;
    Widget arrive(int index, Widget child) =>
        Arrive(index: index, plays: isArriving, child: child);

    Widget? scheduleFailure() =>
        !isConnected &&
            calendarFailure != null &&
            calendarFailure != controller.errorMessage
        ? HomeFailureCard(
            key: const Key('home_error_calendar'),
            part: HomePart.calendar,
            message: calendarFailure,
            hasData: false,
            isRetrying: controller.isRetrying(HomePart.calendar),
            onRetry: () => controller.retry(HomePart.calendar),
          )
        : null;

    /// A section that has nothing to show is null.
    Widget? section(TodaySection section, int index) {
      Widget? card(Widget? child) =>
          child == null ? null : arrive(index, PageItem(child: child));
      switch (section) {
        case TodaySection.schedule:
          final showsCard =
              isConnected ||
              hasClasses ||
              (classesController.isKnown &&
                  calendar != null &&
                  calendarFailure == null);
          final failure = scheduleFailure();
          if (!showsCard && failure == null) {
            return null;
          }
          return arrive(
            index,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (showsCard)
                  PageItem(
                    child: _buildSchedule(
                      context,
                      canAddClasses:
                          widget.showsClassHint && !isConnected && !hasClasses,
                    ),
                  ),
                if (failure != null) PageItem(child: failure),
              ],
            ),
          );
        case TodaySection.tasks:
          return LeavingCard(
            frame: (lines) => arrive(
              index,
              PageItem(
                child: AppCard(
                  isPlain: true,
                  title: tr('Nearest tasks', 'Tugas terdekat'),
                  children: [lines],
                ),
              ),
            ),
            finished: (id) {
              final task = tasksController.taskById(id);
              return task == null || !task.isDone ? null : _taskRow(task);
            },
            lines: [
              for (final task in nearest.take(TodayScreen._nearestTasks))
                (id: task.id, child: _taskRow(task)),
            ],
          );
        case TodaySection.todos:
          return LeavingCard(
            frame: (lines) => arrive(
              index,
              PageItem(
                child: AppCard(
                  isPlain: true,
                  title: tr('To-do', 'To-do'),
                  trailing: _CardLink(
                    key: const Key('home_open_todos'),
                    label: tr('See all', 'Lihat semua'),
                    onPressed: widget.onOpenTodos,
                  ),
                  children: [lines],
                ),
              ),
            ),
            finished: _finishedTodo,
            lines: _todoLines(todos.take(TodayScreen._shownTodos)),
          );
        case TodaySection.workout:
          return card(
            workouts.isEmpty
                ? null
                : AppCard(
                    isPlain: true,
                    title: tr('Workout', 'Olahraga'),
                    children: [
                      for (final workout in workouts) _workoutRow(workout),
                    ],
                  ),
          );
        case TodaySection.habits:
          return card(
            habits.isEmpty ? null : _buildHabits(context, habits, today),
          );
        case TodaySection.spending:
          return card(_buildSpending(isArriving: isArriving));
        case TodaySection.week:
          return card(
            !isWeekReviewDay(today)
                ? null
                : AppCard(children: [_weekRow()]),
          );
      }
    }

    Widget keyed(Object key, Widget child) =>
        KeyedSubtree(key: ValueKey(key), child: child);
    final ring = _buildRing(isArriving: isArriving);
    final notices = <Widget>[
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
    ];
    return [
      if (ring != null) keyed('ring', ring),
      // What needs an answer stays on top, whatever the order.
      for (final notice in notices)
        keyed(
          notice.key ?? (notice is NoticeCard ? notice.icon : notice.runtimeType),
          PageItem(child: notice),
        ),
      if (isEmpty)
        keyed(
          'empty',
          PageItem(
            child: AppCard(
              title: tr('Nothing to do yet', 'Belum ada yang perlu dikerjakan'),
              children: [
                EmptyText(
                  tr(
                    'Tell $assistantName below what you have to do, or add it in '
                        'Plan and Habits.',
                    'Ceritakan ke $assistantName di bawah apa yang harus Anda '
                        'kerjakan, atau tambahkan di Rencana dan Kebiasaan.',
                  ),
                ),
              ],
            ),
          ),
        ),
      ...switch (arrangement.layout) {
        TodayLayout.list => [
          for (final (index, item) in arrangement.order.indexed)
            if (!arrangement.hidden.contains(item))
              if (section(item, index) case final child?) keyed(item, child),
        ],
        TodayLayout.tiles => _buildTiles(
          context,
          isArriving: isArriving,
          scheduleFailure: scheduleFailure(),
        ),
        TodayLayout.line => _buildLine(
          context,
          scheduleFailure: scheduleFailure(),
        ),
      },
      if (arrangement.order.every(arrangement.hidden.contains))
        keyed(
          'all_hidden',
          PageItem(
            child: EmptyText(
              tr(
                'All sections are hidden. Turn them on in Home page.',
                'Semua bagian disembunyikan. Nyalakan lagi di Tampilan '
                    'beranda.',
              ),
            ),
          ),
        ),
    ];
  }

  Widget _taskRow(TaskItem task) => TaskRow(
    key: Key('home_task_${task.id}'),
    controller: tasksController,
    task: task,
    showsNote: false,
    onTap: () => widget.onOpenTask(task),
  );

  Widget _todoRow(TaskItem todo) => TodoRow(
    key: Key('home_todo_${todo.id}'),
    controller: tasksController,
    task: todo,
  );

  List<({String id, Widget child})> _todoLines(Iterable<TaskItem> todos) => [
    for (final todo in todos) (id: todo.id, child: _todoRow(todo)),
  ];

  Widget? _finishedTodo(String id) {
    final todo = tasksController.taskById(id);
    return todo == null || !todo.isDone ? null : _todoRow(todo);
  }

  Widget _workoutRow(Workout workout) => AppRow(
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
    onTap: () => openWorkoutSession(context, workoutsController, workout),
  );

  Widget _weekRow() => ValueRow(
    key: const Key('home_week'),
    icon: LucideIcons.calendarCheck,
    label: tr('Look back at your week', 'Lihat minggu Anda'),
    onTap: widget.onOpenWeek,
  );

  Widget _habitButton(HabitItem habit, {bool isCompact = false}) {
    final today = habitsController.today;
    return _HabitButton(
      key: Key('home_habit_${habit.id}'),
      habit: habit,
      isDone: habit.isDoneOn(today),
      isCompact: isCompact,
      onTap: () => toggleHabitDay(context, habitsController, habit, today),
    );
  }

  List<Widget> _buildTiles(
    BuildContext context, {
    required bool isArriving,
    required Widget? scheduleFailure,
  }) {
    final tiles = <TileSpec>[];
    void add(Object key, Widget? child, {bool isHalf = false}) {
      if (child != null) {
        tiles.add((key: key, isHalf: isHalf, child: child));
      }
    }

    for (final section in widget.arrangement.tileOrder) {
      if (widget.arrangement.hidden.contains(section)) {
        continue;
      }
      switch (section) {
        case TodaySection.schedule:
          add(section, _buildNextTile(context));
          add('calendar_failure', scheduleFailure);
        case TodaySection.tasks:
          add(section, _buildDeadlineTile(context), isHalf: true);
        case TodaySection.habits:
          add(section, _buildHabitsTile(context), isHalf: true);
        case TodaySection.todos:
          final todos = tasksController.todosOf('todo');
          if (todos.isEmpty) {
            continue;
          }
          final done = todos.where((todo) => todo.isDone).length;
          add(
            section,
            LeavingCard(
              frame: (lines) => TodayTile(
                key: const Key('tile_todos'),
                icon: LucideIcons.listChecks,
                hue: JarvisHue.violet,
                label: tr('To-do', 'To-do'),
                figure: formatDone(done, todos.length),
                onTap: widget.onOpenTodos,
                children: [lines],
              ),
              finished: _finishedTodo,
              lines: _todoLines(todos.take(3)),
            ),
          );
        case TodaySection.workout:
          for (final workout in workoutsController.openToday) {
            add(
              'workout_${workout.id}',
              TodayTile(
                icon: LucideIcons.dumbbell,
                hue: JarvisHue.violet,
                label: tr('Workout', 'Olahraga'),
                children: [_workoutRow(workout)],
              ),
            );
          }
        case TodaySection.spending:
          final spending = _buildSpending(isArriving: isArriving);
          add(
            section,
            spending == null ? null : TodayTile(children: [spending]),
          );
        case TodaySection.week:
          add(
            section,
            isWeekReviewDay(habitsController.today)
                ? TodayTile(children: [_weekRow()])
                : null,
          );
      }
    }
    return tileRows(
      tiles,
      // Very large text needs the whole width.
      allWide: MediaQuery.textScalerOf(context).scale(10) > 13,
      wrap: (key, index, child) => KeyedSubtree(
        key: ValueKey(key),
        child: Arrive(index: index, plays: isArriving, child: child),
      ),
    );
  }

  /// The class or event that is on or comes next, with the time left.
  Widget? _buildNextTile(BuildContext context) {
    final next = _nextEntry();
    if (next == null) {
      return null;
    }
    final now = classesController.now;
    final (:event, :lesson) = next;
    final start = lesson == null
        ? event!.start.toLocal()
        : DateTime(now.year, now.month, now.day, 0, lesson.start);
    final isOn = start.isBefore(now);
    final until = isOn && lesson != null
        ? DateTime(now.year, now.month, now.day, 0, lesson.end)
        : start;
    // Started minutes count, so that the last one does not read as none.
    final minutes = (until.difference(now).inSeconds / 60).ceil();
    final span = isOn && lesson != null ? lesson.end - lesson.start : 60;
    final time = minutes < 60
        ? tr('$minutes min', '$minutes menit')
        : tr(
            '${minutes ~/ 60} h ${minutes % 60} min',
            '${minutes ~/ 60} jam ${minutes % 60} menit',
          );
    final place = (lesson == null ? event!.location : lesson.place)?.trim();
    final textTheme = Theme.of(context).textTheme;
    return TodayTile(
      key: const Key('tile_next'),
      icon: lesson == null
          ? LucideIcons.calendarDays
          : LucideIcons.graduationCap,
      hue: JarvisHue.blue,
      label: lesson == null
          ? tr('Next event', 'Acara berikutnya')
          : isOn
          ? tr('In class', 'Sedang kelas')
          : tr('Next class', 'Kelas berikutnya'),
      figure: formatTime(start),
      isFigureQuiet: true,
      onTap: lesson != null
          ? () => openClassForm(context, classesController, item: lesson)
          : switch (event!.own) {
              null => widget.onOpenCalendar,
              final own => () => widget.onOpenEvent(own),
            },
      children: [
        Text(
          [
            lesson?.course ?? event!.summary,
            if (place != null && place.isNotEmpty) place,
          ].join(' · '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleSmall,
        ),
        Text(
          isOn
              ? tr('$time left', 'selesai $time lagi')
              : tr('in $time', '$time lagi'),
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        QuietBar(
          part: 1 - minutes / span,
          height: 4,
          color: JarvisHue.blue.foreground(context),
        ),
      ],
    );
  }

  /// The task with the nearest deadline.
  Widget? _buildDeadlineTile(BuildContext context) {
    final nearest = tasksController.nearestTasks;
    final task =
        nearest.where((task) => task.dueAt != null).firstOrNull ??
        nearest.firstOrNull;
    if (task == null) {
      return null;
    }
    final textTheme = Theme.of(context).textTheme;
    final course = task.projectTag?.trim() ?? '';
    final steps = tasksController.stepsOf(task.id);
    final due = task.dueAt;
    return TodayTile(
      key: const Key('tile_deadline'),
      icon: LucideIcons.fileText,
      hue: JarvisHue.orange,
      label: tr('Deadline', 'Tenggat'),
      onTap: () => widget.onOpenTask(task),
      children: [
        Text(
          task.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleSmall,
        ),
        if (course.isNotEmpty || due != null)
          Text.rich(
            TextSpan(
              children: [
                if (course.isNotEmpty)
                  TextSpan(text: due == null ? course : '$course · '),
                if (due != null)
                  TextSpan(
                    text: formatDue(due),
                    style: TextStyle(
                      color: JarvisHue.orange.foreground(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
            style: textTheme.bodySmall,
          ),
        if (steps.total > 0) ...[
          Text(
            tr(
              '${steps.done} of ${steps.total} steps',
              '${steps.done} dari ${steps.total} langkah',
            ),
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          QuietBar(
            part: steps.done / steps.total,
            height: 4,
            color: JarvisHue.orange.foreground(context),
          ),
        ],
      ],
    );
  }

  Widget? _buildHabitsTile(BuildContext context) {
    final today = habitsController.today;
    final habits = habitsController.dueOn(today);
    if (habits.isEmpty) {
      return null;
    }
    final done = habits.where((habit) => habit.isDoneOn(today)).length;
    return TodayTile(
      key: const Key('tile_habits'),
      icon: LucideIcons.repeat,
      hue: JarvisHue.green,
      label: tr('Habits', 'Kebiasaan'),
      figure: '$done/${habits.length}',
      onTap: widget.onOpenHabits,
      children: [
        for (var first = 0; first < habits.length; first += 2)
          Row(
            children: [
              for (var at = first; at < first + 2; at++)
                Expanded(
                  child: at < habits.length
                      ? _habitButton(habits[at], isCompact: true)
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }

  /// Everything of today along the clock, then what has no time.
  List<Widget> _buildLine(
    BuildContext context, {
    required Widget? scheduleFailure,
  }) {
    final now = classesController.now;
    final today = dayOf(now);
    final hidden = widget.arrangement.hidden;
    bool shows(TodaySection section) => !hidden.contains(section);
    int minuteOf(DateTime time) => time.hour * 60 + time.minute;
    bool isToday(DateTime time) => dayOf(time) == today;

    final late = <LineEntry>[];
    final timed = <LineEntry>[];
    final untimed = <Widget>[];

    /// [minute] is null for what is late.
    LineEntry entry({
      required String id,
      required int? minute,
      required String title,
      required String detail,
      required Widget mark,
      bool isDone = false,
      bool isOver = false,
      VoidCallback? onTap,
    }) => LineEntry(
      key: ValueKey(id),
      minute: minute,
      title: title,
      detail: detail,
      mark: mark,
      isDone: isDone,
      isQuiet: isDone || isOver,
      onTap: onTap,
    );

    bool isPast(int minute) => minute < minuteOf(now);

    if (shows(TodaySection.schedule)) {
      for (final (:event, :lesson) in scheduleOf(
        classesController.today,
        controller.todayEvents,
        classesController.classes,
      )) {
        if (lesson != null) {
          timed.add(
            entry(
              id: 'class_${lesson.id}',
              minute: lesson.start,
              title: lesson.course,
              detail: lesson.place ?? tr('Class', 'Kelas'),
              mark: const LineMark(
                LucideIcons.graduationCap,
                JarvisHue.blue,
                isSquare: true,
              ),
              isOver: lesson.isOverAt(now),
              onTap: () =>
                  openClassForm(context, classesController, item: lesson),
            ),
          );
        } else if (event != null) {
          final onTap = switch (event.own) {
            null => widget.onOpenCalendar,
            final own => () => widget.onOpenEvent(own),
          };
          if (event.allDay) {
            untimed.add(
              AppRow(
                key: Key('line_allday_${event.id}'),
                leading: const LineMark(
                  LucideIcons.calendarDays,
                  JarvisHue.blue,
                ),
                title: event.summary,
                subtitle: tr('All day', 'Seharian'),
                onTap: onTap,
              ),
            );
          } else {
            final start = event.start.toLocal();
            timed.add(
              entry(
                id: 'event_${event.id}',
                minute: isToday(start) ? minuteOf(start) : 0,
                title: event.summary,
                detail: event.location?.trim() ?? tr('Event', 'Acara'),
                mark: const LineMark(
                  LucideIcons.calendarDays,
                  JarvisHue.blue,
                ),
                isOver: event.end.isBefore(now),
                onTap: onTap,
              ),
            );
          }
        }
      }
    }

    if (shows(TodaySection.tasks)) {
      for (final task in tasksController.tasksOfToday) {
        final due = task.dueAt!.toLocal();
        final isLate = dayOf(due).isBefore(today);
        final course = task.projectTag?.trim() ?? '';
        // Midnight stands for a day without a time.
        if (!isLate && minuteOf(due) == 0) {
          untimed.add(_taskRow(task));
          continue;
        }
        (isLate ? late : timed).add(
          entry(
            id: 'task_${task.id}',
            minute: isLate ? null : minuteOf(due),
            title: task.title,
            detail: [
              course.isEmpty ? tr('Task', 'Tugas') : course,
              if (isLate) tr('late', 'terlambat'),
            ].join(' · '),
            mark: TaskCircle(controller: tasksController, task: task),
            isDone: task.isDone,
            isOver: !isLate && isPast(minuteOf(due)),
            onTap: () => widget.onOpenTask(task),
          ),
        );
      }
    }

    if (shows(TodaySection.todos)) {
      for (final todo in tasksController.todosOf('todo')) {
        final times = [
          for (final reminder in tasksController.reminders)
            if (reminder.taskId == todo.id && reminder.status != 'cancelled')
              reminder.nextTime.toLocal(),
          if (todo.dueAt case final due?) due.toLocal(),
        ]..sort();
        final at = times.where(isToday).firstOrNull;
        if (at != null && minuteOf(at) != 0) {
          timed.add(
            entry(
              id: 'todo_${todo.id}',
              minute: minuteOf(at),
              title: todo.title,
              detail: tr('To-do', 'To-do'),
              mark: TodoCircle(controller: tasksController, task: todo),
              isDone: todo.isDone,
              isOver: isPast(minuteOf(at)),
            ),
          );
        } else if (todo.isDone ||
            times.isEmpty ||
            !dayOf(times.first).isAfter(today)) {
          untimed.add(_todoRow(todo));
        }
      }
    }

    if (shows(TodaySection.habits)) {
      final day = habitsController.today;
      for (final habit in habitsController.dueOn(day)) {
        final isDone = habit.isDoneOn(day);
        final mark = CircleButton(
          key: Key('home_habit_${habit.id}'),
          fill: isDone ? CircleFill.full : CircleFill.empty,
          label: habit.name,
          onPressed: () =>
              toggleHabitDay(context, habitsController, habit, day),
        );
        final parts = (habit.remindTime ?? '').split(':');
        final hour = int.tryParse(parts.first);
        final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (hour == null || minute == null) {
          untimed.add(
            AppRow(
              key: Key('line_habit_${habit.id}'),
              leading: mark,
              title: habit.name,
              subtitle: tr('Habit', 'Kebiasaan'),
              isFinished: isDone,
              onTap: widget.onOpenHabits,
            ),
          );
        } else {
          timed.add(
            entry(
              id: 'habit_${habit.id}',
              minute: hour * 60 + minute,
              title: habit.name,
              detail: tr('Habit', 'Kebiasaan'),
              mark: mark,
              isDone: isDone,
              isOver: isPast(hour * 60 + minute),
              onTap: widget.onOpenHabits,
            ),
          );
        }
      }
    }

    // Reminders of their own; those of tasks and events show with them.
    for (final reminder in tasksController.reminders) {
      final at = reminder.nextTime.toLocal();
      if (reminder.taskId == null &&
          reminder.eventId == null &&
          reminder.status != 'cancelled' &&
          isToday(at)) {
        timed.add(
          entry(
            id: 'reminder_${reminder.id}',
            minute: minuteOf(at),
            title: reminder.title,
            detail: tr('Reminder', 'Pengingat'),
            mark: const LineMark(LucideIcons.bell, JarvisHue.grey),
            isOver: isPast(minuteOf(at)),
          ),
        );
      }
    }

    if (shows(TodaySection.workout)) {
      untimed.addAll(workoutsController.openToday.map(_workoutRow));
    }

    timed.sort((a, b) => a.minute!.compareTo(b.minute!));
    final before = timed.where((item) => item.minute! <= minuteOf(now)).length;
    return [
      if (scheduleFailure != null)
        KeyedSubtree(
          key: const ValueKey('calendar_failure'),
          child: PageItem(child: scheduleFailure),
        ),
      if (late.isNotEmpty || timed.isNotEmpty) ...[
        ...late,
        ...timed.take(before),
        NowLine(key: const Key('line_now'), minute: minuteOf(now)),
        ...timed.skip(before),
      ],
      if (untimed.isNotEmpty)
        KeyedSubtree(
          key: const ValueKey('untimed'),
          child: PageItem(
            child: AppCard(
              isPlain: true,
              title: tr('No time', 'Tanpa jam'),
              children: untimed,
            ),
          ),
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
                      child: _habitButton(habit),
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
      // A count rolls to its next value.
      child: isMuted ? RollingText(label) : Text(label),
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
    this.isCompact = false,
  });

  /// Without the name, for a tile.
  final bool isCompact;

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
          padding: EdgeInsets.fromLTRB(4, 4, 4, isCompact ? 4 : 8),
          child: Column(
            children: [
              AnimatedContainer(
                duration: fadeDuration(context, 200),
                curve: Curves.easeOutCubic,
                width: isCompact ? 40 : 52,
                height: isCompact ? 40 : 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDone ? tokens.brandAccent : tokens.bgSurface,
                  border: Border.all(
                    color: isDone ? tokens.brandAccent : tokens.borderSubtle,
                  ),
                ),
                child: Icon(
                  isDone ? LucideIcons.check : icon.icon,
                  size: isCompact ? 20 : 24,
                  color: isDone
                      ? tokens.brandOnAccent
                      : habitHue(habit).foreground(context),
                ),
              ),
              if (!isCompact) ...[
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
