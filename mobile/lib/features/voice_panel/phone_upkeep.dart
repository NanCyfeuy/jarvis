import '../auth/auth_controller.dart';
import '../cards/cards_controller.dart';
import '../classes/classes_controller.dart';
import '../focus/focus_controller.dart';
import '../habits/habits_controller.dart';
import '../home_widgets/home_widgets_sync.dart';
import '../tasks/tasks_controller.dart';
import '../workouts/workouts_controller.dart';

/// Brings the alarms and the widgets of the phone up to date after a change
/// while the app itself may be closed. Loading does both, as in the app.
class PhoneUpkeep {
  PhoneUpkeep(AuthController auth) : _auth = auth {
    final apiClient = auth.apiClient;
    final scheduler = auth.notificationScheduler;
    tasks = TasksController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
      homeWidgets: auth.homeWidgets,
    );
    _classes = ClassesController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
    );
    _workouts = WorkoutsController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
    );
    _habits = HabitsController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
    );
    _focus = FocusController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
    );
    _cards = CardsController(
      apiClient: apiClient,
      notificationScheduler: scheduler,
    );
    _widgets = HomeWidgetsSync(
      auth: auth,
      tasks: tasks,
      classes: _classes,
      workouts: _workouts,
      onOpenPage: (_) {},
    );
  }

  final AuthController _auth;
  late final TasksController tasks;
  late final ClassesController _classes;
  late final WorkoutsController _workouts;
  late final HabitsController _habits;
  late final FocusController _focus;
  late final CardsController _cards;
  late final HomeWidgetsSync _widgets;

  bool _isDue = false;
  Future<void>? _work;

  /// Several changes in a row need the whole work only once more.
  void start() {
    _isDue = true;
    _work ??= _run();
  }

  Future<void> _run() async {
    while (_isDue) {
      _isDue = false;
      try {
        await Future.wait([
          // Also the reminders of notes, debts and subscriptions.
          tasks.load(),
          _classes.load(),
          _workouts.load(),
          _habits.load(),
          _focus.load(),
          _cards.load(),
        ]);
        // A routine may have been made or changed.
        await _auth.prepareForBackground();
      } catch (_) {
        // The app does all of it again when it opens.
      }
    }
    _work = null;
  }

  /// Ends when nothing is left to do.
  Future<void> get isDone => _work ?? Future.value();

  void dispose() {
    _widgets.dispose();
    for (final controller in [
      tasks,
      _classes,
      _workouts,
      _habits,
      _focus,
      _cards,
    ]) {
      controller.dispose();
    }
  }
}
