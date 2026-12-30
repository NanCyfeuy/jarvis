import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/semester.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../../shared/widgets/weekday_picker.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/course_sheet.dart';
import '../tasks/task_labels.dart';
import 'class_labels.dart';
import 'classes_controller.dart';
import 'semesters_screen.dart';

/// Adds a class on one or more days, or changes [item].
class ClassFormScreen extends StatefulWidget {
  const ClassFormScreen({
    super.key,
    required this.controller,
    this.item,
    this.semesterId,
  });

  final ClassesController controller;
  final ClassItem? item;

  /// Where a new class goes at first.
  final String? semesterId;

  @override
  State<ClassFormScreen> createState() => _ClassFormScreenState();
}

class _ClassFormScreenState extends State<ClassFormScreen> {
  static const _firstStart = 8 * 60;
  static const _firstLength = 100;
  static const _lastMinute = 24 * 60 - 1;

  /// Stands for no reminder in the list of choices.
  static const _noReminder = -1;

  /// Stands for the reminder of the semester in the list of choices.
  static const _ofSemester = -2;

  late final ClassItem? _item = widget.item;

  /// Without a semester, a new class starts with the reminder and the last day
  /// of another one.
  late final ClassItem? _model =
      _item ??
      (_semesterId == null
          ? _controller.current
                .where((item) => item.semesterId == null)
                .firstOrNull
          : null);

  late final TextEditingController _place = TextEditingController(
    text: _item?.place,
  );
  late final TextEditingController _note = TextEditingController(
    text: _item?.note,
  );
  late String _course = _item?.course ?? '';
  late final Set<int> _weekdays = {?_item?.weekday};
  late int _start = _item?.start ?? _firstStart;
  late int _end = _item?.end ?? _firstStart + _firstLength;
  late String? _semesterId = _item == null
      ? widget.semesterId
      : _item.semesterId;
  late bool _followsSemester = _item?.followsSemester ?? _semesterId != null;
  late int? _remindMinutes = _model?.remindMinutes;
  late DateTime? _until = _model?.semesterId == null ? _model?.until : null;
  String? _problem;

  ClassesController get _controller => widget.controller;

  @override
  void dispose() {
    _place.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickCourse() async {
    final picked = await pickCourse(
      context,
      _controller.courseChoices,
      _course,
    );
    if (picked != null && mounted) {
      setState(() => _course = picked);
    }
  }

  Future<int?> _pickTime(int minutes) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60),
    );
    return picked == null || !mounted ? null : picked.hour * 60 + picked.minute;
  }

  Future<void> _pickStart() async {
    final picked = await _pickTime(_start);
    if (picked != null) {
      setState(() {
        // The class keeps its length.
        final length = _end > _start ? _end - _start : _firstLength;
        _start = picked;
        _end = min(picked + length, _lastMinute);
      });
    }
  }

  Future<void> _pickEnd() async {
    final picked = await _pickTime(_end);
    if (picked != null) {
      setState(() => _end = picked);
    }
  }

  Semester? get _semester => _controller.semester(_semesterId);

  bool get _usesSemesterReminder => _followsSemester && _semester != null;

  String get _semesterReminder => tr(
    'As the semester: ${formatClassReminder(_semester?.remindMinutes)}',
    'Ikut semester: ${formatClassReminder(_semester?.remindMinutes)}',
  );

  Future<void> _pickReminder() async {
    final own = _remindMinutes ?? _noReminder;
    final picked = await pickOption(context, {
      if (_semester != null) _ofSemester: _semesterReminder,
      for (final minutes in {_noReminder, 0, 10, 15, 30, 60, own})
        minutes: formatClassReminder(minutes == _noReminder ? null : minutes),
    }, _usesSemesterReminder ? _ofSemester : own);
    if (picked != null && mounted) {
      setState(() {
        _followsSemester = picked == _ofSemester;
        if (!_followsSemester) {
          _remindMinutes = picked == _noReminder ? null : picked;
        }
      });
    }
  }

  Future<void> _pickSemester() async {
    final picked = await pickOption(context, {
      for (final semester in _controller.semesters) semester.id: semester.name,
      kNoSemester: tr('Without a semester', 'Tanpa semester'),
    }, _semesterId ?? kNoSemester);
    if (picked != null && mounted) {
      setState(() {
        final hadNone = _semesterId == null;
        _semesterId = picked == kNoSemester ? null : picked;
        if (hadNone && _semesterId != null && _remindMinutes == null) {
          _followsSemester = true;
        }
      });
    }
  }

  Future<void> _pickUntil() async {
    final today = _controller.today;
    final present = _until;
    final picked = await showDatePicker(
      context: context,
      initialDate: present ?? today,
      firstDate: present != null && present.isBefore(today) ? present : today,
      lastDate: DateTime(max(today.year, present?.year ?? 0) + 5),
    );
    if (picked != null && mounted) {
      setState(() => _until = picked);
    }
  }

  void _chooseDay(int weekday) => setState(() {
    if (_item != null) {
      _weekdays
        ..clear()
        ..add(weekday);
    } else if (!_weekdays.remove(weekday)) {
      _weekdays.add(weekday);
    }
  });

  static String _timeText(int minutes) =>
      '${'${minutes ~/ 60}'.padLeft(2, '0')}:'
      '${'${minutes % 60}'.padLeft(2, '0')}';

  Future<void> _save() async {
    final problem = _course.isEmpty
        ? tr('Choose the course.', 'Pilih mata kuliahnya.')
        : _weekdays.isEmpty
        ? tr('Choose at least one day.', 'Pilih minimal satu hari.')
        : _end <= _start
        ? tr(
            'The class must end after it starts.',
            'Jam selesai harus setelah jam mulai.',
          )
        : null;
    setState(() => _problem = problem);
    if (problem != null) {
      return;
    }
    final item = _item;
    final until = _semesterId == null ? _until : null;
    final isSaved = await _controller.save({
      'course': _course,
      if (item == null)
        'weekdays': _weekdays.toList()..sort()
      else
        'weekday': _weekdays.single,
      'start_time': _timeText(_start),
      'end_time': _timeText(_end),
      'place': _place.text.trim(),
      'note': _note.text.trim(),
      'remind_minutes': _remindMinutes,
      'until': until == null ? null : dateOnly(until),
      'semester_id': _semesterId,
      'follows_semester': _usesSemesterReminder,
    }, id: item?.id);
    _finish(isSaved);
  }

  Future<void> _remove(ClassItem item) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('class', 'kuliah'),
      name:
          '${item.course}, ${weekdayName(item.weekday)} '
          '${formatClassTime(item)}',
    );
    if (isSure) {
      _finish(await _controller.remove(item.id));
    }
  }

  void _finish(bool succeeded) {
    if (!mounted) {
      return;
    }
    if (succeeded) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final overlaps = _controller.overlapping(
      _weekdays,
      _start,
      _end,
      semesterId: _semesterId,
      exceptId: item?.id,
    );
    return SubPage(
      title: item == null
          ? tr('New class', 'Kuliah baru')
          : tr('Edit class', 'Ubah kuliah'),
      actions: [
        if (item != null)
          IconButton(
            key: const Key('class_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(item),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Next to the button, so that it is seen on a small screen too.
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _message(
                  problem,
                  context.jarvis.semanticDanger,
                  key: const Key('class_problem'),
                ),
              ),
            MainButton(
              key: const Key('class_save'),
              label: tr('Save', 'Simpan'),
              isBusy: _controller.isSaving,
              onPressed: _save,
            ),
          ],
        ),
      ),
      children: [
        AppCard(
          children: [
            ValueRow(
              key: const Key('class_course'),
              icon: LucideIcons.graduationCap,
              label: tr('Course', 'Mata kuliah'),
              value: tr('Choose', 'Pilih'),
              valueWidget: _course.isEmpty
                  ? null
                  : HueTag(_course, courseHue(_course)),
              onTap: _pickCourse,
            ),
          ],
        ),
        AppCard(
          title: item == null
              ? tr('Days, one or more', 'Hari, boleh lebih dari satu')
              : tr('Day', 'Hari'),
          children: [
            WeekdayPicker(
              keyPrefix: 'class_weekday',
              selected: _weekdays,
              onTap: _chooseDay,
            ),
          ],
        ),
        _buildTimes(),
        if (overlaps.isNotEmpty)
          _message(
            [
              for (final other in overlaps)
                '${tr('Overlaps with', 'Bentrok dengan')} ${other.course}, '
                    '${weekdayName(other.weekday)} ${formatClassTime(other)}',
            ].join('\n'),
            context.jarvis.semanticWarning,
            key: const Key('class_overlap'),
          ),
        AppCard(
          title: tr('Place', 'Tempat'),
          children: [
            CardField(
              key: const Key('class_place'),
              controller: _place,
              maxLength: 100,
              hint: tr('Room 201', 'Ruang 201'),
            ),
          ],
        ),
        _buildValues(),
        AppCard(
          title: tr('Note', 'Catatan'),
          children: [
            CardField(
              key: const Key('class_note'),
              controller: _note,
              maxLength: 1000,
              maxLines: null,
              hint: tr('Lecturer, what to bring', 'Dosen, yang perlu dibawa'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTimes() => AppCard(
    children: [
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: _TimeField(
                key: const Key('class_start'),
                label: tr('Start', 'Mulai'),
                minutes: _start,
                onTap: _pickStart,
              ),
            ),
            const VerticalDivider(width: 1, indent: 10, endIndent: 10),
            Expanded(
              child: _TimeField(
                key: const Key('class_end'),
                label: tr('End', 'Selesai'),
                minutes: _end,
                onTap: _pickEnd,
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _buildValues() {
    final until = _until;
    return AppCard(
      children: [
        ValueRow(
          key: const Key('class_reminder'),
          icon: LucideIcons.bell,
          label: tr('Reminder', 'Pengingat'),
          value: _usesSemesterReminder
              ? tr('As the semester', 'Ikut semester')
              : formatClassReminder(_remindMinutes),
          onTap: _pickReminder,
        ),
        if (_controller.semesters.isNotEmpty)
          ValueRow(
            key: const Key('class_semester'),
            icon: LucideIcons.calendarRange,
            label: tr('Semester', 'Semester'),
            value: _semester?.name ?? tr('None', 'Tidak ada'),
            onTap: _pickSemester,
          ),
        if (_semesterId == null)
          ValueRow(
            key: const Key('class_until'),
            icon: LucideIcons.calendarDays,
            label: tr('Last day', 'Berlaku sampai'),
            value: until == null
                ? tr('No end', 'Tanpa batas')
                : formatShortDay(until, now: _controller.today),
            onTap: _pickUntil,
            onClear: until == null ? null : () => setState(() => _until = null),
          ),
      ],
    );
  }

  Widget _message(String text, Color color, {required Key key}) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      key: key,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color),
    ),
  );
}

/// One end of the class, large enough to read at a glance.
class _TimeField extends StatelessWidget {
  const _TimeField({
    super.key,
    required this.label,
    required this.minutes,
    required this.onTap,
  });

  final String label;
  final int minutes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label, style: textTheme.bodySmall),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatMinutes(minutes),
                  style: textTheme.headlineSmall?.copyWith(
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
