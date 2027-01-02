import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/motion.dart';
import '../../core/notifications/sound_settings.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'exercise_detail_screen.dart';
import 'exercise_picker_screen.dart';
import 'load_widgets.dart';
import 'session_draft.dart';
import 'session_summary_screen.dart';
import 'session_timer.dart';
import 'session_widgets.dart';
import 'part_card.dart';
import 'timer_settings_page.dart';
import 'training_bar.dart';
import 'training_runner.dart';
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

class _SessionScreenState extends State<SessionScreen> {
  static const _years = 5;

  late final TextEditingController _note = TextEditingController();
  late SessionDraft _draft;

  /// The page as it was opened, to find out whether something was entered.
  late String _untouched;
  bool _isRestored = false;
  final Set<DraftRow> _unfolded = {};
  String? _problem;

  TrainingRunner get _runner => _controller.runner;
  late final SessionTimer _timer = _runner.timerOf(() => _draft);

  /// Redraws the sheet of an exercise after a change.
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  /// The exercise that the user opened, by its row.
  String? _see;
  final GlobalKey _openCard = GlobalKey();
  String? _shownRow;
  final GlobalKey _coolDownCard = GlobalKey();
  bool _wasOffered = false;
  Route<dynamic>? _route;

  TrainingLayout get _layout => timerSettings.value.layout;
  bool get _isClassic => _layout == TrainingLayout.classic;

  WorkoutsController get _controller => widget.controller;
  bool get _hasChanges => _draft.encode() != _untouched;

  @override
  void initState() {
    super.initState();
    timerSettings.addListener(_onSettings);
    _runner.addListener(_onRunner);
    _start(widget.day);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The bar of a running timer stays away from this page.
    final route = ModalRoute.of(context);
    if (route != null) {
      _route = route;
      trainingRoutes.trainings[route] = widget.workout.id;
    }
  }

  @override
  void dispose() {
    timerSettings.removeListener(_onSettings);
    _runner.removeListener(_onRunner);
    trainingRoutes.trainings.remove(_route);
    _revision.dispose();
    _note.dispose();
    super.dispose();
  }

  void _onSettings() => setState(() {});

  /// The timer went on, also through a touch on its bar.
  void _onRunner() {
    if (!mounted) {
      return;
    }
    setState(() {
      // The page goes on from an exercise that the timer just finished.
      if (_runner.finished != null && _runner.finished == _see) {
        _see = null;
      }
    });
    _revision.value++;
  }

  SessionDraft _fresh(DateTime day) =>
      _controller.freshDraft(widget.workout, day);

  /// Shows [day] with what was entered for it earlier, if there is something.
  void _start(DateTime day) {
    _untouched = _fresh(day).encode();
    final workout = _controller.workoutById(widget.workout.id) ?? widget.workout;
    _isRestored = _controller.draftOf(workout.id, day) != null;
    _use(_controller.openDraft(workout, day));
  }

  void _use(SessionDraft draft) {
    _draft = draft;
    _see = null;
    if (!identical(draft, _runner.draft)) {
      _timer.dropStale();
      if (_isClassic && draft.timer is RestTimer) {
        draft.timer = null;
      }
    }
    _note.text = draft.note;
    _problem = null;
    _unfolded
      ..clear()
      ..addAll(draft.rows.where((row) => row.note.isNotEmpty));
    // A page is built while this runs.
    if (draft.timer != null && !identical(draft, _runner.draft)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(draft, _draft)) {
          _runner.follow(draft);
        }
      });
    }
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _timer.reconcile();
      _time();
      _problem = null;
    });
    _revision.value++;
    _runner.follow(_draft);
    if (_hasChanges) {
      _controller.keepDraft(_draft);
    } else {
      _controller.dropDraft(_draft.workoutId, _draft.origin);
    }
  }

  /// Keeps when this training began, if it is done as it is written down.
  void _time() {
    if (_draft.timer == null &&
        _draft.doneSetCount == 0 &&
        _draft.partsDone.isEmpty) {
      _draft.startedAt = null;
    } else if (_draft.day == _controller.today &&
        _controller.sessionOf(widget.workout.id, _draft.origin) == null) {
      _draft.startedAt ??= _controller.now();
    }
  }

  ExerciseLoad _loadOf(DraftRow row) =>
      _controller.exerciseById(row.exerciseId)?.load ??
      (row.hasLoad ? ExerciseLoad.weight : ExerciseLoad.body);

  /// Whether the marked set [set] beats the record: the one before the stored
  /// training of this day, else that of the exercise.
  bool _isRecord(DraftRow row, int set) {
    if (!row.doneSets.contains(set)) {
      return false;
    }
    final stored = _controller
        .sessionOf(widget.workout.id, _draft.origin)
        ?.entries
        .where((entry) => entry.exerciseId == row.exerciseId)
        .firstOrNull;
    final best = stored != null
        ? stored.bestBefore
        : _controller.exerciseById(row.exerciseId)?.best;
    return best != null && row.resultOf(set).beats(best, _loadOf(row));
  }

  bool _hasRecord(DraftRow row) =>
      row.doneSets.any((set) => _isRecord(row, set));

  String _numberOf(DraftRow row, int set) =>
      formatSet(row.resultOf(set), unit: row.unit, load: _loadOf(row));

  Future<void> _editSet(DraftRow row, int set) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => SetSheet(
      title: '${_nameOf(row)}, set ${set + 1}',
      value: row.resultOf(set),
      unit: row.unit,
      perSide: row.perSide,
      hasLoad: _loadOf(row) != ExerciseLoad.body,
      onChanged: (value, {required andAfter}) {
        if (mounted && set < row.sets) {
          _change(() => row.setValue(set, value, andAfter: andAfter));
        }
      },
    ),
  );

  /// Takes another exercise for [row], for this training only.
  Future<void> _swap(DraftRow row) async {
    final chosen = await Navigator.of(context).push(
      MaterialPageRoute<List<String>>(
        builder: (_) => ExercisePickerScreen(
          controller: _controller,
          chosen: const [],
          swapFor: _controller.exerciseById(row.exerciseId),
          taken: {for (final other in _draft.rows) other.key},
        ),
      ),
    );
    final exercise = _controller.exerciseById(chosen?.firstOrNull);
    if (!mounted || exercise == null || !_draft.rows.contains(row)) {
      return;
    }
    final next = SessionDraft.rowFor(
      exercise,
      null,
      _controller.lastResult(exercise, _draft.day),
    );
    _change(() {
      _draft.swap(row, next);
      _see = next.key;
    });
  }

  Widget _menu(DraftRow row) => PopupMenuButton<void>(
    key: Key('session_menu_${row.key}'),
    tooltip: tr('More', 'Lainnya'),
    icon: const Icon(LucideIcons.ellipsisVertical, size: 20),
    itemBuilder: (_) => [
      PopupMenuItem<void>(
        key: const Key('session_swap'),
        onTap: () => _swap(row),
        child: Text(tr('Swap for today', 'Ganti untuk hari ini')),
      ),
    ],
  );

  void _startOver() {
    _controller.dropDraft(_draft.workoutId, _draft.origin);
    setState(() {
      _isRestored = false;
      _use(_fresh(_draft.origin));
    });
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
    WorkoutSession? stored;
    final isStored = await _controller.saveSession(
      _draft,
      saved: (session) => stored = session,
    );
    if (!mounted) {
      return;
    }
    if (isStored) {
      final session = stored;
      if (session == null) {
        Navigator.of(context).pop();
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => SessionSummaryScreen(
              controller: _controller,
              session: session,
            ),
          ),
        );
      }
    } else {
      setState(() => _problem = _controller.writeError);
    }
  }

  Future<void> _discard() async {
    final confirmed = await confirmLoss(
      context,
      title: tr('Discard this training?', 'Buang latihan ini?'),
      text: tr(
        'What you entered for this training is lost.',
        'Isian latihan ini akan hilang.',
      ),
      action: tr('Discard', 'Buang'),
      cancel: tr('Stay', 'Tetap di sini'),
    );
    if (confirmed && mounted) {
      await _controller.dropDraft(_draft.workoutId, _draft.origin);
      if (mounted) {
        Navigator.of(context).pop();
      }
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
      });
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
    if (_isClassic && row.doneSets.isEmpty) {
      row.flatten();
    }
    row.isDone = !row.isDone;
    if (!row.isDone && timer != null && timer.row == row.key) {
      _timer.stop();
    }
    _see = row.isDone ? _draft.nextOpen(row)?.row.key : row.key;
  });

  /// Opens another exercise. What runs goes on.
  void _look(String key) => setState(() => _see = key);

  /// The exercise that the timer is about: the one that is held, or the one
  /// whose set comes after the rest.
  DraftRow? get _timerRow {
    final timer = _draft.timer;
    final timed = _draft.rowOf(timer?.row);
    return switch (timer) {
      HoldTimer() => timed,
      RestTimer() => _draft.nextOpen(timed, timer.set)?.row ?? timed,
      MoveTimer() || null => null,
    };
  }

  /// The open exercise. Null when all sets are done and none was opened.
  DraftRow? get _current =>
      _draft.rowOf(_see) ?? _timerRow ?? _draft.nextOpen()?.row;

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

  String _nameOf(DraftRow row) => _runner.nameOf(row);

  WorkoutTarget? _targetOf(DraftRow row) =>
      _runner.targetOf(widget.workout.id, row);

  ({int low, int high}) _lengthOf(DraftRow row, int set) =>
      _timer.lengthOfSet(row, set);

  Widget _buildMarks(DraftRow row) => SetMarks(
    rowKey: row.key,
    name: _nameOf(row),
    count: row.sets,
    isTimed: row.unit == ExerciseUnit.seconds,
    stateOf: (set) => _stateOf(row, set),
    onTap: (set) => _tapSet(row, set),
    onMark: (set) => _markSet(row, set),
    numberOf: (set) => _numberOf(row, set),
    onEdit: (set) => _editSet(row, set),
    isRecord: (set) => _isRecord(row, set),
  );

  /// The rest or hold that runs, or null.
  Widget? _buildTimer(TimerPlace place) {
    final timer = _draft.timer;
    final row = _draft.rowOf(timer?.row);
    final moved = _runner.moveOf(_draft);
    if (timer == null || row == null && moved == null) {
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
          detail: _runner.nextText(_draft, timer),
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
      case MoveTimer():
        final lead = timer.lead(now);
        final isLead = lead > Duration.zero;
        final move = moved!.move;
        final total = move.seconds * 1000;
        final left = total - timer.elapsed(now).inMilliseconds;
        final side = !move.perSide
            ? null
            : timer.side == 0
            ? tr('Left', 'Kiri')
            : tr('Right', 'Kanan');
        final next = moved.next;
        return TimerCard(
          key: const Key('timer_card'),
          place: place,
          title: '${moved.part.label}: ${move.name}',
          time: isLead
              ? '${(lead.inMilliseconds / 1000).ceil()}'
              : formatTimer((left / 1000).ceil()),
          detail: [
            ?side,
            if (isLead) tr('Get ready', 'Bersiap'),
            next == null
                ? tr('Last move', 'Gerakan terakhir')
                : tr('Next: ${next.name}', 'Berikutnya: ${next.name}'),
          ].join(' · '),
          share: left / total,
          color: JarvisHue.green.foreground(context),
          actions: [
            if (timer.isPaused)
              action('timer_pause', tr('Resume', 'Lanjut'), _timer.resume)
            else
              action('timer_pause', tr('Pause', 'Jeda'), _timer.pause),
            action(
              'timer_next',
              tr('Next', 'Berikutnya'),
              _timer.nextMove,
              isMain: true,
            ),
            action('timer_stop', tr('Stop', 'Berhenti'), _timer.stop),
          ],
        );
      case HoldTimer():
        final lead = timer.lead(now);
        final isLead = lead > Duration.zero;
        final elapsed = timer.elapsed(now);
        final (:low, :high) = _lengthOf(row!, timer.set);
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
              if (row.isDone && _see == row.key) {
                _see = null;
              }
            }, isMain: true),
          ],
        );
    }
  }

  Widget _timed(TimerPlace place) => ValueListenableBuilder(
    valueListenable: _runner.pulse,
    builder: (context, _, _) => _buildTimer(place) ?? const SizedBox.shrink(),
  );

  /// The button that does the next set of [row], or null.
  Widget? _buildSetButton(DraftRow row) {
    final set = row.openSet();
    final timer = _draft.timer;
    final isOwn = identical(row, _timerRow);
    if (set == null ||
        (isOwn &&
            (timer is HoldTimer || (timer is RestTimer && !timer.isOver)))) {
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
        child: _buildRow(context, row, withMarks: true, hasMenu: false),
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
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final problem = _problem;
        final rows = _draft.rows;
        final height = MediaQuery.sizeOf(context).height;
        // The other layouts have the timer of a set in their own place.
        final isBelow =
            _layout == TrainingLayout.list ||
            _isClassic ||
            _draft.timer is MoveTimer;
        return Scaffold(
          appBar: _SessionBar(
            title: widget.workout.name,
            done: _isClassic ? _draft.doneCount : _draft.doneSetCount,
            total: _isClassic ? rows.length : _draft.setCount,
            countsSets: !_isClassic,
            onTimer: () => _open(
              TimerSettingsPage(
                sounds: SoundSettings(storage: _controller.storage),
              ),
            ),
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
                // On another exercise the timer of B and C is a line.
                if (!isBelow &&
                    _draft.timer != null &&
                    !identical(_current, _timerRow))
                  TrainingBar(
                    runner: _runner,
                    onOpen: () => _look(_timerRow!.key),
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
      ..._buildPart(context, WorkoutPart.warmUp),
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
      ..._buildPart(context, WorkoutPart.coolDown),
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

  /// The line of the warm-up or cool-down, if the workout has one.
  List<Widget> _buildPart(BuildContext context, WorkoutPart part) {
    final moves = _runner.movesOf(widget.workout.id, part);
    if (moves.isEmpty) {
      return const [];
    }
    final isDone = _draft.partsDone.contains(part);
    final isSkipped = _draft.skipped.contains(part);
    final isRunning = _draft.timer?.row == part.stored;
    final isOffered =
        part == WorkoutPart.coolDown &&
        !isDone &&
        !isSkipped &&
        !isRunning &&
        _draft.setCount > 0 &&
        _draft.doneSetCount >= _draft.setCount;
    if (isOffered && !_wasOffered) {
      _bringPartIntoView();
    }
    if (part == WorkoutPart.coolDown) {
      _wasOffered = isOffered;
    }
    return [
      PartCard(
        key: part == WorkoutPart.coolDown
            ? _coolDownCard
            : ValueKey(part.stored),
        part: part,
        moves: moves,
        isDone: isDone,
        isSkipped: isSkipped,
        isRunning: isRunning,
        isOffered: isOffered,
        onTick: () => _change(() => _timer.togglePart(part)),
        onStart: () => _change(() => _timer.startPart(part)),
        onSkip: () => _change(() => _timer.skipPart(part)),
      ),
      const SizedBox(height: 12),
    ];
  }

  void _bringPartIntoView() =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final card = _coolDownCard.currentContext;
        if (card != null && card.mounted) {
          Scrollable.ensureVisible(
            card,
            duration: moveDuration(card),
            alignment: 0.5,
          );
        }
      });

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
        : '${tr('Last', 'Terakhir')} '
              '${formatResult(last, load: _loadOf(row))}, '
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: InkWell(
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
                          Text(
                            _targetAndLast(row),
                            style: textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _menu(row),
              ],
            ),
            const SizedBox(height: 6),
            _buildMarks(row),
            if (identical(row, _timerRow)) ...[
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
    final shownSet = set ?? current.sets - 1;
    final (:low, :high) = _lengthOf(current, shownSet);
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
          if (identical(current, _timerRow))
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
                TextButton(
                  key: const Key('session_value'),
                  onPressed: () => _editSet(current, shownSet),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_hasRecord(current)) ...[
                        const RecordMark(size: 18),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          'Set ${shownSet + 1}: '
                          '${_numberOf(current, shownSet)}',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?button,
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(child: _editLink(current)),
                  _menu(current),
                ],
              ),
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
        if (_hasChanges || _isRestored)
          TextButton(
            key: const Key('session_discard'),
            onPressed: _discard,
            child: Text(tr('Discard', 'Buang')),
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
                if (_isClassic && row.doneSets.isEmpty) {
                  row.flatten();
                }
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
    bool hasMenu = true,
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
                  '${tr('Last', 'Terakhir')} '
                      '${formatResult(last, load: _loadOf(row))}, '
                      '${formatDay(last.day, now: _controller.today)}',
                // The classic page has no marks for the sets.
                if (!withMarks && _hasRecord(row)) tr('Record', 'Rekor'),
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
                        ? _change(() => row.setAmount(value))
                        : count(() => row.setAmount(value)),
                  ),
                ],
              ),
            ),
            if (_isClassic && _loadOf(row) != ExerciseLoad.body)
              KgStepper(
                key: Key('session_kg_$id'),
                value: row.valueOf(0).loadG,
                onChanged: (grams) => count(() => row.setLoad(grams)),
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
              // The classic page has no room for it.
              menu: hasMenu && !_isClassic ? _menu(row) : null,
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
    this.menu,
  });

  final Widget? menu;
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
        Row(
          children: [
            Expanded(
              child: Semantics(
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
            ),
            ?widget.menu,
          ],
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
