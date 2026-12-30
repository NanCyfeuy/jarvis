import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/assistant_name.dart';
import '../../core/device/home_widgets.dart';
import '../../core/l10n.dart';
import '../auth/auth_controller.dart';
import '../classes/classes_controller.dart';
import '../tasks/tasks_controller.dart';
import '../workouts/workouts_controller.dart';
import 'home_widget_snapshot.dart';

/// Tells the widgets on the home screen what changed in the app, and the app
/// what the user touched there.
class HomeWidgetsSync {
  HomeWidgetsSync({
    required AuthController auth,
    required TasksController tasks,
    required ClassesController classes,
    required WorkoutsController workouts,
    required ValueChanged<String> onOpenPage,
  }) : _auth = auth,
       _tasks = tasks,
       _classes = classes,
       _workouts = workouts,
       _onOpenPage = onOpenPage {
    _sources.addListener(_plan);
    _widgets.listen(_readTouches);
    _lifecycle = AppLifecycleListener(onResume: _readTouches);
    _readTouches();
  }

  final AuthController _auth;
  final TasksController _tasks;
  final ClassesController _classes;
  final WorkoutsController _workouts;
  final ValueChanged<String> _onOpenPage;
  late final Listenable _sources = Listenable.merge([
    _auth,
    _tasks,
    _classes,
    _workouts,
    appLanguage,
    chosenAssistantName,
  ]);
  late final AppLifecycleListener _lifecycle;
  String? _shown;
  bool _isPlanned = false;
  bool _isDisposed = false;

  HomeWidgets get _widgets => _auth.homeWidgets;

  void dispose() {
    _isDisposed = true;
    _sources.removeListener(_plan);
    _widgets.stopListening();
    _lifecycle.dispose();
  }

  /// Several changes at once lead to one snapshot.
  void _plan() {
    if (!_isPlanned) {
      _isPlanned = true;
      scheduleMicrotask(() {
        _isPlanned = false;
        _show();
      });
    }
  }

  void _show() {
    // A part that was never loaded would look empty.
    if (_isDisposed ||
        _auth.phase != AuthPhase.authenticated ||
        !_tasks.isKnown ||
        !_classes.isKnown ||
        !_workouts.isKnown) {
      return;
    }
    final snapshot = homeWidgetSnapshot(
      now: _classes.now,
      classes: _classes.classes,
      nearestTask: _tasks.nearestTasks.firstOrNull,
      workoutsOn: (day) => day == _workouts.today
          ? _workouts.openToday
          : _workouts.plannedOn(day),
      todos: _tasks.openTodos,
      accent: _auth.accent,
    );
    if (snapshot != _shown) {
      _shown = snapshot;
      _widgets.show(snapshot);
    }
  }

  Future<void> _readTouches() async {
    final page = await _widgets.takePage();
    if (page != null && !_isDisposed) {
      _onOpenPage(page);
    }
    final ticks = await _widgets.readTicks();
    // The first load sends them anyway.
    if (ticks.isNotEmpty && _tasks.hasLoaded && !_isDisposed) {
      await _tasks.load();
    }
  }
}
