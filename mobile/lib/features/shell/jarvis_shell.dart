import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/device/share_intake.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/note_item.dart';
import '../../core/network/api_models.dart';
import '../../core/notifications/notification_privacy.dart';
import '../../core/notifications/notification_sounds.dart';
import '../../core/notifications/notification_target.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/vision/vision_image_picker.dart';
import '../../core/voice/voice_service.dart';
import '../alarms/alarm_sources.dart';
import '../alarms/alarms_screen.dart';
import '../achievements/achievements_controller.dart';
import '../achievements/achievements_screen.dart';
import '../all_features/all_features_screen.dart';
import '../auth/auth_controller.dart';
import '../backup/backup_card.dart';
import '../app_lock/app_lock.dart';
import '../app_lock/app_lock_page.dart';
import '../app_lock/lock_gate.dart';
import '../../core/device/phone_calendar.dart';
import '../calendar/calendar_week_screen.dart';
import '../calendar/phone_calendar_sync.dart';
import '../cards/card_form_screen.dart';
import '../cards/cards_controller.dart';
import '../cards/deck_screen.dart';
import '../cards/decks_screen.dart';
import '../cards/suggested_cards_screen.dart';
import '../chat/chat_controller.dart';
import '../chat/chat_screen.dart';
import '../classes/classes_controller.dart';
import '../classes/classes_screen.dart';
import '../debts/debt_detail_screen.dart';
import '../debts/debt_sheets.dart';
import '../debts/debts_controller.dart';
import '../debts/debts_screen.dart';
import '../finance/add_entry_sheet.dart';
import '../finance/finance_controller.dart';
import '../finance/finance_shell.dart';
import '../finance/finance_ui.dart';
import '../habits/habit_detail_screen.dart';
import '../events/event_form_screen.dart';
import '../events/events_controller.dart';
import '../focus/focus_controller.dart';
import '../focus/focus_screen.dart';
import '../grades/grade_form_screen.dart';
import '../grades/grades_controller.dart';
import '../grades/grades_screen.dart';
import '../habits/habits_controller.dart';
import '../habits/habits_screen.dart';
import '../health/health_controller.dart';
import '../health/health_screen.dart';
import '../home/home_controller.dart';
import '../home/overview_screen.dart';
import '../home/today_screen.dart';
import '../home_widgets/home_widgets_sync.dart';
import '../journal/journal_controller.dart';
import '../journal/journal_screen.dart';
import '../notes/note_screen.dart';
import '../notes/notes_controller.dart';
import '../notes/notes_screen.dart';
import '../profile/ai_model_page.dart';
import '../profile/profile_controller.dart';
import '../profile/connections_page.dart';
import '../profile/settings_page.dart';
import '../profile/settings_screen.dart';
import '../profile/today_page_settings.dart';
import '../quick_voice/quick_voice_controller.dart';
import '../search/search_screen.dart';
import '../quick_voice/speech_page.dart';
import '../tasks/reminder_form_sheet.dart';
import '../tasks/task_detail_screen.dart';
import '../tasks/task_form_screen.dart';
import '../tasks/task_labels.dart';
import '../statistics/statistics_overview_controller.dart';
import '../statistics/statistics_overview_screen.dart';
import '../share/share_sheet.dart';
import '../subscriptions/subscription_sheet.dart';
import '../subscriptions/subscriptions_controller.dart';
import '../subscriptions/subscriptions_screen.dart';
import '../tasks/tasks_controller.dart';
import '../tasks/tasks_format.dart';
import '../tasks/tasks_screen.dart';
import '../weekly_summary/weekly_summary_controller.dart';
import '../weekly_summary/weekly_summary_screen.dart';
import '../workouts/session_screen.dart';
import '../workouts/training_bar.dart';
import '../workouts/workouts_controller.dart';

class JarvisShell extends StatefulWidget {
  const JarvisShell({
    super.key,
    required this.authController,
    this.phoneCalendar = const PhoneCalendar(),
    this.notificationScheduler,
    this.voiceService,
    this.visionPicker,
    this.onQuickVoiceHost,
    this.onSpeak,
  });

  final AuthController authController;
  final PhoneCalendar phoneCalendar;
  final ReminderNotificationScheduler? notificationScheduler;
  final VoiceInteractionService? voiceService;
  final VisionImagePicker? visionPicker;

  /// Receives what answers spoken requests, and null when it goes away.
  final ValueChanged<QuickVoiceHost?>? onQuickVoiceHost;

  /// Listens to a spoken request. Without it, the chat opens instead.
  final VoidCallback? onSpeak;

  @override
  State<JarvisShell> createState() => _JarvisShellState();
}

/// Places of the pages in the main menu.
enum _Tab { today, tasks, chat, habits, finance }

class _JarvisShellState extends State<JarvisShell> {
  _Tab _tab = _Tab.today;
  late HomeController _home;
  late ChatController _chat;
  late TasksController _tasks;
  late HabitsController _habits;
  late ClassesController _classes;
  late WorkoutsController _workouts;
  late NotesController _notes;
  late DebtsController _debts;
  late SubscriptionsController _subscriptions;
  late EventsController _events;
  late PhoneCalendarSync _phoneSync;
  late final AppLifecycleListener _phoneLifecycle;
  late JournalController _journal;
  late HealthController _health;
  late ProfileController _profile;
  late HomeWidgetsSync _homeWidgets;
  late WeeklySummaryController _week;
  late FocusController _focus;
  late GradesController _grades;
  late CardsController _cards;
  late AchievementsController _achievements;
  late StatisticsOverviewController _statistics;
  late AppLock _lock;

  /// Null until the Money page is opened for the first time.
  FinanceController? _finance;
  final GlobalKey<FinanceShellState> _financePage =
      GlobalKey<FinanceShellState>();

  /// The page of each kind that is open above the menu.
  final Map<_PageKind, Route<void>> _pages = <_PageKind, Route<void>>{};
  bool _editingCreated = false;

  /// One shared thing at a time.
  bool _isShowingShare = false;

  /// Counts the notifications that were touched. Only the last one opens.
  int _targetTurn = 0;

  /// The route that holds the menu.
  ModalRoute<Object?>? _route;
  String? _savedLanguage;

  @override
  void initState() {
    super.initState();
    _initTabControllers();
    _phoneLifecycle = AppLifecycleListener(
      onShow: () => _phoneSync.run().ignore(),
    );
    wantedTarget.addListener(_openWantedTarget);
    wantedShare.addListener(_openWantedShare);
    amountsHidden.addListener(_showAmounts);
    hidesNotificationContents.addListener(_resetAlarms);
    chosenAssistantName.addListener(_renameAlarms);
    notificationSounds.addListener(_moveAlarms);
    _repairSounds().ignore();
    weeklySummaryIsWanted.addListener(_openWantedWeek);
    focusIsWanted.addListener(_openWantedFocus);
    cardsAreWanted.addListener(_openWantedCards);
    // The notification may have started the app.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openWantedWeek();
      _openWantedFocus();
      _openWantedCards();
      _openWantedTarget();
      _openWantedShare();
    });
  }

  void _openWantedWeek() {
    if (mounted && weeklySummaryIsWanted.value) {
      weeklySummaryIsWanted.value = false;
      _openLastWeek();
    }
  }

  void _openWantedFocus() {
    if (mounted && focusIsWanted.value) {
      focusIsWanted.value = false;
      _openFocus();
    }
  }

  void _openWantedCards() {
    if (mounted && cardsAreWanted.value) {
      cardsAreWanted.value = false;
      _openCards();
    }
  }

  /// Waits until the app is unlocked, as a message behind the lock is not seen.
  void _openWantedTarget() {
    final target = wantedTarget.value;
    if (mounted &&
        target != null &&
        !LockGate.isShut(_lock, widget.authController)) {
      wantedTarget.value = null;
      _openTarget(target).ignore();
    }
  }

  /// Also waits for the unlock.
  Future<void> _openWantedShare() async {
    final content = wantedShare.value;
    if (!mounted ||
        content == null ||
        _isShowingShare ||
        LockGate.isShut(_lock, widget.authController)) {
      return;
    }
    wantedShare.value = null;
    _isShowingShare = true;
    final notes = _notes;
    final choice = await showShareSheet(
      context,
      content: content,
      apiClient: widget.authController.apiClient,
      notes: notes,
    );
    _isShowingShare = false;
    if (!mounted || !identical(notes, _notes)) {
      return;
    }
    switch (choice) {
      case AskAssistant():
        _chat.fillComposer(
          wordsOf(content),
          photos: [
            for (final image in content.images)
              PickedVisionImage(
                bytes: image,
                mimeType: 'image/jpeg',
                fileName: 'shared.jpg',
              ),
          ],
        );
        _openChat();
      case MakeTask():
        final task = taskOf(content);
        _push(
          TaskFormScreen(
            controller: _tasks,
            title: task.title,
            note: task.note,
          ),
        ).ignore();
      case SavedNote(:final note, :final isComplete):
        if (!isComplete) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                tr(
                  'Saved, but not every picture.',
                  'Tersimpan, tetapi tidak semua gambar.',
                ),
              ),
            ),
          );
        }
        _openNote(note).ignore();
      case RecordMoney(:final draft):
        _recordShared(draft).ignore();
      case null:
        break;
    }
    // Something may have been shared meanwhile.
    _openWantedShare().ignore();
  }

  Future<void> _recordShared(MoneyDraft draft) async {
    _dropFocus();
    final finance = _finance ??= _createFinance();
    if (!finance.hasLoaded) {
      await finance.load();
    }
    if (mounted && identical(finance, _finance)) {
      await showFinanceSheet<void>(
        context,
        (_) => AddEntrySheet(controller: finance, draft: draft),
      );
    }
  }

  Future<void> _openTarget(NotificationTarget wanted) async {
    final turn = ++_targetTurn;
    var target = wanted;
    var isGone = false;

    // Null with [isGone] when the server says so, and without it when the
    // server cannot be asked.
    Future<T?> fetch<T>(Future<T> Function(String id) read) async {
      try {
        return await read(target.id);
      } on ApiException catch (error) {
        isGone = error.statusCode == 404;
      } catch (_) {}
      return null;
    }

    Future<T?> find<T extends Object>(
      T? Function(String id) read, {
      required Future<void> Function() load,
      required bool Function() isLoading,
      required String? Function() error,
    }) async {
      var item = read(target.id);
      if (item == null) {
        do {
          // Another load that started meanwhile ends this one without an answer.
          await load();
          item = read(target.id);
        } while (item == null && isLoading() && turn == _targetTurn);
        isGone = item == null && error() == null;
      }
      return item;
    }

    if (target.kind == TargetKind.reminder) {
      // Without an owner, or set by a version of the app that did not say.
      final reminder =
          _tasks.reminders.where((item) => item.id == target.id).firstOrNull ??
          await fetch(_tasks.fetchReminder);
      target = reminder == null
          ? target
          : LocalReminderNotificationService.targetOf(reminder) ?? target;
    }
    final VoidCallback open;
    switch (target.kind) {
      case TargetKind.reminder:
        // Where one that rang comes first and can be marked as done.
        open = () => _showTasks(TasksTab.reminders);
      case TargetKind.task:
        final task =
            _tasks.taskById(target.id) ?? await fetch(_tasks.fetchTask);
        open = task != null
            ? () => _openFoundTask(task)
            : () => _showTasks(TasksTab.tasks);
      case TargetKind.note:
        final note =
            await fetch(_notes.fetch) ??
            // Its page says why it cannot be read.
            (isGone
                ? null
                : _notes.notes
                      .where((item) => item.id == target.id)
                      .firstOrNull);
        open = note != null
            ? () => _openNote(note)
            : () => _reopen(_PageKind.notes, _openNotes);
      case TargetKind.debt:
        final debt = await find(
          _debts.debtById,
          load: _debts.load,
          isLoading: () => _debts.isLoading,
          error: () => _debts.loadError,
        );
        open = debt != null
            ? () => _openDebt(debt.id)
            : () => _reopen(_PageKind.debts, _openDebts);
      case TargetKind.subscription:
        final subscription = await find(
          _subscriptions.byId,
          load: _subscriptions.load,
          isLoading: () => _subscriptions.isLoading,
          error: () => _subscriptions.loadError,
        );
        open = subscription != null
            ? () => _openSubscription(subscription.id)
            : () => _reopen(_PageKind.subscriptions, _openSubscriptions);
      case TargetKind.event:
        final event = await fetch(_events.fetch);
        // The day of the time that it told, as an activity can repeat.
        final day = event == null || (event.repeat == null)
            ? event?.day
            : dayOf(
                (target.rangAt ?? DateTime.now()).toLocal().add(
                  Duration(minutes: event.remindMinutes ?? 0),
                ),
              );
        open = () => _reopen(_PageKind.calendar, () => _openCalendar(day: day));
      case TargetKind.habit:
        await find(
          _habits.habitById,
          load: _habits.load,
          isLoading: () => _habits.isLoading,
          error: () => _habits.errorMessage,
        );
        open = () => _showHabits(HabitsTab.habits);
      case TargetKind.workout:
        final workout = await find(
          _workouts.workoutById,
          load: _workouts.load,
          isLoading: () => _workouts.isLoading,
          error: () => _workouts.errorMessage,
        );
        open = workout != null
            ? () => _push(
                SessionScreen(
                  controller: _workouts,
                  workout: workout,
                  day: _workouts.today,
                ),
                target: target,
              )
            : () => _showHabits(HabitsTab.workouts);
      case TargetKind.lesson:
        final lesson = await find(
          _classes.classById,
          load: _classes.load,
          isLoading: () => _classes.isLoading,
          error: () => _classes.errorMessage,
        );
        // The reminder of a class after midnight rings on the day before.
        final rang = (target.rangAt ?? DateTime.now()).toLocal();
        final weekday = lesson?.weekday ?? rang.weekday;
        final day = DateTime(
          rang.year,
          rang.month,
          rang.day + (weekday - rang.weekday) % DateTime.daysPerWeek,
        );
        open = () => _reopen(_PageKind.calendar, () => _openCalendar(day: day));
    }
    if (!mounted || turn != _targetTurn || _shownPage == target.encode()) {
      return;
    }
    _dropFocus();
    open();
    if (isGone) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('This no longer exists.', 'Ini sudah tidak ada.')),
        ),
      );
    }
  }

  /// The name of the page on top, for one that shows a single thing.
  String? get _shownPage {
    String? name;
    Navigator.of(context).popUntil((route) {
      name = route.settings.name;
      return true;
    });
    return name;
  }

  /// Opens a page on top that may be open below others.
  void _reopen(_PageKind kind, VoidCallback open) {
    final route = _pages.remove(kind);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
    open();
  }

  void _showTasks(TasksTab tab) {
    _tasks.setTab(tab);
    _showTab(_Tab.tasks);
  }

  void _showHabits(HabitsTab tab) {
    _habits.setTab(tab);
    _showTab(_Tab.habits);
  }

  void _showAmounts() => rebuildTexts(context);

  /// An alarm keeps the text that it was set with.
  void _resetAlarms() {
    _refreshAlarms().ignore();
  }

  /// The name stands in the place of contents that are hidden.
  void _renameAlarms() {
    if (hidesNotificationContents.value) {
      _resetAlarms();
    }
  }

  /// The channels of the old sound go only after the alarms have left them.
  void _moveAlarms() {
    final sounds = widget.authController.sounds;
    if (sounds.isSupported) {
      _refreshAlarms().whenComplete(sounds.removeUnusedChannels).ignore();
    }
  }

  /// Ends a change of the sound that the app did not live to finish.
  Future<void> _repairSounds() async {
    final sounds = widget.authController.sounds;
    if (await sounds.repair() && mounted) {
      await _refreshAlarms();
    }
    await sounds.removeUnusedChannels();
  }

  /// Loads everything that has alarms, which also sets them.
  Future<void> _refreshAlarms() async {
    await Future.wait([
      _refreshToday(),
      _focus.load(),
      _cards.load(),
      _week.refreshAlert(),
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    trainingRoutes.menu = _route;
  }

  void _initTabControllers() {
    final auth = widget.authController;
    final scheduler =
        widget.notificationScheduler ?? auth.notificationScheduler;
    _lock = auth.appLock
      ..addListener(_openWantedTarget)
      ..addListener(_openWantedShare);
    late final HomeController home;
    late final TasksController tasks;
    late final HabitsController habits;
    late final ClassesController classes;
    late final WorkoutsController workouts;
    final focus = FocusController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
    );
    final grades = GradesController(apiClient: auth.apiClient);
    final cards = CardsController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
    );
    home = HomeController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: _reloadChanged,
    );
    tasks = TasksController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
      onWorkspaceMutated: () => home.load(),
      classCourses: () => classes.courses,
      homeWidgets: auth.homeWidgets,
    );
    habits = HabitsController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
    );
    classes = ClassesController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
      taskCourses: () => tasks.courses,
    );
    workouts = WorkoutsController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
    );
    final week = WeeklySummaryController(
      apiClient: auth.apiClient,
      notificationScheduler: scheduler,
    );
    // Loaded when the page of the notes opens.
    final notes = NotesController(apiClient: auth.apiClient);
    void reloadMoney() {
      home.load();
      _finance?.refresh();
    }

    // Loaded when the page of the debts opens.
    final debts = DebtsController(
      apiClient: auth.apiClient,
      onMoneyMoved: reloadMoney,
      onRemindersChanged: () {
        // One that was paid no longer rings.
        if (tasks.reminders.any((reminder) => reminder.debtId != null)) {
          tasks.load();
        }
      },
    );
    final subscriptions = SubscriptionsController(
      apiClient: auth.apiClient,
      onMoneyMoved: reloadMoney,
      onRemindersChanged: tasks.load,
    );
    final phoneSync = PhoneCalendarSync(
      apiClient: auth.apiClient,
      phone: widget.phoneCalendar,
    );
    _phoneSync = phoneSync;
    // What the calendar changed here moves reminders, too.
    phoneSync.addListener(() {
      home.load();
      tasks.load();
    });
    final profile = ProfileController(
      apiClient: auth.apiClient,
      onWorkspaceMutated: () => home.load(),
      phone: widget.phoneCalendar,
      onPhoneCalendarConnected: phoneSync.run,
    );
    final chat = ChatController(
      apiClient: auth.apiClient,
      voiceService: widget.voiceService,
      visionPicker: widget.visionPicker,
      preferredLanguageGetter: () => profile.preferences?.language ?? 'id',
      onWorkspaceMutated: () {
        home.load();
        _reloadChanged();
        phoneSync.run().ignore();
      },
    );
    _home = home;
    _chat = chat;
    _tasks = tasks;
    _habits = habits;
    _classes = classes;
    _workouts = workouts;
    _notes = notes;
    _debts = debts;
    _subscriptions = subscriptions;
    _events = EventsController(
      apiClient: auth.apiClient,
      onChanged: () {
        home.load();
        // Its reminder may ring at another time.
        tasks.load();
        phoneSync.run().ignore();
      },
    );
    _events.hasReadOnlyLink = () => profile.integrations.any(
      (item) =>
          item.provider == 'google_calendar' &&
          item.connection?.authType == 'ics_url',
    );
    _events.onUsePhoneCalendar = () =>
        _push(ConnectionsPage(controller: profile));
    _journal = JournalController(apiClient: auth.apiClient);
    _health = HealthController(apiClient: auth.apiClient);
    _profile = profile;
    _week = week;
    _focus = focus;
    _grades = grades;
    _cards = cards;
    _achievements = AchievementsController(
      apiClient: widget.authController.apiClient,
    );
    _statistics = StatisticsOverviewController(apiClient: auth.apiClient);
    profile.addListener(_rememberLanguage);
    profile.addListener(_usePreferences);
    _homeWidgets = HomeWidgetsSync(
      auth: auth,
      tasks: tasks,
      classes: classes,
      workouts: workouts,
      onOpenPage: _openTouched,
    );
    profile.addListener(_useTimezone);
    // Before a page listens, because these notify while the shell is built.
    home.load();
    tasks.load();
    habits.load();
    classes.load();
    workouts.load();
    // Sets the alarm of a session that runs.
    focus.load();
    // Plans the reminder of the next days.
    cards.load();
    profile.load();
    phoneSync.run().ignore();
    widget.onQuickVoiceHost?.call(
      QuickVoiceHost(
        chat: chat,
        saveTask: tasks.createSpokenTask,
        openChat: _openChat,
        showConversation: (id) {
          _openChat();
          chat.showConversation(id);
        },
        refresh: () {
          home.load();
          _reloadChanged();
          chat.refresh();
        },
      ),
    );
  }

  /// Reloads what the assistant may have changed, with the alarms and widgets
  /// that follow from it. Pages that load only when they open come last.
  void _reloadChanged() {
    _tasks.load();
    _habits.load();
    _classes.load();
    _workouts.load();
    _focus.load();
    _cards.load();
    if (_grades.grades != null) {
      _grades.load();
    }
    if (_notes.hasLoaded) {
      _notes.load();
    }
    _finance?.refresh();
    _debts.reload();
    _subscriptions.reload();
    _journal.reload();
    _health.reload();
  }

  /// The next spoken request may come before the server has answered.
  void _rememberLanguage() {
    final language = _profile.preferences?.language;
    if (language == null || language == _savedLanguage) {
      return;
    }
    _savedLanguage = language;
    widget.authController.apiClient.storage.writeLanguage(language).ignore();
  }

  void _usePreferences() {
    final preferences = _profile.preferences;
    if (preferences != null) {
      widget.authController.usePreferences(preferences);
    }
  }

  /// Sets the alarm of the weekly summary, whose page may never be opened.
  void _useTimezone() {
    final timezone = _profile.preferences?.timezone;
    if (timezone != null) {
      _week.useTimezone(timezone).ignore();
    }
  }

  void _openChat() {
    _closePages();
    setState(() => _tab = _Tab.chat);
  }

  void _disposeTabControllers() {
    widget.onQuickVoiceHost?.call(null);
    _targetTurn++;
    _lock.removeListener(_openWantedTarget);
    _lock.removeListener(_openWantedShare);
    _homeWidgets.dispose();
    final controllers = <ChangeNotifier>[
      _home,
      _chat,
      _tasks,
      _habits,
      _classes,
      _workouts,
      _notes,
      _debts,
      _subscriptions,
      _events,
      _phoneSync,
      _journal,
      _health,
      _profile,
      _week,
      _focus,
      _grades,
      _cards,
      _achievements,
      _statistics,
      ?_finance,
    ];
    _finance = null;
    _pages.clear();
    final route = _route;
    // Open pages still use the controllers while this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route != null) {
        _removePagesAbove(route);
      }
      for (final controller in controllers) {
        controller.dispose();
      }
    });
  }

  /// Takes the pages away at once: one that slides out would be built again.
  void _removePagesAbove(ModalRoute<Object?> route) {
    final navigator = route.navigator;
    while (navigator != null && route.isActive && !route.isCurrent) {
      late Route<Object?> top;
      navigator.popUntil((other) {
        top = other;
        return true;
      });
      navigator.removeRoute(top);
    }
  }

  @override
  void didUpdateWidget(covariant JarvisShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.authController != widget.authController ||
        oldWidget.notificationScheduler != widget.notificationScheduler ||
        oldWidget.voiceService != widget.voiceService ||
        oldWidget.visionPicker != widget.visionPicker) {
      _disposeTabControllers();
      _initTabControllers();
    }
  }

  @override
  void dispose() {
    wantedTarget.removeListener(_openWantedTarget);
    wantedShare.removeListener(_openWantedShare);
    amountsHidden.removeListener(_showAmounts);
    hidesNotificationContents.removeListener(_resetAlarms);
    chosenAssistantName.removeListener(_renameAlarms);
    notificationSounds.removeListener(_moveAlarms);
    weeklySummaryIsWanted.removeListener(_openWantedWeek);
    focusIsWanted.removeListener(_openWantedFocus);
    cardsAreWanted.removeListener(_openWantedCards);
    _phoneLifecycle.dispose();
    _disposeTabControllers();
    super.dispose();
  }

  void _ask(String prompt) {
    _openChat();
    _chat.sendMessage(prompt);
  }

  void _scanReceipt(VisionImageSource source) {
    _openChat();
    _chat.scanReceipt(source);
  }

  /// Reloads what the start page shows, which also updates the alarms.
  Future<void> _refreshToday() async {
    await Future.wait<void>([
      _home.load(),
      _tasks.load(),
      _habits.load(),
      _classes.load(),
      _workouts.load(),
    ]);
  }

  /// [target] names the one thing that the page shows.
  Future<void> _push(Widget page, {NotificationTarget? target}) {
    _dropFocus();
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => page,
        settings: RouteSettings(name: target?.encode()),
      ),
    );
  }

  Future<void> _openTask(TaskItem task) => _push(
    TaskDetailScreen(controller: _tasks, task: task),
    target: NotificationTarget(TargetKind.task, task.id),
  );

  /// To-dos and steps have no page of their own to read.
  Future<void> _openFoundTask(TaskItem task) =>
      task.kind == 'task' && task.parentTaskId == null
      ? _openTask(task)
      : _push(
          TaskFormScreen(controller: _tasks, task: task),
          target: NotificationTarget(TargetKind.task, task.id),
        );

  void _openNotes() => _openPage(
    _PageKind.notes,
    (_) => NotesScreen(
      controller: _notes,
      onOpenNote: _openNote,
      onSearch: () => _push(_buildSearch(SearchKind.notes)),
      onDeleted: (ids) {
        // Their reminders went with them, and the alarms have to go too.
        if (_tasks.reminders.any((item) => ids.contains(item.noteId))) {
          _tasks.load().ignore();
        }
      },
    ),
  );

  Future<void> _openNote(NoteItem? note, {String? course}) {
    if (_grades.grades == null) {
      // For the courses to choose from.
      _grades.load().ignore();
    }
    return _push(
      NoteScreen(
        controller: _notes,
        tasksController: _tasks,
        courses: () => [
          ..._classes.courseChoices,
          for (final grade in _grades.courses) grade.course,
        ],
        onOpenAiSettings: _openAiSettings,
        onMakeCards: _makeCards,
        picker: widget.visionPicker,
        note: note,
        course: course,
      ),
      target: note == null
          ? null
          : NotificationTarget(TargetKind.note, note.id),
    );
  }

  Future<void> _openGrade(String id) async {
    _dropFocus();
    final grades = _grades;
    if (grades.gradeById(id) == null) {
      await grades.load();
    }
    if (!mounted || !identical(grades, _grades)) {
      return;
    }
    final grade = grades.gradeById(id);
    if (grade == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            grades.errorMessage ??
                tr('This no longer exists.', 'Ini sudah tidak ada.'),
          ),
        ),
      );
      return;
    }
    await _push(
      GradeFormScreen(
        controller: grades,
        grade: grade,
        courses: _classes.courseChoices,
        semesters: _classes.semesters,
      ),
    );
  }

  /// The debts can also move money in the wallets and set a reminder.
  DebtTools get _debtTools =>
      (debts: _debts, finance: _finance ??= _createFinance(), tasks: _tasks);

  void _openDebts() =>
      _openPage(_PageKind.debts, (_) => DebtsScreen(tools: _debtTools));

  Future<void> _openDebt(String id) async {
    _dropFocus();
    final debts = _debts;
    if (debts.debtById(id) == null) {
      await debts.load();
    }
    if (mounted && identical(debts, _debts)) {
      await _push(
        DebtDetailScreen(tools: _debtTools, debtId: id),
        target: NotificationTarget(TargetKind.debt, id),
      );
    }
  }

  /// A subscription is paid from a wallet.
  SubscriptionTools get _subscriptionTools =>
      (subscriptions: _subscriptions, finance: _finance ??= _createFinance());

  void _openAppLock() => _openPage(
    _PageKind.appLock,
    (_) => AppLockPage(authController: widget.authController),
  );

  void _openHealth() => _openPage(_PageKind.health, (_) => _buildHealth());

  Widget _buildHealth() => HealthScreen(controller: _health);

  void _openJournal() =>
      _openPage(_PageKind.journal, (_) => _buildJournal(null));

  Widget _buildJournal(DateTime? day) =>
      JournalScreen(controller: _journal, day: day, onSearch: _openSearch);

  void _openSubscriptions() => _openPage(
    _PageKind.subscriptions,
    (_) => SubscriptionsScreen(tools: _subscriptionTools),
  );

  Future<void> _openSubscription(String id) async {
    _dropFocus();
    final subscriptions = _subscriptions;
    if (subscriptions.byId(id) == null) {
      await subscriptions.load();
    }
    final tools = _subscriptionTools;
    if (!tools.finance.hasLoaded && !tools.finance.isLoading) {
      tools.finance.load().ignore();
    }
    if (mounted && identical(subscriptions, _subscriptions)) {
      await _push(
        SubscriptionScreen(tools: tools, id: id),
        target: NotificationTarget(TargetKind.subscription, id),
      );
    }
  }

  Future<void> _openEvent(String id) async {
    final events = _events;
    try {
      final item = await events.fetch(id);
      if (mounted && identical(events, _events)) {
        await openEventForm(context, events, item: item);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ApiException ? error.message : error.toString(),
            ),
          ),
        );
      }
    }
  }

  void _openSearch() => _openPage(_PageKind.search, (_) => _buildSearch(null));

  Widget _buildSearch(SearchKind? kind) => SearchScreen(
    apiClient: widget.authController.apiClient,
    kind: kind,
    onOpenTask: _openFoundTask,
    onOpenNote: _openNote,
    onOpenDeck: (deck) => _push(
      DeckScreen(controller: _cards, courses: _courseChoices, deck: deck),
    ),
    onOpenCard: (card, deckId) =>
        _push(CardFormScreen(controller: _cards, deckId: deckId, card: card)),
    onOpenEvent: (item) => openEventForm(context, _events, item: item),
    onOpenClass: (item) => openClassForm(context, _classes, item: item),
    onOpenGrade: _openGrade,
    onOpenTransaction: _openTransaction,
    onOpenDebt: _openDebt,
    onOpenSubscription: _openSubscription,
    onOpenJournal: (day) => _push(_buildJournal(day)),
    onOpenHealth: () => _push(_buildHealth()),
    onOpenHabit: (habit) =>
        _push(HabitDetailScreen(controller: _habits, habitId: habit.id)),
  );

  Future<void> _openTransaction(FinanceTransactionItem transaction) async {
    _dropFocus();
    final finance = _finance ??= _createFinance();
    if (!finance.hasLoaded) {
      // The form shows the wallet and the category by name.
      await finance.load();
    }
    if (mounted && identical(finance, _finance)) {
      await showFinanceSheet<void>(
        context,
        (_) => AddEntrySheet(controller: finance, transaction: transaction),
      );
    }
  }

  /// Opens what the user touched on the home screen, such as `task/<id>`.
  Future<void> _openTouched(String page) async {
    final tasks = _tasks;
    final taskId = page.startsWith('task/') ? page.substring(5) : null;
    _closePages();
    switch (page) {
      case 'todos':
        tasks.setTab(TasksTab.todos);
        _select(_Tab.tasks);
      case 'workouts':
        _habits.setTab(HabitsTab.workouts);
        _select(_Tab.habits);
      default:
        if (taskId != null) {
          tasks.setTab(TasksTab.tasks);
        }
        _select(taskId == null ? _Tab.today : _Tab.tasks);
    }
    if (taskId != null && tasks.taskById(taskId) == null) {
      await tasks.load();
    }
    if (page != 'classes' && taskId == null) {
      return;
    }
    // After the pages above the menu are closed.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !identical(tasks, _tasks)) {
          return;
        }
        final task = taskId == null ? null : tasks.taskById(taskId);
        if (task != null) {
          _openTask(task);
        } else if (page == 'classes') {
          openClasses(context, _classes);
        }
      })
      ..ensureVisualUpdate();
  }

  /// Opens the edit form for what an executed action created, filled with the
  /// newest version on the server.
  Future<void> _editCreated(String proposalId, CreatedItem item) async {
    final auth = widget.authController;
    final tasks = _tasks;
    if (_editingCreated) {
      return;
    }
    final scheduler =
        widget.notificationScheduler ?? auth.notificationScheduler;
    final epoch = scheduler.lifecycleEpoch;
    final phase = auth.phase;
    // True once the user signed out or this screen went away.
    bool isStale() =>
        !mounted ||
        !identical(tasks, _tasks) ||
        scheduler.lifecycleEpoch != epoch ||
        auth.phase != phase;
    void report(String message) {
      if (!isStale()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    }

    void rename(String title) {
      if (!isStale()) {
        _chat.renameCreatedItem(proposalId, title);
      }
    }

    _editingCreated = true;
    try {
      final isTask = item.kind == CreatedKind.task;
      final Widget form = isTask
          ? TaskFormScreen(
              controller: tasks,
              task: await tasks.fetchTask(item.id),
              onSaved: (task) => rename(task.title),
            )
          : ReminderFormSheet(
              controller: tasks,
              reminder: await tasks.fetchReminder(item.id),
              onSaved: (reminder) => rename(reminder.title),
            );
      if (!mounted || isStale()) {
        return;
      }
      _dropFocus();
      if (isTask) {
        await Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => form));
      } else {
        await showTasksSheet(context, form);
      }
    } on ApiException catch (e) {
      report(
        e.statusCode == 404
            ? tr('This no longer exists.', 'Ini sudah tidak ada.')
            : e.message,
      );
    } catch (e) {
      report(e.toString());
    } finally {
      _editingCreated = false;
    }
  }

  void _openFinance(FinanceEntryPoint entry) {
    _closePages();
    _select(_Tab.finance);
    // The page is built with this frame when it was never open before.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _financePage.currentState?.open(entry),
    );
  }

  void _openCalendar({DateTime? day}) => _openPage(
    _PageKind.calendar,
    (_) => CalendarWeekScreen(
      apiClient: widget.authController.apiClient,
      // Classes that exist are always shown.
      classesController: _showsClassHint || _classes.classes.isNotEmpty
          ? _classes
          : null,
      eventsController: _events,
      phoneSync: _phoneSync,
      tasksController: _tasks,
      onOpenTask: _openTask,
      day: day,
    ),
  );

  void _openSettings() => _openPage(
    _PageKind.settings,
    (_) => SettingsScreen(
      controller: _profile,
      authController: widget.authController,
      onOpenOverview: _openOverview,
      onOpenWeek: _openPresentWeek,
      onOpenAchievements: _openAchievements,
    ),
  );

  void _openFeatures() => _openPage(
    _PageKind.features,
    (_) => ListenableBuilder(
      listenable: widget.authController,
      builder: (_, _) => AllFeaturesScreen(
        features: _features,
        search: SearchBox(onTap: _openSearch),
        hidden: widget.authController.hiddenFeatures,
        onHide: widget.authController.setFeatureHidden,
      ),
    ),
  );

  /// What the page with all features lists. A feature takes one entry.
  List<AppFeature> get _features => [
    AppFeature(
      id: 'tasks',
      group: FeatureGroup.daily,
      icon: LucideIcons.listChecks,
      hue: JarvisHue.orange,
      name: tr('Plan', 'Rencana'),
      open: () => _showTab(_Tab.tasks),
    ),
    AppFeature(
      id: 'calendar',
      group: FeatureGroup.daily,
      icon: LucideIcons.calendarDays,
      hue: JarvisHue.cyan,
      name: tr('Schedule', 'Jadwal'),
      open: _openCalendar,
    ),
    AppFeature(
      id: 'notes',
      group: FeatureGroup.daily,
      icon: LucideIcons.notebookPen,
      hue: JarvisHue.green,
      name: tr('Notes', 'Catatan'),
      open: _openNotes,
    ),
    AppFeature(
      id: 'focus',
      group: FeatureGroup.daily,
      icon: LucideIcons.timer,
      hue: JarvisHue.blue,
      name: tr('Focus', 'Fokus'),
      open: _openFocus,
    ),
    AppFeature(
      id: 'classes',
      group: FeatureGroup.academic,
      icon: LucideIcons.school,
      hue: JarvisHue.blue,
      name: tr('Classes', 'Kelas'),
      open: () => openClasses(context, _classes),
    ),
    AppFeature(
      id: 'grades',
      group: FeatureGroup.academic,
      icon: LucideIcons.graduationCap,
      hue: JarvisHue.orange,
      name: tr('Grades', 'Nilai'),
      open: _openGrades,
    ),
    AppFeature(
      id: 'cards',
      group: FeatureGroup.academic,
      icon: LucideIcons.layers,
      hue: JarvisHue.violet,
      name: tr('Flash cards', 'Kartu hafalan'),
      open: _openCards,
    ),
    AppFeature(
      id: 'finance',
      group: FeatureGroup.money,
      icon: LucideIcons.wallet,
      hue: JarvisHue.green,
      name: tr('Money', 'Keuangan'),
      open: () => _showTab(_Tab.finance),
    ),
    AppFeature(
      id: 'debts',
      group: FeatureGroup.money,
      icon: LucideIcons.handCoins,
      hue: JarvisHue.orange,
      name: tr('Debts', 'Utang'),
      open: _openDebts,
    ),
    AppFeature(
      id: 'subscriptions',
      group: FeatureGroup.money,
      icon: LucideIcons.calendarSync,
      hue: JarvisHue.violet,
      name: tr('Subscriptions', 'Langganan'),
      open: _openSubscriptions,
    ),
    AppFeature(
      id: 'habits',
      group: FeatureGroup.self,
      icon: LucideIcons.repeat,
      hue: JarvisHue.green,
      name: tr('Habits', 'Kebiasaan'),
      open: () => _showHabits(HabitsTab.habits),
    ),
    AppFeature(
      id: 'workouts',
      group: FeatureGroup.self,
      icon: LucideIcons.dumbbell,
      hue: JarvisHue.violet,
      name: tr('Workouts', 'Olahraga'),
      open: () => _showHabits(HabitsTab.workouts),
    ),
    AppFeature(
      id: 'journal',
      group: FeatureGroup.self,
      icon: LucideIcons.bookHeart,
      hue: JarvisHue.orange,
      name: tr('Journal', 'Jurnal'),
      open: _openJournal,
    ),
    AppFeature(
      id: 'health',
      group: FeatureGroup.self,
      icon: LucideIcons.heartPulse,
      hue: JarvisHue.cyan,
      name: tr('Health', 'Kesehatan'),
      open: _openHealth,
    ),
    AppFeature(
      id: 'lock',
      group: FeatureGroup.self,
      icon: LucideIcons.lockKeyhole,
      hue: JarvisHue.grey,
      name: tr('App lock', 'Kunci'),
      open: _openAppLock,
    ),
    AppFeature(
      id: 'week',
      group: FeatureGroup.results,
      icon: LucideIcons.calendarCheck,
      hue: JarvisHue.blue,
      name: tr('Your week', 'Minggu Anda'),
      open: _openPresentWeek,
    ),
    AppFeature(
      id: 'alarms',
      group: FeatureGroup.results,
      icon: LucideIcons.bell,
      hue: JarvisHue.orange,
      name: tr('Reminders', 'Pengingat'),
      open: _openAlarms,
    ),
    AppFeature(
      id: 'achievements',
      group: FeatureGroup.results,
      icon: LucideIcons.trophy,
      hue: JarvisHue.green,
      name: tr('Achievements', 'Pencapaian'),
      open: _openAchievements,
    ),
    AppFeature(
      id: 'statistics',
      group: FeatureGroup.results,
      icon: LucideIcons.chartSpline,
      hue: JarvisHue.violet,
      name: tr('Statistics', 'Statistik'),
      open: _openStatistics,
    ),
  ];

  void _showTab(_Tab tab) {
    _closePages();
    _select(tab);
  }

  void _openCards() {
    if (_grades.grades == null) {
      // For the courses to choose from.
      _grades.load().ignore();
    }
    _openPage(
      _PageKind.cards,
      (_) => DecksScreen(controller: _cards, courses: _courseChoices),
    );
  }

  Future<void> _makeCards(String noteId, String name, String? course) => _push(
    SuggestedCardsScreen(
      controller: _cards,
      noteId: noteId,
      noteName: name,
      course: course,
      onOpenAiSettings: _openAiSettings,
    ),
  );

  List<String> _courseChoices() => distinctCourses([
    ..._classes.courseChoices,
    for (final grade in _grades.courses) grade.course,
  ]);

  void _openAlarms() {
    final auth = widget.authController;
    _openPage(
      _PageKind.alarms,
      (_) => AlarmsScreen(
        scheduler: widget.notificationScheduler ?? auth.notificationScheduler,
        sources: AlarmSources(
          tasks: _tasks,
          habits: _habits,
          classes: _classes,
          workouts: _workouts,
          week: _week,
          home: _home,
          cards: _cards,
          subscriptions: _subscriptions,
          profile: _profile,
          ringsForRoutines: auth.isOnDevice,
          onOpenFocus: _openFocus,
          onOpenWeek: _openPresentWeek,
          onOpenCards: _openCards,
          onOpenDebt: _openDebt,
          onOpenSubscription: _openSubscription,
          onOpenEvent: _openEvent,
        ),
        onRefresh: () async {
          await _refreshAlarms();
          if (_tasks.reminders.any((item) => item.recurringId != null)) {
            // They hold the switch of their reminders.
            await _subscriptions.load();
          }
        },
      ),
    );
  }

  /// The class schedule is part of the schedule.
  bool get _showsClassHint =>
      !widget.authController.hiddenFeatures.contains('classes');

  void _openFocus() => _openPage(
    _PageKind.focus,
    (_) => FocusScreen(
      controller: _focus,
      tasks: () => [
        for (final task in _tasks.tasks)
          if (task.parentTaskId == null && isOpen(task)) task,
      ],
      courses: () => _classes.courseChoices,
      showsClassHint: _showsClassHint,
    ),
  );

  void _openGrades() => _openPage(
    _PageKind.grades,
    (_) => GradesScreen(
      controller: _grades,
      courses: () => _classes.courseChoices,
      semesters: () => _classes.semesters,
      presentSemester: () => _classes.presentSemester,
    ),
  );

  void _openPresentWeek() {
    _week.showPresentWeek().ignore();
    _openWeek();
  }

  void _openLastWeek() {
    _week.showLastWeek().ignore();
    _openWeek();
  }

  void _openAchievements() => _openPage(
    _PageKind.achievements,
    (_) => AchievementsScreen(
      controller: _achievements,
      courses: () => _classes.courseChoices,
    ),
  );

  void _openStatistics() => _openPage(
    _PageKind.statistics,
    (_) => StatisticsOverviewScreen(
      controller: _statistics,
      onAsk: _ask,
      showsClassHint: _showsClassHint,
    ),
  );

  void _openWeek() =>
      _openPage(_PageKind.week, (_) => WeeklySummaryScreen(controller: _week));

  void _openAiSettings() =>
      _openPage(_PageKind.aiModel, (_) => AiModelPage(controller: _profile));

  void _openOverview() => _openPage(
    _PageKind.overview,
    (_) => OverviewScreen(
      controller: _home,
      onScanReceipt: _scanReceipt,
      onOpenFinance: _openFinance,
    ),
  );

  /// Opens a page above the menu, unless it is open already.
  void _openPage(_PageKind kind, WidgetBuilder builder) {
    if (_pages.containsKey(kind)) {
      return;
    }
    final route = MaterialPageRoute<void>(builder: builder);
    _pages[kind] = route;
    _dropFocus();
    Navigator.of(context).push(route);
    route.completed.whenComplete(() {
      if (identical(_pages[kind], route)) {
        _pages.remove(kind);
      }
    });
  }

  /// Forgets the focused field, which would open the keyboard again when the
  /// user comes back to this screen.
  void _dropFocus() => FocusManager.instance.primaryFocus?.unfocus();

  void _leaveChat() {
    if (_tab == _Tab.chat) {
      _chat.endSpokenTurn();
    }
  }

  /// Closes everything above the menu. It belongs to the session, which can go
  /// away while a page or a sheet is open.
  void _closePages() {
    _pages.clear();
    final route = _route;
    if (route == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) {
        route.navigator?.popUntil((other) => identical(other, route));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    // Back leads to the start page first, and leaves the app from there.
    return PopScope(
      canPop: _tab == _Tab.today,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _select(_Tab.today);
        }
      },
      child: Scaffold(
        body: Column(
          children: [
            Expanded(
              child: IndexedStack(
                index: _tab.index,
                children: [
                  TodayScreen(
                    isShown: _tab == _Tab.today,
                    arrangement: widget.authController.todayArrangement,
                    onOpenMoney: () => _select(_Tab.finance),
                    onOpenPageSettings: () => openSettingsPage(
                      context,
                      TodayPageSettings(authController: widget.authController),
                    ),
                    controller: _home,
                    tasksController: _tasks,
                    habitsController: _habits,
                    classesController: _classes,
                    workoutsController: _workouts,
                    onRefresh: _refreshToday,
                    onAsk: _ask,
                    onSpeak: widget.onSpeak ?? _openChat,
                    onOpenFeatures: _openFeatures,
                    onOpenSettings: _openSettings,
                    onOpenAiSettings: _openAiSettings,
                    onOpenCalendar: _openCalendar,
                    onOpenEvent: (item) =>
                        openEventForm(context, _events, item: item),
                    onOpenTask: _openTask,
                    onOpenTodos: () {
                      _tasks.setTab(TasksTab.todos);
                      _select(_Tab.tasks);
                    },
                    onOpenHabits: () {
                      _habits.setTab(HabitsTab.habits);
                      _select(_Tab.habits);
                    },
                    showsClassHint: _showsClassHint,
                    onOpenWeek: _openLastWeek,
                  ),
                  TasksScreen(
                    controller: _tasks,
                    habitsController: _habits,
                    isShown: _tab == _Tab.tasks,
                  ),
                  ChatScreen(
                    controller: _chat,
                    onOpenAiSettings: _openAiSettings,
                    onEditCreated: _editCreated,
                    onOpenSpeech: () =>
                        _push(SpeechPage(storage: _chat.storage)),
                  ),
                  HabitsScreen(
                    controller: _habits,
                    workoutsController: _workouts,
                  ),
                  if (_finance case final finance?)
                    FinanceShell(
                      key: _financePage,
                      controller: finance,
                      initialEntry: FinanceEntryPoint.summary,
                      onHideAmounts: widget.authController.setHideAmounts,
                    )
                  else
                    const SizedBox.shrink(),
                ],
              ),
            ),
            BackupNotice(authController: widget.authController),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TrainingBar(
              runner: _workouts.runner,
              onOpen: () => trainingRoutes.open(_workouts.runner),
            ),
            MediaQuery.withClampedTextScaling(
          // Five names side by side; on a narrow screen larger ones would break.
          maxScaleFactor: MediaQuery.sizeOf(context).width < 380 ? 1 : 1.15,
          child: NavigationBar(
            height: JarvisSpacing.navBarHeight,
            backgroundColor: tokens.bgNav,
            selectedIndex: _tab.index,
            onDestinationSelected: (index) => _select(_Tab.values[index]),
            destinations: [
              NavigationDestination(
                key: const Key('nav_today'),
                icon: const Icon(LucideIcons.house),
                label: tr('Home', 'Beranda'),
              ),
              NavigationDestination(
                key: const Key('nav_tasks'),
                icon: const Icon(LucideIcons.listChecks),
                label: tr('Plan', 'Rencana'),
              ),
              // The name is as long as the user wants.
              DefaultTextStyle.merge(
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: NavigationDestination(
                  key: const Key('nav_chat'),
                  icon: Container(
                    width: 44,
                    height: 32,
                    decoration: BoxDecoration(
                      color: tokens.brandAccent,
                      borderRadius: BorderRadius.circular(JarvisRadii.input),
                    ),
                    child: Icon(
                      LucideIcons.messageCircle,
                      size: 20,
                      color: tokens.brandOnAccent,
                    ),
                  ),
                  label: assistantName,
                ),
              ),
              NavigationDestination(
                key: const Key('nav_habits'),
                icon: const Icon(LucideIcons.repeat),
                label: tr('Habits', 'Kebiasaan'),
              ),
              NavigationDestination(
                key: const Key('nav_finance'),
                icon: const Icon(LucideIcons.wallet),
                label: tr('Money', 'Keuangan'),
              ),
            ],
          ),
        ),
          ],
        ),
      ),
    );
  }

  FinanceController _createFinance() => FinanceController(
    apiClient: widget.authController.apiClient,
    onWorkspaceMutated: () => _home.load(),
  );

  void _select(_Tab tab) {
    if (tab == _Tab.finance) {
      final finance = _finance;
      if (finance != null) {
        finance.refresh();
      } else {
        _finance = _createFinance();
      }
    }
    if (tab != _Tab.chat) {
      _leaveChat();
    }
    _dropFocus();
    setState(() => _tab = tab);
  }
}

enum _PageKind {
  calendar,
  settings,
  aiModel,
  overview,
  week,
  features,
  focus,
  grades,
  notes,
  search,
  debts,
  subscriptions,
  appLock,
  health,
  journal,
  alarms,
  cards,
  achievements,
  statistics,
}
