import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/device/workout_device.dart';
import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/notifications/focus_status.dart';
import '../../core/notifications/notification_sounds.dart';
import 'session_draft.dart';
import 'session_timer.dart';
import 'workout_timer.dart';
import 'workouts_controller.dart';

/// The one that runs, for what stands above the pages.
final ValueNotifier<TrainingRunner?> activeTraining =
    ValueNotifier<TrainingRunner?>(null);

/// Runs the rest or hold of a training, whatever page is shown: it moves the
/// clock on, rings, tells the notifications and keeps the draft. It lives as
/// long as its [WorkoutsController].
class TrainingRunner extends ChangeNotifier with WidgetsBindingObserver {
  TrainingRunner(this.controller) {
    final state = WidgetsBinding.instance.lifecycleState;
    _isAway =
        state != null &&
        state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive;
    WidgetsBinding.instance.addObserver(this);
    controller.addListener(_onController);
    timerSettings.addListener(_onSettings);
    timerStops.addListener(stop);
    // Not while the pages above are being built.
    scheduleMicrotask(() {
      if (!_isDisposed) {
        activeTraining.value = this;
      }
    });
    _onController();
  }

  /// A signal later than this is not about what just happened.
  static const _justNow = Duration(seconds: 2);

  final WorkoutsController controller;

  /// The training whose timer this is. Its page shows the same object.
  SessionDraft? get draft => _draft;
  SessionDraft? _draft;

  SetTimer? get timer => _draft?.timer;

  /// Redraws what shows the time while it runs.
  final ValueNotifier<int> pulse = ValueNotifier<int>(0);

  /// The exercise whose last set the timer has just marked.
  String? finished;

  Timer? _ticker;
  bool _isAway = false;
  bool _isDisposed = false;
  bool _isScreenKept = false;
  bool _isRestored = false;
  TrainingLayout _layout = timerSettings.value.layout;

  /// What the notifications were last told.
  String? _notice;
  int? _count;

  Workout? get workout => controller.workoutById(_draft?.workoutId);

  /// The timer of [draft], which is this one or the page's own.
  SessionTimer timerOf(SessionDraft Function() draft) => SessionTimer(
    draft: draft,
    clock: controller.now,
    settings: () => timerSettings.value,
    restOf: restOf,
    lengthOf: (row) => lengthOf(draft().workoutId, row),
    movesOf: (part) => movesOf(draft().workoutId, part),
  );

  List<WorkoutMove> movesOf(String workoutId, WorkoutPart part) =>
      controller.workoutById(workoutId)?.movesOf(part) ?? const [];

  /// The move that runs in [draft], and the one after it.
  ({WorkoutPart part, WorkoutMove move, WorkoutMove? next})? moveOf(
    SessionDraft draft,
  ) {
    final timer = draft.timer;
    final part = timer == null ? null : WorkoutPart.of(timer.row);
    if (timer is! MoveTimer || part == null) {
      return null;
    }
    final moves = movesOf(draft.workoutId, part);
    return timer.set >= moves.length
        ? null
        : (
            part: part,
            move: moves[timer.set],
            next: moves.elementAtOrNull(timer.set + 1),
          );
  }

  int restOf(DraftRow row) => timerSettings.value.layout ==
          TrainingLayout.classic
      ? 0
      : controller.exerciseById(row.exerciseId)?.restSeconds ??
            timerSettings.value.restSeconds;

  /// The target of the workout, else of the exercise.
  WorkoutTarget? targetOf(String workoutId, DraftRow row) =>
      controller
          .workoutById(workoutId)
          ?.exercises
          .where((planned) => planned.exerciseId == row.exerciseId)
          .firstOrNull
          ?.target ??
      controller.exerciseById(row.exerciseId)?.target;

  /// A number that was changed counts over the target.
  ({int low, int high}) lengthOf(String workoutId, DraftRow row) {
    final target = targetOf(workoutId, row);
    final max = target != null && target.min == row.amount ? target.max : null;
    return (
      low: row.amount,
      high: max != null && max > row.amount ? max : row.amount,
    );
  }

  String nameOf(DraftRow row) =>
      controller.exerciseById(row.exerciseId)?.name ?? row.name;

  /// Such as `Next: Squat, set 3`, for a rest of [draft].
  String nextText(SessionDraft draft, SetTimer timer) {
    final next = draft.nextOpen(draft.rowOf(timer.row), timer.set);
    return next == null
        ? ''
        : tr(
            'Next: ${nameOf(next.row)}, set ${next.set + 1}',
            'Berikutnya: ${nameOf(next.row)}, set ${next.set + 1}',
          );
  }

  /// Takes over after a change of [draft]. There is one timer, so one that
  /// started here ends that of another training.
  void follow(SessionDraft draft) {
    final old = _draft;
    if (draft.timer != null) {
      if (old != null && !identical(old, draft)) {
        old.timer = null;
        controller.keepDraft(old);
      }
      _draft = draft;
    } else if (identical(old, draft)) {
      _draft = null;
    }
    _changed();
  }

  /// The training of that day is saved or thrown away.
  void release(String workoutId, DateTime origin) {
    final draft = _draft;
    if (draft?.workoutId == workoutId && draft?.origin == origin) {
      draft!.timer = null;
      _draft = null;
      _changed();
    }
  }

  /// Ends the timer and keeps what was entered.
  void stop() => _edit((timer) => timer.stop());

  void pauseOrResume() => _edit((timer) {
    if (timer.timer case final ClockedTimer clocked) {
      clocked.isPaused ? timer.resume() : timer.pause();
    }
  });

  void _edit(void Function(SessionTimer timer) change) {
    final draft = _draft;
    if (draft == null) {
      return;
    }
    change(timerOf(() => draft));
    controller.keepDraft(draft);
    follow(draft);
  }

  void _changed() {
    _sync();
    notifyListeners();
  }

  void _onSettings() {
    final layout = timerSettings.value.layout;
    final isChanged = layout != _layout;
    _layout = layout;
    // The classic page has no rest, and a change to it ends what runs.
    if (isChanged && layout == TrainingLayout.classic) {
      stop();
    }
  }

  void _onController() {
    if (!controller.isKnown) {
      return;
    }
    if (_draft != null && workout == null) {
      // The workout was deleted.
      stop();
    }
    if (!_isRestored) {
      _isRestored = true;
      _restore();
    }
  }

  /// Takes up the timer of a training that the app was closed with.
  void _restore() {
    for (final (:workout, :origin) in controller.timedDrafts) {
      final draft = controller.openDraft(workout, origin);
      final hadMoves = draft.timer is MoveTimer;
      timerOf(() => draft).dropStale();
      // A part that ran out while the app was closed is ticked.
      if (hadMoves && draft.timer == null) {
        controller.keepDraft(draft);
      }
      if (draft.timer != null &&
          !(_layout == TrainingLayout.classic && draft.timer is RestTimer)) {
        follow(draft);
        return;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Behind the shade of the notifications it is still in front.
    if (state == AppLifecycleState.inactive) {
      return;
    }
    _isAway = state != AppLifecycleState.resumed;
    if (!_isAway) {
      _tick();
    }
    _sync();
  }

  /// Moves the timer on to now, as after a sleep.
  void _tick() {
    final draft = _draft;
    if (draft == null) {
      return;
    }
    if (_isAway && _justReached(draft)) {
      return;
    }
    final held = draft.timer is HoldTimer ? draft.timer!.row : null;
    final place = _placeOf(draft.timer);
    final session = timerOf(() => draft);
    final signal = session.advance();
    if (signal != null) {
      if (!_isAway && controller.now().difference(signal.at) < _justNow) {
        _signal();
      }
      session.reconcile();
      finished = draft.rowOf(held)?.isDone == true ? held : null;
      controller.keepDraft(draft);
      follow(draft);
      finished = null;
      return;
    }
    if (_placeOf(draft.timer) != place) {
      // The next move, or a part that the workout no longer has.
      controller.keepDraft(draft);
      follow(draft);
      return;
    }
    if (draft.timer case final ClockedTimer clocked) {
      countDown(clocked);
    }
    pulse.value++;
  }

  static (String, int, int)? _placeOf(SetTimer? timer) => timer is MoveTimer
      ? (timer.row, timer.set, timer.side)
      : null;

  /// When the running hold of [draft] reaches its target, if it has yet to be
  /// told, or when its part is over.
  DateTime? _targetAt(SessionDraft draft) {
    final hold = draft.timer;
    if (hold is MoveTimer) {
      return timerOf(() => draft).partEnd();
    }
    if (hold is! HoldTimer || hold.hasSignalled) {
      return null;
    }
    final row = draft.rowOf(hold.row);
    final start = hold.startsAt;
    return row == null || start == null
        ? null
        : start.add(
            Duration(
              seconds: timerOf(() => draft).lengthOfSet(row, hold.set).low,
            ) -
                hold.before,
          );
  }

  /// Away from the app its alarm tells the target. It gets a moment to ring
  /// before the timer moves on and takes the alarms of before away.
  bool _justReached(SessionDraft draft) {
    final at = _targetAt(draft);
    if (at == null) {
      return false;
    }
    final since = controller.now().difference(at);
    return !since.isNegative && since < _justNow;
  }

  /// A light tap for each number of a count down.
  void countDown(ClockedTimer clocked) {
    final lead = clocked.lead(controller.now());
    final count = lead > Duration.zero
        ? (lead.inMilliseconds / 1000).ceil()
        : null;
    if (count != null && count != _count) {
      HapticFeedback.lightImpact();
    }
    _count = count;
  }

  void _signal() {
    final settings = timerSettings.value;
    final sound = soundOf(SoundGroup.rest).played;
    signalTimer(
      vibrates: settings.vibrates,
      sound: settings.sounds && sound.isAudible ? sound.uri ?? sound.key : null,
    );
  }

  /// Brings the clock, the screen and the notifications in line with the timer.
  void _sync() {
    final draft = _draft;
    final timer = draft?.timer;
    final isRunning = switch (timer) {
      RestTimer() => timer.endsAt != null,
      ClockedTimer() => !timer.isPaused,
      null => false,
    };
    if (!isRunning) {
      _ticker?.cancel();
      _ticker = null;
    } else {
      _ticker ??= Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => _tick(),
      );
    }
    if (_isScreenKept != timer is ClockedTimer) {
      _isScreenKept = timer is ClockedTimer;
      keepScreenOn(_isScreenKept);
    }
    final end = timer is RestTimer ? timer.endsAt : null;
    final target = _isAway && timer is HoldTimer ? _targetAt(draft!) : null;
    final moved = timer is MoveTimer ? moveOf(draft!) : null;
    final partEnd = moved == null ? null : _targetAt(draft!);
    if (partEnd != null && partEnd.isAfter(controller.now())) {
      // The whole part, so that it stays right without the app.
      final notice = 'part ${partEnd.millisecondsSinceEpoch} $_isAway';
      if (notice == _notice) {
        return;
      }
      _notice = notice;
      final label = moved!.part.label;
      final name = workout?.name ?? '';
      controller.showRest(
        FocusStatus(
          sessionId: draft!.workoutId,
          title: label,
          text: name,
          endsAt: partEnd,
        ),
      );
      controller.setRestAlert(
        _isAway
            ? (workoutId: draft.workoutId, endsAt: partEnd, body: name)
            : null,
        title: tr('$label done', '$label selesai'),
      );
    } else if (target != null && target.isAfter(controller.now())) {
      final notice = 'hold ${target.millisecondsSinceEpoch}';
      if (notice == _notice) {
        return;
      }
      _notice = notice;
      controller.showRest(null);
      final row = draft!.rowOf(timer!.row)!;
      controller.setRestAlert((
        workoutId: draft.workoutId,
        endsAt: target,
        body: '${nameOf(row)}, set ${timer.set + 1}',
      ), title: tr('Target reached', 'Target tercapai'));
    } else if (end != null && end.isAfter(controller.now())) {
      final next = nextText(draft!, timer!);
      final notice = '${end.millisecondsSinceEpoch} $next $_isAway';
      if (notice == _notice) {
        return;
      }
      _notice = notice;
      controller.showRest(
        FocusStatus(
          sessionId: draft.workoutId,
          title: tr('Rest', 'Istirahat'),
          text: next,
          endsAt: end,
        ),
      );
      // In front the app rings itself.
      controller.setRestAlert(
        _isAway
            ? (workoutId: draft.workoutId, endsAt: end, body: next)
            : null,
      );
    } else if (_notice != null &&
        // Its alarm is ringing now, which must not be taken away.
        !(_isAway &&
            (timer is RestTimer && timer.isOver ||
                timer is HoldTimer && timer.hasSignalled))) {
      _endNotice();
    }
  }

  void _endNotice() {
    _notice = null;
    controller.showRest(null);
    controller.setRestAlert(null);
  }

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    controller.removeListener(_onController);
    timerSettings.removeListener(_onSettings);
    timerStops.removeListener(stop);
    _ticker?.cancel();
    if (_isScreenKept) {
      keepScreenOn(false);
    }
    if (_notice != null) {
      _endNotice();
    }
    _draft = null;
    if (identical(activeTraining.value, this)) {
      // Not while the pages above are being built or taken apart.
      scheduleMicrotask(() {
        if (identical(activeTraining.value, this)) {
          activeTraining.value = null;
        }
      });
    }
    pulse.dispose();
    super.dispose();
  }
}
