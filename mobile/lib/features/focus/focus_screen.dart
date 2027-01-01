import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/focus_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart';
import '../habits/progress_ring.dart';
import '../tasks/course_sheet.dart';
import '../tasks/task_labels.dart';
import '../workouts/workout_widgets.dart' show NumberStepper;
import 'focus_controller.dart';
import 'focus_labels.dart';
import 'study_time_screen.dart';

/// Time to work on one thing, with breaks in between.
class FocusScreen extends StatefulWidget {
  const FocusScreen({
    super.key,
    required this.controller,
    required this.tasks,
    required this.courses,
    this.showsClassHint = true,
  });

  final FocusController controller;

  /// The open tasks to choose from.
  final List<TaskItem> Function() tasks;

  /// The courses to choose from.
  final List<String> Function() courses;

  /// Off when the schedule is hidden on the page with all features.
  final bool showsClassHint;

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> {
  late final Timer _seconds;
  late final AppLifecycleListener _lifecycle;
  bool _wasOpen = false;

  FocusController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.load();
    _wasOpen = _controller.isOpen;
    _controller.addListener(_remember);
    _seconds = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _tick(),
    );
    _lifecycle = AppLifecycleListener(onResume: _controller.load);
  }

  @override
  void dispose() {
    _controller.removeListener(_remember);
    _seconds.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _remember() => _wasOpen = _controller.isOpen;

  void _tick() {
    final session = _controller.session;
    if (!_wasOpen || (session?.isPaused ?? true)) {
      return;
    }
    if (!_controller.isOpen) {
      _wasOpen = false;
      HapticFeedback.heavyImpact();
    }
    setState(() {});
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<bool> _run(Future<bool> Function() action) async {
    final isDone = await action();
    if (!mounted) {
      return isDone;
    }
    if (_controller.errorMessage case final message? when !isDone) {
      _say(message);
    }
    return isDone;
  }

  Future<void> _stop() async {
    final session = _controller.session;
    if (await _run(_controller.stop) &&
        mounted &&
        session != null &&
        !session.isBreak) {
      final stopped = _controller.session;
      final minutes = stopped?.id == session.id ? stopped!.minutes : 0;
      _say(
        minutes == 0
            ? tr(
                'Less than a minute, so nothing was counted.',
                'Belum satu menit, jadi tidak dihitung.',
              )
            : tr(
                '${formatMinutes(minutes)} counted.',
                '${formatMinutes(minutes)} dihitung.',
              ),
      );
    }
  }

  Future<void> _pickTask() async {
    final tasks = widget.tasks();
    final picked = await showFinanceSheet<TaskItem>(
      context,
      (_) => _TaskSheet(tasks: tasks, selected: _controller.wish.taskId),
    );
    if (picked != null) {
      _controller.setWish((
        taskId: picked.id,
        title: picked.title,
        course: picked.projectTag ?? _controller.wish.course,
      ));
    }
  }

  Future<void> _pickCourse() async {
    final wish = _controller.wish;
    final picked = await pickCourse(context, widget.courses(), wish.course);
    if (picked != null) {
      _controller.setWish((
        taskId: wish.taskId,
        title: wish.title,
        course: picked,
      ));
    }
  }

  void _openStudyTime() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StudyTimeScreen(
        controller: _controller,
        showsClassHint: widget.showsClassHint,
      ),
    ),
  );

  void _openLengths() => showFinanceSheet<void>(
    context,
    (_) => _LengthsSheet(controller: _controller),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final state = _controller.state;
      return Scaffold(
        appBar: SubPageBar(
          title: tr('Focus', 'Fokus'),
          actions: [
            IconButton(
              key: const Key('focus_study_time'),
              tooltip: tr('Study time', 'Jam belajar'),
              onPressed: _openStudyTime,
              icon: const Icon(LucideIcons.chartColumn, size: 22),
            ),
            IconButton(
              key: const Key('focus_lengths'),
              tooltip: tr('Set the lengths', 'Atur lama fokus'),
              onPressed: state == null ? null : _openLengths,
              icon: const Icon(LucideIcons.settings, size: 22),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: SafeArea(
          top: false,
          child: state == null
              ? _buildWaiting()
              : LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: _controller.isOpen
                          ? _buildOpen(context, state, state.session!)
                          : _buildIdle(context, state),
                    ),
                  ),
                ),
        ),
      );
    },
  );

  Widget _buildWaiting() {
    final error = _controller.errorMessage;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: error == null
          ? const Center(child: CircularProgressIndicator())
          : Align(
              alignment: Alignment.topCenter,
              child: NoticeCard(
                icon: LucideIcons.circleAlert,
                hue: JarvisHue.red,
                title: tr('Something went wrong', 'Ada yang gagal'),
                subtitle: error,
                action: tr('Try again', 'Coba lagi'),
                actionKey: const Key('focus_retry'),
                onAction: _controller.load,
              ),
            ),
    );
  }

  Widget _buildOpen(
    BuildContext context,
    FocusState state,
    FocusSession session,
  ) {
    final left = _controller.left;
    final next = state.next;
    final isBusy = _controller.isSaving;
    final planned = session.plannedMinutes;
    return Column(
      children: [
        const SizedBox(height: 24),
        _Work(
          title: session.isBreak
              ? tr('Break', 'Istirahat')
              : session.title ??
                    (session.course == null ? tr('Focus', 'Fokus') : null),
          course: session.course,
        ),
        const SizedBox(height: 32),
        _Clock(
          share:
              left.inMilliseconds / Duration(minutes: planned).inMilliseconds,
          isBreak: session.isBreak,
          time: formatCountdown(left),
          detail: session.isPaused
              ? tr('paused', 'dijeda')
              : tr('of $planned minutes', 'dari $planned menit'),
        ),
        const SizedBox(height: 24),
        _Dots(
          rounds: state.rounds,
          done: session.isBreak ? session.round : session.round - 1,
          present: session.isBreak ? null : session.round,
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            session.isBreak
                ? tr(
                    'Then session ${next.round} of ${state.rounds}',
                    'Lalu sesi ${next.round} dari ${state.rounds}',
                  )
                : tr(
                    'Session ${session.round} of ${state.rounds}, then a '
                        'break of ${next.minutes} minutes',
                    'Sesi ${session.round} dari ${state.rounds}, lalu '
                        'istirahat ${next.minutes} menit',
                  ),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 32),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 20,
          children: [
            _RoundButton(
              key: const Key('focus_restart'),
              icon: LucideIcons.rotateCcw,
              label: tr('Restart', 'Ulangi'),
              onPressed: isBusy ? null : () => _run(_controller.restart),
            ),
            session.isPaused
                ? _RoundButton(
                    key: const Key('focus_resume'),
                    icon: LucideIcons.play,
                    label: tr('Go on', 'Lanjut'),
                    isMain: true,
                    onPressed: isBusy ? null : () => _run(_controller.resume),
                  )
                : _RoundButton(
                    key: const Key('focus_pause'),
                    icon: LucideIcons.pause,
                    label: tr('Pause', 'Jeda'),
                    isMain: true,
                    onPressed: isBusy ? null : () => _run(_controller.pause),
                  ),
            _RoundButton(
              key: const Key('focus_stop'),
              icon: LucideIcons.square,
              label: tr('Finish', 'Selesai'),
              onPressed: isBusy ? null : _stop,
            ),
          ],
        ),
        if (_controller.alarmIsBlocked) ...[
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              tr(
                '$assistantName may not show notifications, so the end does not ring.',
                '$assistantName belum boleh menampilkan notifikasi, jadi akhir sesi '
                    'tidak berbunyi.',
              ),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  /// Before a session, and between two of them.
  Widget _buildIdle(BuildContext context, FocusState state) {
    final next = state.next;
    final wish = _controller.wish;
    final session = state.session;
    final isBusy = _controller.isSaving;
    return Column(
      children: [
        const SizedBox(height: 24),
        if (next.isBreak)
          _Work(
            title: tr(
              'Session ${next.round} is done',
              'Sesi ${next.round} selesai',
            ),
            course: null,
          )
        else if (session?.isBreak ?? false)
          _Work(
            title: tr('The break is over', 'Istirahat selesai'),
            course: null,
          ),
        const SizedBox(height: 24),
        _Clock(
          share: 1,
          isBreak: next.isBreak,
          time: formatClock(next.minutes, 0),
          detail: next.isBreak
              ? tr('minutes of break', 'menit istirahat')
              : tr('minutes of focus', 'menit fokus'),
        ),
        const SizedBox(height: 24),
        _Dots(
          rounds: state.rounds,
          done: next.isBreak ? next.round : next.round - 1,
          present: next.isBreak ? null : next.round,
        ),
        const SizedBox(height: 10),
        Text(
          next.isBreak
              ? tr(
                  '${next.round} of ${state.rounds} sessions',
                  '${next.round} dari ${state.rounds} sesi',
                )
              : tr(
                  'Session ${next.round} of ${state.rounds}',
                  'Sesi ${next.round} dari ${state.rounds}',
                ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppCard(
            children: [
              ValueRow(
                key: const Key('focus_task'),
                icon: LucideIcons.listChecks,
                label: tr('Task', 'Tugas'),
                value: wish.title ?? tr('Choose', 'Pilih'),
                onTap: _pickTask,
                onClear: wish.taskId == null && wish.title == null
                    ? null
                    : () => _controller.setWish((
                        taskId: null,
                        title: null,
                        course: wish.course,
                      )),
              ),
              ValueRow(
                key: const Key('focus_course'),
                icon: LucideIcons.graduationCap,
                label: tr('Category', 'Kategori'),
                value: wish.course ?? tr('Choose', 'Pilih'),
                onTap: _pickCourse,
                onClear: wish.course == null
                    ? null
                    : () => _controller.setWish((
                        taskId: wish.taskId,
                        title: wish.title,
                        course: null,
                      )),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MainButton(
                key: const Key('focus_start'),
                label: next.isBreak
                    ? tr('Start the break', 'Mulai istirahat')
                    : tr('Start to focus', 'Mulai fokus'),
                isBusy: isBusy,
                onPressed: () => _run(
                  next.isBreak
                      ? _controller.startBreak
                      : _controller.startFocus,
                ),
              ),
              if (next.isBreak) ...[
                const SizedBox(height: 4),
                TextButton(
                  key: const Key('focus_skip_break'),
                  onPressed: isBusy ? null : () => _run(_controller.startFocus),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(
                      JarvisSpacing.minTouchTarget,
                    ),
                  ),
                  child: Text(
                    tr('Focus without a break', 'Fokus tanpa istirahat'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// What is worked on.
class _Work extends StatelessWidget {
  const _Work({required this.title, required this.course});

  final String? title;
  final String? course;

  @override
  Widget build(BuildContext context) {
    final title = this.title;
    final course = this.course;
    final style = Theme.of(context).textTheme.titleLarge;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        spacing: 6,
        children: [
          if (course != null && title != null)
            HueTag(course, courseHue(course)),
          Text(
            title ?? course ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: style,
          ),
        ],
      ),
    );
  }
}

/// The time in a ring, which empties.
class _Clock extends StatelessWidget {
  const _Clock({
    required this.share,
    required this.isBreak,
    required this.time,
    required this.detail,
  });

  static const double _size = 268;

  final double share;
  final bool isBreak;
  final String time;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    return ProgressRing(
      share: share.clamp(0.0, 1.0),
      size: _size,
      width: 12,
      color: isBreak ? JarvisHue.green.foreground(context) : null,
      child: Center(
        // The figure is large already, and the ring does not grow.
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FittedBox(
                child: Text(
                  time,
                  key: const Key('focus_time'),
                  style: textTheme.displaySmall?.copyWith(
                    fontSize: 60,
                    height: 1.1,
                    letterSpacing: -2,
                    color: tokens.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The sessions of a row.
class _Dots extends StatelessWidget {
  const _Dots({required this.rounds, required this.done, this.present});

  final int rounds;
  final int done;

  /// The session that is next or runs.
  final int? present;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return ExcludeSemantics(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 8,
        children: [
          for (var round = 1; round <= rounds; round++)
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: round <= done
                    ? tokens.brandAccent
                    : round == present
                    ? null
                    : tokens.bgSurfaceRaised,
                border: round == present
                    ? Border.all(color: tokens.brandAccent, width: 2)
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.isMain = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool isMain;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final size = isMain ? 76.0 : 56.0;
    return SizedBox(
      width: 84,
      child: Column(
        children: [
          SizedBox(
            height: 76,
            child: Center(
              child: Semantics(
                button: true,
                label: label,
                child: Material(
                  color: isMain ? tokens.brandAccent : tokens.bgSurfaceRaised,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onPressed,
                    child: SizedBox.square(
                      dimension: size,
                      child: Icon(
                        icon,
                        size: isMain ? 30 : 22,
                        color: isMain
                            ? tokens.brandOnAccent
                            : tokens.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, style: Theme.of(context).textTheme.bodySmall),
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskSheet extends StatelessWidget {
  const _TaskSheet({required this.tasks, required this.selected});

  final List<TaskItem> tasks;
  final String? selected;

  @override
  Widget build(BuildContext context) => SheetBody(
    title: tr('Task', 'Tugas'),
    children: [
      if (tasks.isEmpty)
        Text(
          tr('There is no open task.', 'Tidak ada tugas yang belum selesai.'),
          style: Theme.of(context).textTheme.bodySmall,
        )
      else
        AppCard(
          children: [
            for (final task in tasks)
              AppRow(
                key: Key('focus_task_${task.id}'),
                title: task.title,
                subtitle: task.projectTag,
                keepsTrailing: true,
                trailing: task.id == selected
                    ? Icon(
                        LucideIcons.check,
                        size: 20,
                        color: context.jarvis.brandAccent,
                      )
                    : null,
                onTap: () => Navigator.of(context).pop(task),
              ),
          ],
        ),
    ],
  );
}

class _LengthsSheet extends StatefulWidget {
  const _LengthsSheet({required this.controller});

  final FocusController controller;

  @override
  State<_LengthsSheet> createState() => _LengthsSheetState();
}

class _LengthsSheetState extends State<_LengthsSheet> {
  static const _longestFocus = 180;
  static const _longestBreak = 60;

  late int _focus = widget.controller.lengths.focus;
  late int _shortBreak = widget.controller.lengths.shortBreak;
  late int _longBreak = widget.controller.lengths.longBreak;
  String? _error;

  Future<void> _save() async {
    final isSaved = await widget.controller.setLengths(
      FocusLengths(
        focus: _focus,
        shortBreak: _shortBreak,
        longBreak: _longBreak,
      ),
    );
    if (!mounted) {
      return;
    }
    if (isSaved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = widget.controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rounds = widget.controller.state?.rounds ?? 4;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => SheetBody(
        title: tr('Lengths in minutes', 'Lama dalam menit'),
        error: _error,
        button: SaveButton(
          key: const Key('focus_lengths_save'),
          isSaving: widget.controller.isSaving,
          onPressed: _save,
        ),
        children: [
          NumberStepper(
            key: const Key('focus_length'),
            label: tr('Focus', 'Fokus'),
            value: _focus,
            max: _longestFocus,
            step: 5,
            onChanged: (value) => setState(() => _focus = value),
          ),
          const SizedBox(height: 12),
          NumberStepper(
            key: const Key('focus_break_length'),
            label: tr('Break', 'Istirahat'),
            value: _shortBreak,
            max: _longestBreak,
            onChanged: (value) => setState(() => _shortBreak = value),
          ),
          const SizedBox(height: 12),
          NumberStepper(
            key: const Key('focus_long_break_length'),
            label: tr(
              'Break after $rounds sessions',
              'Istirahat setelah $rounds sesi',
            ),
            value: _longBreak,
            max: _longestBreak,
            step: 5,
            onChanged: (value) => setState(() => _longBreak = value),
          ),
          const SizedBox(height: 12),
          Text(
            tr(
              'Counts from the next session on.',
              'Berlaku mulai sesi berikutnya.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
