import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/notifications/alarm_plan.dart';
import '../../core/notifications/reminder_actions.dart';
import '../../core/notifications/routine_alerts.dart';
import '../../core/theme.dart';
import '../cards/cards_controller.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../habits/habit_detail_screen.dart';
import '../habits/habit_labels.dart';
import '../habits/habits_controller.dart';
import '../home/home_controller.dart';
import '../profile/profile_controller.dart';
import '../routines/routine_form_sheet.dart';
import '../subscriptions/subscription_labels.dart';
import '../subscriptions/subscriptions_controller.dart';
import '../tasks/reminder_form_sheet.dart';
import '../tasks/task_labels.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_format.dart';
import '../weekly_summary/weekly_summary_controller.dart';
import '../workouts/workout_form_screen.dart';
import '../workouts/workouts_controller.dart';
import 'alarm_series.dart';

/// What an alarm belongs to.
class AlarmOwner {
  const AlarmOwner({
    required this.icon,
    required this.hue,
    required this.details,
    this.open,
    this.setOn,
    this.error,
  });

  final IconData icon;
  final AppHue hue;

  /// The kind, and what tells it apart.
  final List<String> details;

  /// Null when it is not known in the app.
  final VoidCallback? open;

  /// Switches the alarm off or on again in the item itself. False when that
  /// failed. Null when it has no such switch.
  final Future<bool> Function(bool isOn)? setOn;

  /// Why [setOn] failed.
  final String? Function()? error;
}

/// Everything in the app that has alarms.
class AlarmSources {
  const AlarmSources({
    required this.tasks,
    required this.habits,
    required this.classes,
    required this.workouts,
    required this.week,
    required this.cards,
    required this.subscriptions,
    required this.home,
    required this.profile,
    required this.ringsForRoutines,
    required this.onOpenFocus,
    required this.onOpenWeek,
    required this.onOpenCards,
    required this.onOpenDebt,
    required this.onOpenSubscription,
    required this.onOpenEvent,
  });

  final TasksController tasks;
  final HabitsController habits;
  final ClassesController classes;
  final WorkoutsController workouts;
  final WeeklySummaryController week;
  final CardsController cards;
  final SubscriptionsController subscriptions;
  final HomeController home;
  final ProfileController profile;

  /// Whether routines get an alarm when the user leaves the app, because the
  /// server is on this phone and may sleep.
  final bool ringsForRoutines;
  final VoidCallback onOpenFocus;
  final VoidCallback onOpenWeek;
  final VoidCallback onOpenCards;
  final void Function(String id) onOpenDebt;
  final void Function(String id) onOpenSubscription;
  final void Function(String id) onOpenEvent;

  Listenable get changes => Listenable.merge([
    tasks,
    habits,
    classes,
    workouts,
    week,
    cards,
    subscriptions,
    home,
    profile,
  ]);

  /// Whether what the app knows may be older than what the server has.
  bool get isOutdated =>
      tasks.errorMessage != null ||
      habits.errorMessage != null ||
      classes.errorMessage != null ||
      workouts.errorMessage != null ||
      cards.errorMessage != null ||
      subscriptions.loadError != null;

  /// The alarms of routines. They are set when the user leaves the app, which
  /// runs the routines by itself while it is open.
  List<PlannedAlarm> routineAlarms(DateTime now, {required bool isAllowed}) {
    final preferences = profile.preferences;
    if (!ringsForRoutines || preferences == null) {
      return const <PlannedAlarm>[];
    }
    return [
      for (final alert in planRoutineAlerts(home.routines, preferences, now))
        PlannedAlarm(
          payload: alert.payload,
          name: alert.name,
          time: nextAlarmTime(alert.firstTime, alert.repeat, now),
          repeat: alert.repeat,
          isSet: isAllowed,
        ),
    ];
  }

  AlarmOwner ownerOf(BuildContext context, AlarmSeries series) {
    final payload = series.next.payload;
    final repeat = series.repeatLabel;
    final prefix = [
      kHabitAlertPayloadPrefix,
      kClassAlertPayloadPrefix,
      kWorkoutAlertPayloadPrefix,
      kWeeklyAlertPayloadPrefix,
      kFocusAlertPayloadPrefix,
      kRestAlertPayloadPrefix,
      kCardAlertPayloadPrefix,
      kRoutineAlertPayloadPrefix,
    ].where(payload.startsWith).firstOrNull;
    final id = payload.substring(prefix?.length ?? 0);
    return switch (prefix) {
      kHabitAlertPayloadPrefix => _habit(context, id, repeat),
      kClassAlertPayloadPrefix => _lesson(context, id, repeat),
      kWorkoutAlertPayloadPrefix => _workout(context, id, repeat),
      kRoutineAlertPayloadPrefix => _routine(context, id, repeat),
      kWeeklyAlertPayloadPrefix => AlarmOwner(
        icon: LucideIcons.calendarCheck,
        hue: JarvisHue.blue,
        details: [tr('Summary of the week', 'Ringkasan mingguan'), ?repeat],
        open: onOpenWeek,
        setOn: (isOn) async {
          await week.setNotice(isOn);
          return true;
        },
      ),
      kFocusAlertPayloadPrefix => AlarmOwner(
        icon: LucideIcons.timer,
        hue: JarvisHue.blue,
        details: [
          tr('Focus', 'Fokus'),
          tr('At the end of the session', 'Saat sesi habis'),
        ],
        open: onOpenFocus,
      ),
      kRestAlertPayloadPrefix => AlarmOwner(
        icon: LucideIcons.dumbbell,
        hue: JarvisHue.orange,
        details: [
          tr('Workout', 'Olahraga'),
          tr('At the end of a rest', 'Saat istirahat habis'),
        ],
      ),
      kCardAlertPayloadPrefix => _cardReview(),
      _ => _reminder(context, payload, repeat),
    };
  }

  static void _push(BuildContext context, Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  AlarmOwner _habit(BuildContext context, String id, String? repeat) {
    final habit = habits.habitById(id);
    final icon = habit == null ? null : habitIconOf(habit.icon);
    final time = habit?.remindTime;
    return AlarmOwner(
      icon: icon?.icon ?? LucideIcons.repeat,
      hue: habit == null ? JarvisHue.green : habitHue(habit),
      details: [tr('Habit', 'Kebiasaan'), ?repeat],
      open: habit == null
          ? null
          : () => _push(
              context,
              HabitDetailScreen(controller: habits, habitId: id),
            ),
      setOn: time == null
          ? null
          : (isOn) => habits.save({'remind_time': isOn ? time : null}, id: id),
      error: () => habits.errorMessage,
    );
  }

  AlarmOwner _lesson(BuildContext context, String id, String? repeat) {
    final lesson = classes.classes.where((item) => item.id == id).firstOrNull;
    return AlarmOwner(
      icon: LucideIcons.graduationCap,
      hue: lesson == null ? JarvisHue.blue : courseHue(lesson.course),
      details: [
        tr('Class', 'Kelas'),
        if (lesson != null)
          tr(
            'starts at ${formatClock(lesson.start ~/ 60, lesson.start % 60)}',
            'mulai ${formatClock(lesson.start ~/ 60, lesson.start % 60)}',
          ),
        ?repeat,
      ],
      open: lesson == null
          ? null
          : () => openClassForm(context, classes, item: lesson),
      setOn: lesson == null
          ? null
          : (isOn) => classes.save({
              'remind_minutes': isOn ? lesson.remindMinutes : null,
              'follows_semester': isOn && lesson.followsSemester,
            }, id: id),
      error: () => classes.errorMessage,
    );
  }

  AlarmOwner _workout(BuildContext context, String id, String? repeat) {
    final workout = workouts.workouts
        .where((item) => item.id == id)
        .firstOrNull;
    final time = workout?.remindTime;
    return AlarmOwner(
      icon: LucideIcons.dumbbell,
      hue: JarvisHue.violet,
      details: [tr('Workout', 'Olahraga'), ?repeat],
      open: workout == null
          ? null
          : () => _push(
              context,
              WorkoutFormScreen(controller: workouts, workout: workout),
            ),
      setOn: time == null
          ? null
          : (isOn) => workouts.saveWorkout({
              'remind_time': isOn ? time : null,
            }, id: id),
      error: () => workouts.writeError,
    );
  }

  AlarmOwner _routine(BuildContext context, String id, String? repeat) {
    RoutineItem? find() =>
        home.routines.where((item) => item.id == id).firstOrNull;
    final routine = find();
    return AlarmOwner(
      icon: LucideIcons.workflow,
      hue: JarvisHue.cyan,
      details: [
        tr('Routine', 'Rutinitas'),
        ?repeat,
        tr(
          'only while $assistantName is closed',
          'hanya saat $assistantName ditutup',
        ),
      ],
      open: routine == null
          ? null
          : () => showTasksSheet(
              context,
              RoutineFormSheet(controller: home, routine: routine),
            ),
      setOn: routine == null
          ? null
          : (isOn) async {
              final present = find();
              return present != null &&
                  (present.isEnabled == isOn ||
                      await home.toggleRoutineEnabled(present));
            },
      error: () => home.errorMessage,
    );
  }

  AlarmOwner _cardReview() {
    final time = cards.overview?.remindTime;
    String? problem;
    return AlarmOwner(
      icon: LucideIcons.layers,
      hue: JarvisHue.violet,
      details: [
        tr('Flash cards', 'Kartu hafalan'),
        tr('Every day on which cards wait', 'Setiap hari saat ada kartu'),
      ],
      open: onOpenCards,
      setOn: time == null
          ? null
          : (isOn) async {
              try {
                await cards.setReminder(isOn ? time : null);
                return true;
              } on ApiException catch (error) {
                problem = error.message;
                return false;
              }
            },
      error: () => problem,
    );
  }

  /// The server makes this reminder from the days that the subscription holds.
  AlarmOwner _subscription(String id) {
    final days = subscriptions.byId(id)?.remindDays;
    return AlarmOwner(
      icon: LucideIcons.calendarSync,
      hue: JarvisHue.violet,
      details: [
        tr('Subscription', 'Langganan'),
        if (days != null) remindLabel(days),
      ],
      open: () => onOpenSubscription(id),
      setOn: days == null
          ? null
          : (isOn) =>
                subscriptions.save({'remind_days': isOn ? days : null}, id: id),
      error: () => subscriptions.errorMessage,
    );
  }

  AlarmOwner _reminder(BuildContext context, String payload, String? repeat) {
    final about = ReminderPayload.parse(payload);
    final reminder = tasks.reminders
        .where((item) => item.id == about?.reminderId)
        .firstOrNull;
    final isSnoozed = about?.isSnoozed ?? false;
    final taskId = reminder?.taskId;
    final task = taskId == null ? null : tasks.taskById(taskId);
    final rule = reminder?.recurrenceRule;
    final isRepeating = reminder?.isRepeating ?? false;
    final course = task?.projectTag?.trim() ?? '';
    final debtId = reminder?.debtId;
    final subscriptionId = reminder?.recurringId;
    if (subscriptionId != null && !isSnoozed) {
      return _subscription(subscriptionId);
    }
    final eventId = reminder?.eventId;
    return AlarmOwner(
      icon: taskId != null
          ? LucideIcons.listChecks
          : reminder?.noteId != null
          ? LucideIcons.notebookPen
          : debtId != null
          ? LucideIcons.handCoins
          : subscriptionId != null
          ? LucideIcons.calendarSync
          : eventId != null
          ? LucideIcons.calendarDays
          : LucideIcons.bell,
      hue: taskId != null || debtId != null
          ? JarvisHue.orange
          : reminder?.noteId != null
          ? JarvisHue.green
          : subscriptionId != null
          ? JarvisHue.violet
          : JarvisHue.blue,
      details: [
        if (taskId != null)
          task == null || task.kind == 'task' ? tr('Task', 'Tugas') : 'To-do'
        else if (reminder?.noteId != null)
          tr('Note', 'Catatan')
        else if (debtId != null)
          tr('Debt', 'Utang')
        else if (subscriptionId != null)
          tr('Subscription', 'Langganan')
        else if (eventId != null)
          tr('Activity', 'Kegiatan')
        else
          tr('Reminder', 'Pengingat'),
        if (course.isNotEmpty) course,
        if (isSnoozed)
          tr('snoozed', 'ditunda')
        else if (isRepeating)
          formatRepeat(rule!)
        else
          ?repeat,
      ],
      open: reminder == null
          ? null
          : debtId != null && !isSnoozed
          ? () => onOpenDebt(debtId)
          : eventId != null && !isSnoozed
          ? () => onOpenEvent(eventId)
          : () => showTasksSheet(
              context,
              ReminderFormSheet(controller: tasks, reminder: reminder),
            ),
      // A snoozed one is finished in its form, which also ends the snooze.
      // That of an activity is set on its page.
      setOn: reminder == null || isSnoozed || eventId != null
          ? null
          : (isOn) async =>
                await tasks.updateReminder(reminder.id, {
                  'status': isOn ? 'scheduled' : 'dismissed',
                  // With its rule, it would only skip to the next time.
                  if (isRepeating) 'recurrence_rule': isOn ? rule : null,
                }) !=
                null,
      error: () => tasks.errorMessage,
    );
  }
}
