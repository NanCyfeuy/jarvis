import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../../shared/widgets/weekday_picker.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/course_sheet.dart';
import '../tasks/task_labels.dart';
import 'class_labels.dart';
import 'classes_controller.dart';

/// Adds a class on one or more days, or changes [item].
class ClassFormScreen extends StatefulWidget {
  const ClassFormScreen({super.key, required this.controller, this.item});

  final ClassesController controller;
  final ClassItem? item;

  @override
  State<ClassFormScreen> createState() => _ClassFormScreenState();
}

class _ClassFormScreenState extends State<ClassFormScreen> {
  static const _firstStart = 8 * 60;
  static const _firstLength = 100;
  static const _lastMinute = 24 * 60 - 1;

  /// Stands for no reminder in the list of choices.
  static const _noReminder = -1;

  late final ClassItem? _item = widget.item;

  /// Most classes of a term share the reminder and the last day, so a new one
  /// starts with those of another.
  late final ClassItem? _model = _item ?? _controller.current.firstOrNull;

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
  late int? _remindMinutes = _model?.remindMinutes;
  late DateTime? _until = _model?.until;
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
    return picked == null || !mounted
        ? null
        : picked.hour * 60 + picked.minute;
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

  Future<void> _pickReminder() async {
    final present = _remindMinutes ?? _noReminder;
    final picked = await pickOption(context, {
      for (final minutes in {_noReminder, 0, 10, 15, 30, 60, present})
        minutes: formatClassReminder(minutes == _noReminder ? null : minutes),
    }, present);
    if (picked != null && mounted) {
      setState(() => _remindMinutes = picked == _noReminder ? null : picked);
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
    final until = _until;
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
        _buildValues(),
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

  Widget _buildValues() {
    final until = _until;
    return AppCard(
      children: [
        ValueRow(
          key: const Key('class_start'),
          icon: LucideIcons.clock,
          label: tr('Start', 'Mulai'),
          value: formatMinutes(_start),
          onTap: _pickStart,
        ),
        ValueRow(
          key: const Key('class_end'),
          icon: LucideIcons.clock,
          label: tr('End', 'Selesai'),
          value: formatMinutes(_end),
          onTap: _pickEnd,
        ),
        ValueRow(
          key: const Key('class_reminder'),
          icon: LucideIcons.bell,
          label: tr('Reminder', 'Pengingat'),
          value: formatClassReminder(_remindMinutes),
          onTap: _pickReminder,
        ),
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
