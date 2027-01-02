import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/device/workout_device.dart';
import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/motion.dart';
import '../../core/notifications/focus_status.dart';
import '../../core/notifications/notification_sounds.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'exercise_detail_screen.dart';
import 'session_draft.dart';
import 'session_timer.dart';
import 'session_widgets.dart';
import 'timer_settings_page.dart';
import 'workout_form_screen.dart';
import 'workout_labels.dart';
import 'workout_timer.dart';
import 'workout_widgets.dart';
import 'workouts_controller.dart';

/// Writes down a training: every exercise of the workout in one list, filled
/// with the numbers of the last time.
class SessionScreen extends StatefulWidget {
  const SessionScreen({
    super.key,
    required this.controller,
    required this.workout,
    required this.day,
  });

  final WorkoutsController controller;
  final Workout workout;
  final DateTime day;

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen>
    with WidgetsBindingObserver {
  static const _years = 5;

  /// A signal later than this is not about what just happened.
  static const _justNow = Duration(seconds: 2);

  late final TextEditingController _note = TextEditingController();
  late SessionDraft _draft;

  /// The page as it was opened, to find out whether something was entered.
  late String _untouched;
  bool _isRestored = false;
  final Set<DraftRow> _unfolded = {};
  String? _problem;

  late final SessionTimer _timer = SessionTimer(
    draft: () => _draft,
    clock: _controller.now,
    settings: () => timerSettings.value,
    restOf: _restOf,
    lengthOf: _lengthOf,
  );
  Timer? _ticker;

  /// Redraws the timer while it runs.
  final ValueNotifier<int> _pulse = ValueNotifier<int>(0);

  /// Redraws the sheet of an exercise after a change.
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  late TrainingLayout _layoutBefore = _layout;

  /// The exercise that the user opened, by its row.
  String? _see;
  final GlobalKey _openCard = GlobalKey();
  String? _shownRow;

  /// Whether the app is not in front.
  bool _isAway = false;
  bool _isScreenKept = false;

  /// What the notifications were last told.
  String? _notice;
  int? _count;

  TrainingLayout get _layout => timerSettings.value.layout;
  bool get _isClassic => _layout == TrainingLayout.classic;

  WorkoutsController get _controller => widget.controller;
  bool get _hasChanges => _draft.encode() != _untouched;

  @override
  void initState() {
    super.initState();
    _layoutBefore = _layout;
    WidgetsBinding.instance.addObserver(this);
    timerSettings.addListener(_onSettings);
    _start(widget.day);
    _syncTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timerSettings.removeListener(_onSettings);
    _ticker?.cancel();
    if (_isScreenKept) {
      keepScreenOn(false);
    }
    if (_notice != null) {
      _controller.showRest(null);
      _controller.setRestAlert(null);
    }
    _pulse.dispose();
    _revision.dispose();
    _note.dispose();
    super.dispose();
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
    _syncTimer();
  }

  void _onSettings() {
    final isChanged = _layoutBefore != _layout;
    _layoutBefore = _layout;
    // The classic page has no rest, and a change to it ends what runs.
    if (isChanged && _isClassic && _draft.timer != null) {
      _change(_timer.stop);
    } else {
      setState(() {});
    }
  }

  int _restOf(DraftRow row) => _isClassic
      ? 0
      : _controller.exerciseById(row.exerciseId)?.restSeconds ??
            timerSettings.value.restSeconds;

  /// The target of the workout, else of the exercise.
  WorkoutTarget? _targetOf(DraftRow row) =>
      _controller
          .workoutById(widget.workout.id)
          ?.exercises
          .where((planned) => planned.exerciseId == row.exerciseId)
          .firstOrNull
          ?.target ??
      _controller.exerciseById(row.exerciseId)?.target;

  /// A number that was changed counts over the target.
  ({int low, int high}) _lengthOf(DraftRow row) {
    final target = _targetOf(row);
    final isTarget = target != null && target.min == row.amount;
    return (
      low: row.amount,
      high: isTarget ? math.max(target.max ?? 0, row.amount) : row.amount,
    );
  }

  void _tick() {
    if (!mounted) {
      return;
    }
    final signal = _timer.advance();
    if (signal != null) {
      if (!_isAway && _controller.now().difference(signal.at) < _justNow) {
        _signal();
      }
      _change(_leaveFinished);
      return;
    }
    final timer = _draft.timer;
    if (timer is HoldTimer) {
      final lead = timer.lead(_controller.now());
      final count = lead > Duration.zero
          ? (lead.inMilliseconds / 1000).ceil()
          : null;
      if (count != null && count != _count) {
        HapticFeedback.lightImpact();
      }
      _count = count;
    }
    _pulse.value++;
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
  void _syncTimer() {
    final timer = _draft.timer;
    final now = _controller.now();
    final isRunning = switch (timer) {
      RestTimer() => timer.endsAt != null,
      HoldTimer() => !timer.isPaused,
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
    if (_isScreenKept != timer is HoldTimer) {
      _isScreenKept = timer is HoldTimer;
      keepScreenOn(_isScreenKept);
    }
    final end = timer is RestTimer ? timer.endsAt : null;
    if (end != null && end.isAfter(now)) {
      final next = _nextText(timer!);
      final notice = '${end.millisecondsSinceEpoch} $next $_isAway';
      if (notice == _notice) {
        return;
      }
      _notice = notice;
      _controller.showRest(
        FocusStatus(
          sessionId: widget.workout.id,
          title: tr('Rest', 'Istirahat'),
          text: next,
          endsAt: end,
        ),
      );
      // In front the app rings itself.
      _controller.setRestAlert(
        _isAway ? (workoutId: widget.workout.id, endsAt: end, body: next) : null,
      );
    } else if (_notice != null &&
        // Its alarm is ringing now, which must not be taken away.
        !(_isAway && timer is RestTimer && timer.isOver)) {
      _notice = null;
      _controller.showRest(null);
      _controller.setRestAlert(null);
    }
  }

  String _nextText(SetTimer timer) {
    final next = _draft.nextOpen(_draft.rowOf(timer.row), timer.set);
    return next == null
        ? ''
        : tr(
            'Next: ${_nameOf(next.row)}, set ${next.set + 1}',
            'Berikutnya: ${_nameOf(next.row)}, set ${next.set + 1}',
          );
  }

  String _nameOf(DraftRow row) =>
      _controller.exerciseById(row.exerciseId)?.name ?? row.name;

  SessionDraft _fresh(DateTime day) => SessionDraft.of(
    _controller.workoutById(widget.workout.id) ?? widget.workout,
    day,
    exercise: _controller.exerciseById,
    lastResult: (exercise) => _controller.lastResult(exercise, day),
    stored: _controller.sessionOf(widget.workout.id, day),
  );

  /// Shows [day] with what was entered for it earlier, if there is something.
  void _start(DateTime day) {
    _untouched = _fresh(day).encode();
    final kept = _controller.draftOf(widget.workout.id, day);
    _isRestored = kept != null;
    _use(kept == null ? _fresh(day) : SessionDraft.restore(kept, _fresh(day)));
  }

  void _use(SessionDraft draft) {
    _draft = draft;
    _see = null;
    _timer.dropStale();
    if (_isClassic && draft.timer is RestTimer) {
      draft.timer = null;
    }
    _note.text = draft.note;
    _problem = null;
    _unfolded
      ..clear()
      ..addAll(draft.rows.where((row) => row.note.isNotEmpty));
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _timer.reconcile();
      _problem = null;
    });
    _revision.value++;
    _syncTimer();
    if (_hasChanges) {
      _controller.keepDraft(_draft);
    } else {
      _controller.dropDraft(_draft.workoutId, _draft.origin);
    }
  }

  void _startOver() {
    _controller.dropDraft(_draft.workoutId, _draft.origin);
    setState(() {
      _isRestored = false;
      _use(_fresh(_draft.origin));
    });
    _syncTimer();
  }

  Future<void> _pickDay() async {
    final today = _controller.today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _draft.day,
      firstDate: DateTime(today.year - _years),
      lastDate: today,
    );
    if (picked == null || !mounted || picked == _draft.day) {
      return;
    }
    final isStored =
        _controller.sessionOf(widget.workout.id, _draft.origin) != null;
    if (_hasChanges || isStored) {
      // The same training on another day.
      _change(() => _draft.day = picked);
    } else {
      setState(() => _start(picked));
      _syncTimer();
    }
  }

  Future<void> _save() async {
    if (_draft.doneSetCount == 0) {
      setState(
        () => _problem = tr(
          'Mark at least one exercise as done.',
          'Tandai minimal satu gerakan yang selesai.',
        ),
      );
      return;
    }
    final day = _draft.day;
    if (day != _draft.origin &&
        _controller.sessionOf(widget.workout.id, day) != null &&
        !await confirmLoss(
          context,
          title: tr('Replace the training?', 'Ganti latihan yang ada?'),
          text: tr(
            '${widget.workout.name} on ${formatLongDay(day)} is saved already.',
            '${widget.workout.name} pada ${formatLongDay(day)} sudah '
                'tersimpan.',
          ),
          action: tr('Replace', 'Ganti'),
        )) {
      return;
    }
    final isStored = await _controller.saveSession(_draft);
    if (!mounted) {
      return;
    }
    if (isStored) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _controller.writeError);
    }
  }

  Future<void> _leave() async {
    final confirmed = await confirmLoss(
      context,
      title: tr('Leave without saving?', 'Keluar tanpa menyimpan?'),
      text: tr(
        'What you entered for this training is lost.',
        'Isian latihan ini akan hilang.',
      ),
      action: tr('Leave', 'Keluar'),
      cancel: tr('Stay', 'Tetap di sini'),
    );
    if (confirmed && mounted) {
      await _controller.dropDraft(_draft.workoutId, _draft.origin);
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }

  /// The page goes on from an exercise that the timer just finished.
  void _leaveFinished() {
    if (_draft.rowOf(_see)?.isDone ?? false) {
      _see = null;
    }
  }

  /// A mark takes a rest that is over along.
  void _clearOverRest() {
    final timer = _draft.timer;
    if (timer is RestTimer && timer.isOver) {
      _timer.stop();
    }
  }

  /// Marks or clears a set. An open timed set starts its timer instead.
  void _tapSet(DraftRow row, int set) {
    HapticFeedback.lightImpact();
    if (row.doneSets.contains(set)) {
      _change(() {
        _clearOverRest();
        _timer.unmark(row, set);
        _see = row.key;
      });
    } else if (row.unit == ExerciseUnit.seconds) {
      _change(() {
        _see = row.key;
        _timer.startHold(row, set);
        _count = null;
      });
      _tick();
    } else {
      _markSet(row, set);
    }
  }

  void _markSet(DraftRow row, int set) => _change(() {
    _timer.mark(row, set);
    _see = _draft.nextOpen(row, set)?.row.key;
  });

  void _toggleRow(DraftRow row) => _change(() {
    _clearOverRest();
    final timer = _draft.timer;
    row.isDone = !row.isDone;
    if (!row.isDone && timer != null && timer.row == row.key) {
      _timer.stop();
    }
    _see = row.isDone ? _draft.nextOpen(row)?.row.key : row.key;
  });

  /// Opens another exercise, which ends what runs.
  void _look(String key) => _change(() {
    _timer.stop();
    _see = key;
  });

  /// The exercise at work. Null when all sets are done.
  DraftRow? get _current {
    final timer = _draft.timer;
    final timed = _draft.rowOf(timer?.row);
    return switch (timer) {
      HoldTimer() => timed,
      RestTimer() => _draft.nextOpen(timed, timer.set)?.row ?? timed,
      null => _draft.rowOf(_see) ?? _draft.nextOpen()?.row,
    };
  }

  SetState _stateOf(DraftRow row, int set) {
    if (row.doneSets.contains(set)) {
      return SetState.done;
    }
    final timer = _draft.timer;
    if (timer is HoldTimer && timer.row == row.key && timer.set == set) {
      return SetState.running;
    }
    final next = switch (timer) {
      RestTimer() => _draft.nextOpen(_draft.rowOf(timer.row), timer.set),
      _ => switch (_draft.rowOf(_see)) {
        final seen? when seen.openSet() != null => (
          row: seen,
          set: seen.openSet()!,
        ),
        _ => _draft.nextOpen(),
      },
    };
    return next != null && identical(next.row, row) && next.set == set
        ? SetState.next
        : SetState.open;
  }

  Widget _buildMarks(DraftRow row) => SetMarks(
    rowKey: row.key,
    name: _nameOf(row),
    count: row.sets,
    isTimed: row.unit == ExerciseUnit.seconds,
    stateOf: (set) => _stateOf(row, set),
    onTap: (set) => _tapSet(row, set),
    onMark: (set) => _markSet(row, set),
  );

  /// The rest or hold that runs, or null.
  Widget? _buildTimer(TimerPlace place) {
    final timer = _draft.timer;
    final row = _draft.rowOf(timer?.row);
    if (timer == null || row == null) {
      return null;
    }
    final now = _controller.now();
    TimerAction action(
      String key,
      String label,
      VoidCallback run, {
      bool isMain = false,
    }) => (
      key: Key(key),
      label: label,
      isMain: isMain,
      onTap: () => _change(run),
    );
    switch (timer) {
      case RestTimer():
        final left = timer.left(now);
        final skip = tr('Skip', 'Lewati');
        return TimerCard(
          key: const Key('timer_card'),
          place: place,
          title: timer.isOver
              ? tr('Rest is over', 'Istirahat selesai')
              : tr('Rest', 'Istirahat'),
          time: timer.isOver
              ? tr('Done', 'Selesai')
              : formatTimer((left.inMilliseconds / 1000).ceil()),
          detail: _nextText(timer),
          share: left.inMilliseconds / timer.total.inMilliseconds,
          actions: [
            if (timer.isOver)
              action('timer_skip', tr('Ready', 'Siap'), _timer.stop,
                  isMain: true)
            else if (timer.isWaiting) ...[
              action(
                'timer_start',
                tr('Start rest', 'Mulai istirahat'),
                _timer.startRest,
                isMain: true,
              ),
              action('timer_skip', skip, _timer.stop),
            ] else ...[
              action(
                'timer_minus',
                tr('−15 s', '−15 dtk'),
                () => _timer.adjustRest(-15),
              ),
              action(
                'timer_plus',
                tr('+15 s', '+15 dtk'),
                () => _timer.adjustRest(15),
              ),
              action('timer_skip', skip, _timer.stop, isMain: true),
            ],
          ],
        );
      case HoldTimer():
        final lead = timer.lead(now);
        final isLead = lead > Duration.zero;
        final elapsed = timer.elapsed(now);
        final (:low, :high) = _lengthOf(row);
        final side = !row.perSide
            ? null
            : timer.side == 0
            ? tr('Left', 'Kiri')
            : tr('Right', 'Kanan');
        final target = formatAmount(
          low,
          max: high,
          unit: ExerciseUnit.seconds,
          perSide: false,
        );
        return TimerCard(
          key: const Key('timer_card'),
          place: place,
          title: '${_nameOf(row)}, set ${timer.set + 1}',
          time: isLead
              ? '${(lead.inMilliseconds / 1000).ceil()}'
              : formatTimer(elapsed.inSeconds),
          detail: [
            ?side,
            isLead ? tr('Get ready', 'Bersiap') : 'Target $target',
          ].join(' · '),
          share: isLead ? 0 : elapsed.inMilliseconds / (high * 1000),
          color: JarvisHue.orange.foreground(context),
          actions: [
            if (timer.isPaused)
              action('timer_pause', tr('Resume', 'Lanjut'), _timer.resume)
            else
              action('timer_pause', tr('Pause', 'Jeda'), _timer.pause),
            action('timer_done', tr('Done', 'Selesai'), () {
              _timer.done();
              _leaveFinished();
            }, isMain: true),
          ],
        );
    }
  }

  Widget _timed(TimerPlace place) => ValueListenableBuilder(
    valueListenable: _pulse,
    builder: (context, _, _) => _buildTimer(place) ?? const SizedBox.shrink(),
  );

  /// The button that does the next set of [row], or null.
  Widget? _buildSetButton(DraftRow row) {
    final set = row.openSet();
    final timer = _draft.timer;
    if (set == null ||
        timer is HoldTimer ||
        (timer is RestTimer && !timer.isOver)) {
      return null;
    }
    final number = set + 1;
    final isTimed = row.unit == ExerciseUnit.seconds;
    return MainButton(
      key: const Key('session_big'),
      label: isTimed
          ? tr('Start set $number', 'Mulai set $number')
          : tr('Set $number done', 'Selesai set $number'),
      onPressed: () => _tapSet(row, set),
    );
  }

  /// The numbers, the marks and the note of one exercise, over the page.
  Future<void> _editRow(DraftRow row) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheet) => ValueListenableBuilder(
      valueListenable: _revision,
      builder: (context, _, _) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: _buildRow(context, row, withMarks: true),
      ),
    ),
  );

  Widget _editLink(DraftRow row) => Center(
    child: TextButton(
      key: const Key('session_edit'),
      onPressed: () => _editRow(row),
      child: Text(tr('Edit numbers', 'Ubah angka')),
    ),
  );

  Future<void> _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Future<void> _addExercises() async {
    await _open(
      WorkoutFormScreen(
        controller: _controller,
        workout: _controller.workoutById(widget.workout.id) ?? widget.workout,
      ),
    );
    if (!mounted) {
      return;
    }
    if (_controller.workoutById(widget.workout.id) == null) {
      Navigator.of(context).pop();
    } else if (!_hasChanges) {
      setState(() => _start(_draft.origin));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_hasChanges,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        _leave();
      }
    },
    child: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final problem = _problem;
        final rows = _draft.rows;
        final height = MediaQuery.sizeOf(context).height;
        // The other layouts have the timer in their own place.
        final isBelow = _layout == TrainingLayout.list || _isClassic;
        return Scaffold(
          appBar: _SessionBar(
            title: widget.workout.name,
            done: _isClassic ? _draft.doneCount : _draft.doneSetCount,
            total: _isClassic ? rows.length : _draft.setCount,
            countsSets: !_isClassic,
            onTimer: () => _open(const TimerSettingsPage()),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: _buildParts(context),
                    ),
                  ),
                ),
                if (isBelow && _draft.timer != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: height * 0.4),
                    child: SingleChildScrollView(
                      child: _timed(TimerPlace.bottom),
                    ),
                  ),
                if (rows.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (problem != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ProblemText(
                              problem,
                              key: const Key('session_problem'),
                            ),
                          ),
                        MainButton(
                          key: const Key('session_save'),
                          label: tr('Save training', 'Simpan latihan'),
                          isBusy: _controller.isSaving,
                          onPressed: _save,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );

  List<Widget> _buildParts(BuildContext context) {
    final rows = _draft.rows;
    const gap = SizedBox(height: 12);
    return [
      if (_isRestored) ...[
        NoticeCard(
          icon: LucideIcons.pencil,
          hue: JarvisHue.orange,
          title: tr('Your entries are still here', 'Isian Anda masih ada'),
          subtitle: tr('They were not saved yet', 'Belum disimpan'),
          action: tr('Start over', 'Ulangi'),
          actionKey: const Key('session_start_over'),
          onAction: _startOver,
        ),
        gap,
      ],
      _buildDay(),
      const SizedBox(height: 4),
      if (rows.isEmpty)
        AppCard(
          title: tr('No exercises yet', 'Belum ada gerakan'),
          children: [
            AddRow(
              key: const Key('session_add_exercises'),
              label: tr('Add exercises', 'Tambah gerakan'),
              onTap: _addExercises,
            ),
          ],
        )
      else
        ...switch (_layout) {
          TrainingLayout.list || TrainingLayout.classic => [
            for (final row in rows) ...[
              _buildRow(context, row, withMarks: !_isClassic),
              gap,
            ],
          ],
          TrainingLayout.full => [_buildFull(context), gap],
          TrainingLayout.card => [..._buildActive(context), gap],
        },
      if (rows.isNotEmpty)
        AppCard(
          title: tr('Note', 'Catatan'),
          children: [
            CardField(
              key: const Key('session_note'),
              controller: _note,
              maxLength: 1000,
              maxLines: null,
              hint: tr('How did it go?', 'Bagaimana latihannya?'),
              onChanged: (text) => _change(() => _draft.note = text),
            ),
          ],
        ),
    ];
  }

  Widget _allDone(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Column(
      children: [
        Text(
          tr('All sets done', 'Semua set selesai'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          tr('Only saving is left.', 'Tinggal simpan latihannya.'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );

  Widget _line(DraftRow row) => ExerciseLine(
    key: Key('session_line_${row.key}'),
    name: _nameOf(row),
    count: row.sets,
    done: row.doneSets,
    onTap: () => _look(row.key),
  );

  String _targetAndLast(DraftRow row) {
    final target = _targetOf(row);
    return [
      if (target != null)
        '${tr('Target', 'Target')} '
            '${formatTarget(target, unit: row.unit, perSide: row.perSide)}',
      ?_lastText(row),
    ].join(' · ');
  }

  String? _lastText(DraftRow row) {
    final exercise = _controller.exerciseById(row.exerciseId);
    final last = exercise == null
        ? null
        : _controller.lastResult(exercise, _draft.day);
    return last == null
        ? null
        : '${tr('Last', 'Terakhir')} ${formatResult(last)}, '
              '${formatDay(last.day, now: _controller.today)}';
  }

  VoidCallback? _detailOf(DraftRow row) {
    final exercise = _controller.exerciseById(row.exerciseId);
    return exercise == null
        ? null
        : () => _open(
            ExerciseDetailScreen(
              controller: _controller,
              exerciseId: exercise.id,
            ),
          );
  }

  /// The layout with one open card, and a line for each other exercise.
  List<Widget> _buildActive(BuildContext context) {
    final current = _current;
    _bringIntoView(current?.key);
    return [
      if (current == null) _allDone(context),
      for (final row in _draft.rows)
        if (identical(row, current)) _buildOpen(context, row) else _line(row),
    ];
  }

  void _bringIntoView(String? key) {
    final isOther = _shownRow != null && _shownRow != key;
    _shownRow = key;
    if (!isOther) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _openCard.currentContext;
      if (card != null && card.mounted) {
        Scrollable.ensureVisible(
          card,
          duration: moveDuration(card),
          alignment: 0.1,
        );
      }
    });
  }

  Widget _buildOpen(BuildContext context, DraftRow row) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final button = _buildSetButton(row);
    return KeyedSubtree(
      key: _openCard,
      child: Container(
        key: Key('session_open_${row.key}'),
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        decoration: BoxDecoration(
          color: tokens.bgSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: tokens.brandAccent, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: _detailOf(row),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: JarvisSpacing.minTouchTarget,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _nameOf(row),
                      style: textTheme.titleMedium?.copyWith(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(_targetAndLast(row), style: textTheme.bodySmall),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            _buildMarks(row),
            if (_draft.timer != null) ...[
              const SizedBox(height: 10),
              _timed(TimerPlace.inside),
            ],
            if (button != null) ...[const SizedBox(height: 18), button],
            _editLink(row),
          ],
        ),
      ),
    );
  }

  /// One exercise on the whole page.
  Widget _buildFull(BuildContext context) {
    final current = _current;
    if (current == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_allDone(context), for (final row in _draft.rows) _line(row)],
      );
    }
    final rows = _draft.rows;
    final index = rows.indexOf(current);
    final textTheme = Theme.of(context).textTheme;
    final isTimed = current.unit == ExerciseUnit.seconds;
    final set = current.openSet();
    final target = _targetOf(current);
    final (:low, :high) = _lengthOf(current);
    final goal = isTimed
        ? (high > low ? '$low–$high' : '$low')
        : target?.max != null && target!.max != target.min
        ? '${target.min}–${target.max}'
        : '${target?.min ?? current.amount}';
    final button = _buildSetButton(current);
    Widget move(String key, String label, int step) => TextButton(
      key: Key(key),
      onPressed: () => _look(rows[(index + step) % rows.length].key),
      child: Text(label),
    );
    return ConstrainedBox(
      key: Key('session_open_${current.key}'),
      constraints: BoxConstraints(
        minHeight: math.max(360, MediaQuery.sizeOf(context).height - 290),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          InkWell(
            onTap: _detailOf(current),
            child: Column(
              children: [
                Text(
                  _nameOf(current),
                  textAlign: TextAlign.center,
                  style: textTheme.headlineSmall?.copyWith(
                    fontSize: 26,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  [
                    set == null
                        ? tr(
                            'All ${current.sets} sets done',
                            'Semua ${current.sets} set selesai',
                          )
                        : tr(
                            'Set ${set + 1} of ${current.sets}',
                            'Set ${set + 1} dari ${current.sets}',
                          ),
                    ?_lastText(current),
                  ].join(' · '),
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (_draft.timer != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: _timed(TimerPlace.full),
            )
          else
            Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    goal,
                    key: const Key('session_goal'),
                    style: textTheme.displayLarge?.copyWith(
                      fontSize: 64,
                      fontWeight: FontWeight.w600,
                      height: 1,
                    ),
                  ),
                ),
                Text(
                  unitName(current.unit, perSide: current.perSide),
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?button,
              _editLink(current),
              Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: move(
                        'session_prev',
                        tr('Previous', 'Sebelumnya'),
                        -1,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 90),
                      child: SetDots(
                        count: current.sets,
                        done: current.doneSets,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: move('session_next', tr('Next', 'Berikutnya'), 1),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The day of the training, and all marks at once.
  Widget _buildDay() {
    final rows = _draft.rows;
    final isAll = _draft.doneCount == rows.length;
    final color = context.jarvis.textPrimary;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Tooltip(
          message: tr('Day', 'Hari'),
          child: TextButton(
            key: const Key('session_day'),
            onPressed: _pickDay,
            style: TextButton.styleFrom(
              foregroundColor: color,
              padding: const EdgeInsets.only(right: 12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(LucideIcons.calendarDays, size: 20),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(formatDay(_draft.day, now: _controller.today)),
                ),
                const SizedBox(width: 4),
                const Icon(LucideIcons.chevronDown, size: 16),
              ],
            ),
          ),
        ),
        if (rows.isNotEmpty)
          TextButton(
            key: const Key('session_mark_all'),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.only(left: 12),
            ),
            onPressed: () => _change(() {
              _clearOverRest();
              for (final row in rows) {
                row.isDone = !isAll;
              }
              if (!isAll) {
                _see = null;
              } else {
                _timer.stop();
              }
            }),
            child: Text(
              isAll
                  ? tr('Clear marks', 'Hapus tanda')
                  : tr('Mark all', 'Tandai semua'),
            ),
          ),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context,
    DraftRow row, {
    required bool withMarks,
  }) {
    final exercise = _controller.exerciseById(row.exerciseId);
    final target = _targetOf(row);
    final last = exercise == null
        ? null
        : _controller.lastResult(exercise, _draft.day);
    final name = exercise?.name ?? row.name;
    final id = row.exerciseId ?? row.name;
    // A changed number tells that the exercise was done.
    void count(VoidCallback change) => _change(() {
      _clearOverRest();
      change();
      row.isDone = true;
    });
    final timer = _draft.timer;
    final isTimed = row.unit == ExerciseUnit.seconds;
    final open = row.openSet();
    return AppCard(
      key: Key('session_row_$id'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppRow(
              minHeight: 64,
              padding: const EdgeInsets.fromLTRB(16, 8, 2, 4),
              title: name,
              titleStyle: Theme.of(context).textTheme.titleSmall,
              subtitleWidget: _Lines([
                if (target != null)
                  '${tr('Target', 'Target')} '
                      '${formatTarget(target, unit: row.unit, perSide: row.perSide)}',
                if (last != null)
                  '${tr('Last', 'Terakhir')} ${formatResult(last)}, '
                      '${formatDay(last.day, now: _controller.today)}',
              ]),
              keepsTrailing: true,
              onTap: exercise == null
                  ? null
                  : () => _open(
                      ExerciseDetailScreen(
                        controller: _controller,
                        exerciseId: exercise.id,
                      ),
                    ),
              trailing: _DoneButton(
                key: Key('session_done_$id'),
                isDone: row.isDone,
                label: name,
                onPressed: () => _toggleRow(row),
              ),
            ),
            if (withMarks)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
                child: _buildMarks(row),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: StepperRow(
                isLarge: true,
                children: [
                  NumberStepper(
                    key: Key('session_sets_$id'),
                    label: tr('Sets', 'Set'),
                    value: row.sets,
                    max: maxSets,
                    isLarge: true,
                    onChanged: (value) => count(() => row.sets = value),
                  ),
                  AmountStepper(
                    key: Key('session_amount_$id'),
                    label: unitName(row.unit, perSide: row.perSide),
                    unit: row.unit,
                    value: row.amount,
                    isLarge: true,
                    // Of a hold that has not begun, this is only how long it
                    // is to be. The classic page marks it, as it always did.
                    onChanged: (value) =>
                        !_isClassic && isTimed && row.doneSets.isEmpty
                        ? _change(() => row.amount = value)
                        : count(() {
                            row.held.clear();
                            row.amount = value;
                          }),
                  ),
                ],
              ),
            ),
            if (_isClassic &&
                isTimed &&
                open != null &&
                !(timer is HoldTimer && timer.row == row.key))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: MainButton(
                  key: Key('session_start_$id'),
                  label: tr(
                    'Start set ${open + 1} of ${row.sets}',
                    'Mulai set ${open + 1} dari ${row.sets}',
                  ),
                  onPressed: () => _tapSet(row, open),
                ),
              ),
            _Fold(
              key: Key('session_fold_$id'),
              technique: exercise?.note,
              note: row.note,
              isOpen: _unfolded.contains(row),
              onToggle: () => setState(
                () => _unfolded.contains(row)
                    ? _unfolded.remove(row)
                    : _unfolded.add(row),
              ),
              onNote: (text) => _change(() => row.note = text),
            ),
          ],
        ),
      ],
    );
  }
}

/// Tells how far the training is while its exercises are scrolled.
class _SessionBar extends StatelessWidget implements PreferredSizeWidget {
  const _SessionBar({
    required this.title,
    required this.done,
    required this.total,
    required this.countsSets,
    required this.onTimer,
  });

  static const double _height = 64;
  static const double _barHeight = 12;

  final String title;
  final int done;
  final int total;

  /// Whether [done] and [total] are sets, else exercises.
  final bool countsSets;
  final VoidCallback onTimer;

  @override
  Size get preferredSize =>
      Size.fromHeight(_height + (total == 0 ? 0 : _barHeight));

  @override
  Widget build(BuildContext context) => AppBar(
    toolbarHeight: _height,
    leading: IconButton(
      tooltip: tr('Back', 'Kembali'),
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(LucideIcons.arrowLeft),
    ),
    titleSpacing: 0,
    title: countsSets
        ? Row(
            children: [
              Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
              if (total > 0)
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tr('$done of $total sets', '$done dari $total set'),
                      style: _countStyle(context),
                    ),
                  ),
                ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              if (total > 0)
                Text(
                  tr('$done of $total done', '$done dari $total selesai'),
                  style: _countStyle(context),
                ),
            ],
          ),
    actions: [
      IconButton(
        key: const Key('session_timer_settings'),
        tooltip: tr('Training timer', 'Waktu latihan'),
        onPressed: onTimer,
        icon: const Icon(LucideIcons.timer),
      ),
      const SizedBox(width: 4),
    ],
    bottom: total == 0
        ? null
        : PreferredSize(
            preferredSize: const Size.fromHeight(_barHeight),
            child: countsSets
                ? _SetProgress(share: done / total)
                : _Progress(done: done, total: total),
          ),
  );

  TextStyle? _countStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .bodySmall
      ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// How many of all sets are done.
class _SetProgress extends StatelessWidget {
  const _SetProgress({required this.share});

  final double share;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: share),
          duration: fadeDuration(context, 350),
          builder: (context, share, _) => LinearProgressIndicator(
            minHeight: 4,
            value: share,
            color: tokens.brandAccent,
            backgroundColor: tokens.bgSurfaceRaised,
          ),
        ),
      ),
    );
  }
}

/// One part for each exercise.
class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          for (var index = 0; index < total; index++) ...[
            if (index > 0) const SizedBox(width: 4),
            Expanded(
              child: AnimatedContainer(
                duration: fadeDuration(context, 200),
                height: 4,
                decoration: BoxDecoration(
                  color: index < done
                      ? tokens.brandAccent
                      : tokens.bgSurfaceRaised,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A [CircleButton] that is easy to hit during a training.
class _DoneButton extends StatelessWidget {
  const _DoneButton({
    super.key,
    required this.isDone,
    required this.label,
    required this.onPressed,
  });

  final bool isDone;

  /// Tells what is marked, for a screen reader.
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    checked: isDone,
    child: InkResponse(
      onTap: () {
        HapticFeedback.lightImpact();
        onPressed();
      },
      radius: 32,
      child: SizedBox.square(
        dimension: 64,
        child: Center(
          child: CircleMark(
            isDone ? CircleFill.full : CircleFill.empty,
            size: 36,
          ),
        ),
      ),
    ),
  );
}

class _Lines extends StatelessWidget {
  const _Lines(this.lines);

  final List<String> lines;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final line in lines)
        Text(line, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

/// How to do an exercise, and a note about it.
class _Fold extends StatefulWidget {
  const _Fold({
    super.key,
    required this.technique,
    required this.note,
    required this.isOpen,
    required this.onToggle,
    required this.onNote,
  });

  final String? technique;
  final String note;
  final bool isOpen;
  final VoidCallback onToggle;
  final ValueChanged<String> onNote;

  @override
  State<_Fold> createState() => _FoldState();
}

class _FoldState extends State<_Fold> {
  late final TextEditingController _note = TextEditingController(
    text: widget.note,
  );

  @override
  void didUpdateWidget(covariant _Fold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_note.text != widget.note) {
      _note.text = widget.note;
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final technique = widget.technique;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: widget.isOpen,
          child: InkWell(
            onTap: widget.onToggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: JarvisSpacing.minTouchTarget,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        technique == null
                            ? tr('Note', 'Catatan')
                            : tr('Technique and note', 'Teknik dan catatan'),
                        style: textTheme.bodySmall,
                      ),
                    ),
                    Icon(
                      widget.isOpen
                          ? LucideIcons.chevronUp
                          : LucideIcons.chevronDown,
                      size: 18,
                      color: tokens.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.isOpen) ...[
          if (technique != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(technique, style: textTheme.bodyMedium),
            ),
          CardField(
            controller: _note,
            maxLength: 500,
            maxLines: null,
            hint: tr('Note for this exercise', 'Catatan untuk gerakan ini'),
            onChanged: widget.onNote,
          ),
        ],
      ],
    );
  }
}
