import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'exercise_detail_screen.dart';
import 'session_draft.dart';
import 'workout_form_screen.dart';
import 'workout_labels.dart';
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

  WorkoutsController get _controller => widget.controller;
  bool get _hasChanges => _draft.encode() != _untouched;

  @override
  void initState() {
    super.initState();
    _start(widget.day);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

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
    _use(
      kept == null
          ? _fresh(day)
          : SessionDraft.restore(kept, _fresh(day)),
    );
  }

  void _use(SessionDraft draft) {
    _draft = draft;
    _note.text = draft.note;
    _problem = null;
    _unfolded
      ..clear()
      ..addAll(draft.rows.where((row) => row.note.isNotEmpty));
  }

  void _change(VoidCallback change) {
    setState(() {
      change();
      _problem = null;
    });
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
    if (_draft.doneCount == 0) {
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

  Future<void> _open(Widget page) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => page));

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
        return SubPage(
          title: widget.workout.name,
          button: rows.isEmpty
              ? null
              : Column(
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
          children: [
            if (_isRestored)
              NoticeCard(
                icon: LucideIcons.pencil,
                hue: JarvisHue.orange,
                title: tr(
                  'Your entries are still here',
                  'Isian Anda masih ada',
                ),
                subtitle: tr('They were not saved yet', 'Belum disimpan'),
                action: tr('Start over', 'Ulangi'),
                actionKey: const Key('session_start_over'),
                onAction: _startOver,
              ),
            AppCard(
              children: [
                ValueRow(
                  key: const Key('session_day'),
                  icon: LucideIcons.calendarDays,
                  label: tr('Day', 'Hari'),
                  value: formatDay(_draft.day, now: _controller.today),
                  onTap: _pickDay,
                ),
                if (rows.isNotEmpty) _buildProgress(),
              ],
            ),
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
              ),
            for (final row in rows) _buildRow(context, row),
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
          ],
        );
      },
    ),
  );

  Widget _buildProgress() {
    final rows = _draft.rows;
    final done = _draft.doneCount;
    final isAll = done == rows.length;
    return AppRow(
      minHeight: 52,
      padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
      title: tr('$done of ${rows.length} done', '$done dari ${rows.length} selesai'),
      trailing: TextButton(
        key: const Key('session_mark_all'),
        onPressed: () => _change(() {
          for (final row in rows) {
            row.isDone = !isAll;
          }
        }),
        child: Text(
          isAll ? tr('Clear marks', 'Hapus tanda') : tr('Mark all', 'Tandai semua'),
        ),
      ),
    );
  }

  Widget _buildRow(BuildContext context, DraftRow row) {
    final exercise = _controller.exerciseById(row.exerciseId);
    final workout = _controller.workoutById(widget.workout.id);
    final target =
        workout?.exercises
            .where((planned) => planned.exerciseId == row.exerciseId)
            .firstOrNull
            ?.target ??
        exercise?.target;
    final last = exercise == null
        ? null
        : _controller.lastResult(exercise, _draft.day);
    final name = exercise?.name ?? row.name;
    final id = row.exerciseId ?? row.name;
    // A changed number tells that the exercise was done.
    void count(VoidCallback change) => _change(() {
      change();
      row.isDone = true;
    });
    return AppCard(
      key: Key('session_row_$id'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppRow(
              minHeight: 60,
              padding: const EdgeInsets.fromLTRB(16, 6, 5, 6),
              title: name,
              titleStyle: Theme.of(context).textTheme.titleMedium,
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
              trailing: CircleButton(
                key: Key('session_done_$id'),
                fill: row.isDone ? CircleFill.full : CircleFill.empty,
                label: name,
                size: 28,
                onPressed: () => _change(() => row.isDone = !row.isDone),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
              child: StepperRow(
                children: [
                  NumberStepper(
                    key: Key('session_sets_$id'),
                    label: tr('Sets', 'Set'),
                    value: row.sets,
                    max: maxSets,
                    onChanged: (value) => count(() => row.sets = value),
                  ),
                  AmountStepper(
                    key: Key('session_amount_$id'),
                    label: unitName(row.unit, perSide: row.perSide),
                    unit: row.unit,
                    value: row.amount,
                    onChanged: (value) => count(() => row.amount = value),
                  ),
                ],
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
