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
import '../../shared/widgets/staying_order.dart';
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
import '../../core/models/workout_models.dart';
import '../workouts/workout_labels.dart';
import '../workouts/workouts_controller.dart';
import '../workouts/workouts_view.dart';
import 'home_controller.dart';
import 'home_failure_card.dart';
import 'today_line.dart';
import 'today_motion.dart';
import 'today_pages.dart';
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
    this.isShown = true,
  });

  /// Whether the page is the one in view. It opens again when this turns true.
  final bool isShown;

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
  /// Counts the times the page was opened, so that its blocks arrive again.
  int _entry = 0;

  /// Finished tasks and to-dos keep their place until the page is read anew.
  final StayingOrder _taskOrder = StayingOrder();
  final StayingOrder _todoOrder = StayingOrder();

  /// Where the line of now is while it runs, for the tint of the sky.
  final ValueNotifier<double?> _swept = ValueNotifier<double?>(null);

  late final AppLifecycleListener _lifecycle;
  DateTime _shownDay = dayOf(DateTime.now());

  /// Cards arrive only with the first things that the page shows.
  bool _hasArrived = false;

  /// Rings at the next full minute, for the layouts that tell the time.
  Timer? _minute;

  /// The order of the habits in their tile: open ones first as they were when
  /// the page opened, so that a tick moves nothing.
  final List<String> _habitOrder = [];
  DateTime? _habitOrderDay;

  HomeController get controller => widget.controller;
  TasksController get tasksController => widget.tasksController;
  HabitsController get habitsController => widget.habitsController;
  ClassesController get classesController => widget.classesController;
  WorkoutsController get workoutsController => widget.workoutsController;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: _refreshOnNewDay,
      onShow: () => setState(_dropFinished),
    );
    _loadMissing();
    _followClock();
  }

  @override
  void didUpdateWidget(covariant TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadMissing();
    _followClock();
    final isOpened = widget.isShown && !oldWidget.isShown;
    if (isOpened) {
      _dropFinished();
    }
    if (isOpened || widget.arrangement.layout != oldWidget.arrangement.layout) {
      _entry++;
      _hasArrived = false;
      _swept.value = null;
    }
  }

  /// Lets the finished lines go, without motion.
  void _dropFinished() {
    _taskOrder.clear();
    _todoOrder.clear();
  }

  Future<void> _refresh() {
    setState(_dropFinished);
    return widget.onRefresh();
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
    _swept.dispose();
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
    final page = SafeArea(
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
    if (widget.arrangement.layout != TodayLayout.line) {
      return page;
    }
    final now = classesController.now;
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<double?>(
          valueListenable: _swept,
          builder: (context, swept, _) =>
              SkyTint(minute: swept ?? now.hour * 60 + now.minute.toDouble()),
        ),
        page,
      ],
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
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Arrive(
            key: ValueKey(('title', _entry)),
            index: 0,
            plays: isArriving,
            child: GestureDetector(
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
          ),
          // One child, so that a card keeps its state when others come and go.
          Column(
            key: ValueKey(_entry),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, card)
                  in _buildCards(context, isArriving: isArriving).indexed)
                Arrive(
                  key: card.key,
                  index: index + 1,
                  plays: isArriving,
                  child: card,
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// The class that is on or comes next, or the event that comes next.
  ScheduleEntry? _nextEntry() => _comingEntries().firstOrNull;

  /// The class that is on, then the classes and events still to come.
  Iterable<ScheduleEntry> _comingEntries() {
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
        );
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
  Widget? _buildSpending({
    required bool isArriving,
    Widget Function(String sum)? header,
  }) {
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
      header: header,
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
    final taskLines = _staying(
      _taskOrder,
      nearest,
      limit: TodayScreen._nearestTasks,
    );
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
        taskLines.isEmpty &&
        todos.isEmpty &&
        habits.isEmpty &&
        workouts.isEmpty;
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
    Widget? section(TodaySection section) {
      Widget? card(Widget? child) =>
          child == null ? null : PageItem(child: child);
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
          return Column(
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
          );
        case TodaySection.tasks:
          return card(
            taskLines.isEmpty
                ? null
                : AppCard(
                    isPlain: true,
                    title: tr('Nearest tasks', 'Tugas terdekat'),
                    children: [for (final task in taskLines) _taskRow(task)],
                  ),
          );
        case TodaySection.todos:
          final lines = _staying(
            _todoOrder,
            todos,
            limit: TodayScreen._shownTodos,
          );
          return card(
            lines.isEmpty
                ? null
                : AppCard(
                    isPlain: true,
                    title: tr('To-do', 'To-do'),
                    trailing: _CardLink(
                      key: const Key('home_open_todos'),
                      label: tr('See all', 'Lihat semua'),
                      onPressed: widget.onOpenTodos,
                    ),
                    children: [for (final todo in lines) _todoRow(todo)],
                  ),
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
            habits.isEmpty
                ? null
                : _buildHabits(context, habits, today, isArriving: isArriving),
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
          for (final item in arrangement.order)
            if (!arrangement.hidden.contains(item))
              if (section(item) case final child?) keyed(item, child),
        ],
        TodayLayout.tiles => _buildTiles(
          context,
          isArriving: isArriving,
          scheduleFailure: scheduleFailure(),
        ),
        TodayLayout.line => _buildLine(
          context,
          isArriving: isArriving,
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

  /// A link is long and tells little beyond its host.
  static String? _placeText(String? place) {
    final text = place?.trim() ?? '';
    final link = Uri.tryParse(text);
    if (link != null &&
        (link.isScheme('https') || link.isScheme('http')) &&
        link.host.isNotEmpty) {
      return link.host;
    }
    return text.isEmpty ? null : text;
  }

  /// Rows without a time share one left edge, that of tasks and to-dos.
  static const _untimed = EdgeInsets.fromLTRB(3, 6, 16, 6);

  Widget _taskRow(TaskItem task) => TaskRow(
    key: Key('home_task_${task.id}'),
    controller: tasksController,
    task: task,
    showsNote: false,
    onTap: () => widget.onOpenTask(task),
  );

  /// The circle of a to-do starts at the left edge of its tile.
  static const _tileTodo = EdgeInsets.only(right: 12);

  Widget _todoRow(TaskItem todo, {EdgeInsets? padding}) {
    final key = Key('home_todo_${todo.id}');
    return padding == null
        ? TodoRow(key: key, controller: tasksController, task: todo)
        : TodoRow(
            key: key,
            controller: tasksController,
            task: todo,
            padding: padding,
          );
  }

  /// The tasks to show for [tasks], with the finished ones in their places.
  List<TaskItem> _staying(
    StayingOrder order,
    List<TaskItem> tasks, {
    int? limit,
  }) => [
    for (final id in order.arrange(
      [for (final task in tasks) task.id],
      stays: (id) => tasksController.taskById(id)?.isDone ?? false,
      limit: limit,
    ))
      ?tasksController.taskById(id),
  ];

  Widget _workoutRow(
    Workout workout, {
    EdgeInsets padding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 6,
    ),
    double leadingWidth = 36,
    double leadingGap = 14,
  }) => AppRow(
    key: Key('home_workout_${workout.id}'),
    minHeight: 60,
    padding: padding,
    leadingGap: leadingGap,
    leading: SizedBox(
      width: leadingWidth,
      child: const Center(
        child: IconBubble(LucideIcons.dumbbell, JarvisHue.violet, size: 36),
      ),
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

  Widget _habitButton(
    HabitItem habit, {
    bool isCompact = false,
    bool isArriving = false,
  }) {
    final today = habitsController.today;
    return _HabitButton(
      key: Key('home_habit_${habit.id}'),
      habit: habit,
      today: today,
      isArriving: isArriving,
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
    void add(Object key, Widget? child, {bool isHalf = false, Widget? wide}) {
      if (child != null) {
        tiles.add((key: key, isHalf: isHalf, child: child, wide: wide));
      }
    }

    for (final section in widget.arrangement.tileOrder) {
      if (widget.arrangement.hidden.contains(section)) {
        continue;
      }
      switch (section) {
        case TodaySection.schedule:
          add(section, _buildNextTile(context, isArriving: isArriving));
          add('calendar_failure', scheduleFailure);
        case TodaySection.tasks:
          add(
            section,
            _buildDeadlineTile(context, isArriving: isArriving),
            isHalf: true,
          );
        case TodaySection.habits:
          add(
            section,
            _buildHabitsTile(context, isArriving: isArriving),
            isHalf: true,
            wide: _buildHabitsTile(
              context,
              isArriving: isArriving,
              isWide: true,
            ),
          );
        case TodaySection.todos:
          final todos = tasksController.todosOf('todo');
          if (todos.isEmpty) {
            continue;
          }
          final done = todos.where((todo) => todo.isDone).length;
          add(
            section,
            TodayTile(
              key: const Key('tile_todos'),
              isFlush: true,
              icon: LucideIcons.listChecks,
              hue: JarvisHue.violet,
              label: tr('To-do', 'To-do'),
              figure: tr(
                '$done of ${todos.length}',
                '$done dari ${todos.length}',
              ),
              countsFromZero: isArriving,
              onTap: widget.onOpenTodos,
              children: [
                for (final todo in _staying(_todoOrder, todos, limit: 3))
                  _todoRow(todo, padding: _tileTodo),
                if (todos.length > 3)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      key: const Key('tile_todos_all'),
                      onPressed: widget.onOpenTodos,
                      child: Text(
                        tr('All (${todos.length})', 'Semua (${todos.length})'),
                      ),
                    ),
                  ),
              ],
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
                isFlush: true,
                children: [
                  _workoutRow(
                    workout,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                ],
              ),
            );
          }
        case TodaySection.spending:
          final spending = _buildSpending(
            isArriving: isArriving,
            header: (sum) => TileHeader(
              icon: LucideIcons.banknote,
              hue: JarvisHue.blue,
              label: tr('Spending', 'Pengeluaran'),
              figure: sum,
            ),
          );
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
      wrap: (key, index, child) =>
          KeyedSubtree(key: ValueKey(key), child: child),
    );
  }

  /// The classes and events still to come, each with the time left.
  Widget? _buildNextTile(BuildContext context, {required bool isArriving}) {
    final coming = _comingEntries().toList();
    if (coming.isEmpty) {
      return null;
    }
    final now = classesController.now;
    final textTheme = Theme.of(context).textTheme;
    final isPaged = coming.length > 1;
    DateTime startOf(ScheduleEntry entry) => entry.lesson == null
        ? entry.event!.start.toLocal()
        : DateTime(now.year, now.month, now.day, 0, entry.lesson!.start);
    void openEntry(int index) {
      final (:event, :lesson) = coming[index];
      if (lesson != null) {
        openClassForm(context, classesController, item: lesson);
      } else if (event!.own case final own?) {
        widget.onOpenEvent(own);
      } else {
        widget.onOpenCalendar();
      }
    }

    Widget page(int index) {
      final (:event, :lesson) = coming[index];
      final start = startOf(coming[index]);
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
      final place = _placeText(
        lesson == null ? event!.location : lesson.place,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            [lesson?.course ?? event!.summary, ?place].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.titleSmall,
          ),
          Text(
            isOn
                ? tr('$time left', 'selesai $time lagi')
                : tr('in $time', '$time lagi'),
            maxLines: isPaged ? 1 : null,
            overflow: isPaged ? TextOverflow.ellipsis : null,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          TileMeter(
            part: 1 - minutes / span,
            color: JarvisHue.blue.foreground(context),
            plays: isArriving,
          ),
        ],
      );
    }

    return TilePages(
      count: coming.length,
      height:
          textHeight(context, textTheme.titleSmall, 2) +
          textHeight(context, textTheme.bodySmall, 1) +
          12,
      page: page,
      onOpen: openEntry,
      builder: (shown, pages) {
        final lesson = coming[shown].lesson;
        final start = startOf(coming[shown]);
        return TodayTile(
          key: const Key('tile_next'),
          icon: lesson == null
              ? LucideIcons.calendarDays
              : LucideIcons.graduationCap,
          hue: JarvisHue.blue,
          label: lesson == null
              ? tr('Next event', 'Acara berikutnya')
              : start.isBefore(now)
              ? tr('In class', 'Sedang kelas')
              : tr('Next class', 'Kelas berikutnya'),
          figure: formatTime(start),
          isFigureQuiet: true,
          onTap: () => openEntry(shown),
          children: [pages],
        );
      },
    );
  }

  /// The tasks with the nearest deadlines, one to a page.
  Widget? _buildDeadlineTile(
    BuildContext context, {
    required bool isArriving,
  }) {
    final nearest = tasksController.nearestTasks;
    final tasks = [
      ...nearest.where((task) => task.dueAt != null),
      ...nearest.where((task) => task.dueAt == null),
    ].take(5).toList();
    if (tasks.isEmpty) {
      return null;
    }
    final textTheme = Theme.of(context).textTheme;
    final isPaged = tasks.length > 1;

    Widget page(int index) {
      final task = tasks[index];
      final course = task.projectTag?.trim() ?? '';
      final steps = tasksController.stepsOf(task.id);
      final due = task.dueAt;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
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
              maxLines: isPaged ? 1 : null,
              overflow: isPaged ? TextOverflow.ellipsis : null,
              style: textTheme.bodySmall,
            ),
          if (steps.total > 0) ...[
            Text(
              tr(
                '${steps.done} of ${steps.total} steps',
                '${steps.done} dari ${steps.total} langkah',
              ),
              maxLines: isPaged ? 1 : null,
              overflow: isPaged ? TextOverflow.ellipsis : null,
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            TileMeter(
              part: steps.done / steps.total,
              color: JarvisHue.orange.foreground(context),
              plays: isArriving,
            ),
          ],
        ],
      );
    }

    return TilePages(
      count: tasks.length,
      height:
          textHeight(context, textTheme.titleSmall, 2) +
          textHeight(context, textTheme.bodySmall, 2) +
          12,
      page: page,
      onOpen: (index) => widget.onOpenTask(tasks[index]),
      builder: (shown, pages) => TodayTile(
        key: const Key('tile_deadline'),
        icon: LucideIcons.fileText,
        hue: JarvisHue.orange,
        label: tr('Deadline', 'Tenggat'),
        onTap: () => widget.onOpenTask(tasks[shown]),
        children: [pages],
      ),
    );
  }

  /// A half tile pages through the habits two by two; a wide one shows them all.
  Widget? _buildHabitsTile(
    BuildContext context, {
    required bool isArriving,
    bool isWide = false,
  }) {
    final today = habitsController.today;
    final habits = habitsController.dueOn(today);
    if (habits.isEmpty) {
      return null;
    }
    final done = habits.where((habit) => habit.isDoneOn(today)).length;
    Widget tile(Widget child) => TodayTile(
      key: const Key('tile_habits'),
      icon: LucideIcons.repeat,
      hue: JarvisHue.green,
      label: tr('Habits', 'Kebiasaan'),
      figure: '$done/${habits.length}',
      countsFromZero: isArriving,
      onTap: widget.onOpenHabits,
      children: [child],
    );
    if (isWide) {
      return tile(
        LayoutBuilder(
          builder: (context, box) => Column(
            children: _habitRows(
              habits,
              (box.maxWidth ~/ JarvisSpacing.minTouchTarget).clamp(1, 6),
            ),
          ),
        ),
      );
    }
    final ordered = _inOpeningOrder(habits, today);
    return TilePages(
      count: (ordered.length + 3) ~/ 4,
      // Two rows of round buttons, which do not grow with the text.
      height: JarvisSpacing.minTouchTarget * 2,
      page: (index) => Column(
        mainAxisSize: MainAxisSize.min,
        children: _habitRows(ordered.skip(index * 4).take(4).toList(), 2),
      ),
      builder: (_, pages) => tile(pages),
    );
  }

  List<HabitItem> _inOpeningOrder(List<HabitItem> habits, DateTime today) {
    if (_habitOrderDay != today) {
      _habitOrderDay = today;
      _habitOrder.clear();
    }
    for (final isDone in [false, true]) {
      for (final habit in habits) {
        if (habit.isDoneOn(today) == isDone &&
            !_habitOrder.contains(habit.id)) {
          _habitOrder.add(habit.id);
        }
      }
    }
    final byId = {for (final habit in habits) habit.id: habit};
    return [for (final id in _habitOrder) ?byId[id]];
  }

  List<Widget> _habitRows(List<HabitItem> habits, int perRow) => [
    for (var first = 0; first < habits.length; first += perRow)
      Row(
        children: [
          for (var at = first; at < first + perRow; at++)
            Expanded(
              child: at < habits.length
                  ? _habitButton(habits[at], isCompact: true)
                  : const SizedBox.shrink(),
            ),
        ],
      ),
  ];

  /// Everything of today along the clock, then what has no time.
  List<Widget> _buildLine(
    BuildContext context, {
    required bool isArriving,
    required Widget? scheduleFailure,
  }) {
    final now = classesController.now;
    final today = dayOf(now);
    final hidden = widget.arrangement.hidden;
    bool shows(TodaySection section) => !hidden.contains(section);
    int minuteOf(DateTime time) => time.hour * 60 + time.minute;
    bool isToday(DateTime time) => dayOf(time) == today;

    final late = <TimedLine>[];
    final timed = <TimedLine>[];
    final untimed = <Widget>[];

    /// [minute] is null for what is late.
    TimedLine entry({
      required String id,
      required int? minute,
      required String title,
      required String detail,
      required Widget mark,
      bool isDone = false,
      bool isOver = false,
      VoidCallback? onTap,
    }) => (
      id: id,
      // What is late counts as before everything of today.
      minute: minute ?? 0,
      builder: (isPassed) => LineEntry(
        key: ValueKey(id),
        minute: minute,
        title: title,
        detail: detail,
        mark: mark,
        isDone: isDone,
        isQuiet: isDone || isOver,
        isPassed: isPassed,
        onTap: onTap,
      ),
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
              detail: _placeText(lesson.place) ?? tr('Class', 'Kelas'),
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
                padding: _untimed,
                leadingGap: 1,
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
                detail: _placeText(event.location) ?? tr('Event', 'Acara'),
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
      for (final todo in _staying(
        _todoOrder,
        tasksController.todosOf('todo'),
      )) {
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
        final symbol = habitIconOf(habit.icon).icon;
        final key = Key('home_habit_${habit.id}');
        void toggle() =>
            toggleHabitDay(context, habitsController, habit, day);
        final mark = HabitLineMark(
          key: key,
          icon: symbol,
          hue: habitHue(habit),
          label: habit.name,
          isDone: isDone,
          onPressed: toggle,
        );
        final parts = (habit.remindTime ?? '').split(':');
        final hour = int.tryParse(parts.first);
        final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (hour == null || minute == null) {
          untimed.add(
            AppRow(
              key: Key('line_habit_${habit.id}'),
              padding: _untimed,
              leadingGap: 1,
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
      untimed.addAll([
        for (final workout in workoutsController.openToday)
          _workoutRow(
            workout,
            padding: _untimed,
            leadingWidth: JarvisSpacing.minTouchTarget,
            leadingGap: 1,
          ),
      ]);
    }

    timed.sort((a, b) => a.minute.compareTo(b.minute));
    return [
      if (scheduleFailure != null)
        KeyedSubtree(
          key: const ValueKey('calendar_failure'),
          child: PageItem(child: scheduleFailure),
        ),
      if (late.isNotEmpty || timed.isNotEmpty)
        DayTimeline(
          key: const ValueKey('timeline'),
          entries: [...late, ...timed],
          now: minuteOf(now),
          plays: isArriving,
          swept: _swept,
        ),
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
              subtitle: _placeText(event.location),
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
    DateTime today, {
    required bool isArriving,
  }) {
    final done = habits.where((habit) => habit.isDoneOn(today)).length;
    return AppCard(
      isPlain: true,
      title: tr('Habits', 'Kebiasaan'),
      trailing: _CardLink(
        key: const Key('home_open_habits'),
        label: tr(
          '$done of ${habits.length}',
          '$done dari ${habits.length}',
        ),
        isMuted: true,
        countsFromZero: isArriving,
        onPressed: widget.onOpenHabits,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: LayoutBuilder(
            builder: (context, box) {
              // One row: with more than four, the fifth peeks in.
              final width = box.maxWidth / (habits.length <= 4 ? 4 : 4.4);
              return SingleChildScrollView(
                key: const Key('home_habit_row'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final habit in habits)
                      SizedBox(
                        width: width,
                        child: _habitButton(habit, isArriving: isArriving),
                      ),
                  ],
                ),
              );
            },
          ),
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
    this.countsFromZero = false,
  });

  final bool countsFromZero;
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
      child: isMuted
          ? RollingText(label, fromZero: countsFromZero)
          : Text(label),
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
    required this.today,
    required this.onTap,
    required this.isArriving,
    this.isCompact = false,
  });

  /// Only the circle, for a tile.
  final bool isCompact;

  final HabitItem habit;
  final DateTime today;
  final bool isArriving;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDone = habit.isDoneOn(today);
    final tokens = context.jarvis;
    final hue = habitHue(habit).foreground(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // A tile fills the circle; the list only tints it.
    final fill = !isDone
        ? hue.withValues(alpha: 0)
        : isCompact
        ? hue
        : Color.lerp(tokens.bgCanvas, hue, isDark ? 0.22 : 0.16)!;
    final size = isCompact ? 34.0 : 46.0;
    final circle = Pop(
      isOn: isDone,
      child: AnimatedContainer(
        duration: fadeDuration(context, 250),
        curve: Curves.ease,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill,
          border: Border.all(
            color: isDone ? hue : tokens.borderStrong,
            width: 1.8,
          ),
        ),
        child: Icon(
          habitIconOf(habit.icon).icon,
          size: isCompact ? 17 : 20,
          color: isDone && isCompact ? tokens.bgCanvas : hue,
        ),
      ),
    );
    return Semantics(
      label: habit.name,
      button: true,
      checked: isDone,
      excludeSemantics: true,
      child: InkWell(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        child: isCompact
            ? SizedBox(
                height: JarvisSpacing.minTouchTarget,
                child: Center(child: circle),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 72),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
                  child: Column(
                    spacing: 3,
                    children: [
                      circle,
                      Text(
                        habit.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(fontSize: 12),
                      ),
                      WeekDots(
                        done: [
                          for (var back = 6; back >= 0; back--)
                            habit.isDoneOn(
                              DateTime(
                                today.year,
                                today.month,
                                today.day - back,
                              ),
                            ),
                        ],
                        color: hue,
                        plays: isArriving,
                      ),
                    ],
                  ),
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
