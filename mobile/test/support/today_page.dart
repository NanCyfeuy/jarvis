import 'package:flutter/material.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/features/classes/classes_controller.dart';
import 'package:jarvis_mobile/features/habits/habits_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/today_screen.dart';
import 'package:jarvis_mobile/features/home/today_sections.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';

/// The start page on its own, with the controllers that it reads.
class TodayPage extends StatefulWidget {
  const TodayPage({
    super.key,
    required this.api,
    required this.home,
    this.scheduler,
    this.onAsk,
    this.onSpeak,
    this.onOpen,
    this.clock,
    this.arrangement = const TodayArrangement(),
  });

  final JarvisApiClient api;
  final HomeController home;
  final ReminderNotificationScheduler? scheduler;
  final ValueChanged<String>? onAsk;
  final VoidCallback? onSpeak;

  /// Gets `features`, `settings`, `ai`, `calendar`, `todos`, `habits`, `week` or the id of a task.
  final ValueChanged<String>? onOpen;
  final DateTime Function()? clock;
  final TodayArrangement arrangement;

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  late final ReminderNotificationScheduler _scheduler =
      widget.scheduler ?? InMemoryReminderNotificationScheduler();
  late final TasksController _tasks = TasksController(
    apiClient: widget.api,
    notificationScheduler: _scheduler,
    onWorkspaceMutated: () => widget.home.load(),
  );
  late final HabitsController _habits = HabitsController(
    apiClient: widget.api,
    notificationScheduler: _scheduler,
    clock: widget.clock,
  );

  late final ClassesController _classes = ClassesController(
    apiClient: widget.api,
    notificationScheduler: _scheduler,
  );

  late final WorkoutsController _workouts = WorkoutsController(
    apiClient: widget.api,
    notificationScheduler: _scheduler,
  );

  @override
  void initState() {
    super.initState();
    _tasks.load();
    _workouts.load();
  }

  @override
  void dispose() {
    _tasks.dispose();
    _habits.dispose();
    _classes.dispose();
    _workouts.dispose();
    super.dispose();
  }

  void _open(String page) => widget.onOpen?.call(page);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: TodayScreen(
      arrangement: widget.arrangement,
      controller: widget.home,
      tasksController: _tasks,
      habitsController: _habits,
      classesController: _classes,
      workoutsController: _workouts,
      onRefresh: () async {
        await Future.wait<void>([
          widget.home.load(),
          _tasks.load(),
          _habits.load(),
          _classes.load(),
          _workouts.load(),
        ]);
      },
      onAsk: (text) => widget.onAsk?.call(text),
      onSpeak: () => widget.onSpeak?.call(),
      onOpenFeatures: () => _open('features'),
      onOpenSettings: () => _open('settings'),
      onOpenAiSettings: () => _open('ai'),
      onOpenCalendar: () => _open('calendar'),
      onOpenEvent: (event) => _open('event ${event.id}'),
      onOpenTask: (TaskItem task) => _open(task.id),
      onOpenTodos: () => _open('todos'),
      onOpenHabits: () => _open('habits'),
      onOpenWeek: () => _open('week'),
    ),
  );
}
