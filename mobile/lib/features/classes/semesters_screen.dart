import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/semester.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../workouts/workout_widgets.dart' show AddRow;
import 'class_labels.dart';
import 'classes_controller.dart';

/// Stands for the classes that belong to no semester.
const String kNoSemester = '';

/// Lets the user choose the semester to show. Pops its id, or [kNoSemester].
class SemestersScreen extends StatelessWidget {
  const SemestersScreen({super.key, required this.controller});

  final ClassesController controller;

  Future<void> _openForm(BuildContext context, [Semester? semester]) async {
    final navigator = Navigator.of(context);
    final id = await navigator.push(
      MaterialPageRoute<String>(
        builder: (_) =>
            SemesterFormScreen(controller: controller, semester: semester),
      ),
    );
    // A new semester is what the user wants to fill next.
    if (id != null && semester == null && navigator.mounted) {
      navigator.pop(id);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final today = controller.today;
      final loose = controller.classesOf(null).length;
      return SubPage(
        title: tr('Semesters', 'Semester'),
        children: [
          AppCard(
            children: [
              for (final semester in controller.semesters)
                AppRow(
                  key: Key('semester_${semester.id}'),
                  minHeight: 68,
                  leading: IconBubble(
                    LucideIcons.calendarRange,
                    semester.isEnded(today) ? JarvisHue.grey : JarvisHue.blue,
                    size: 36,
                  ),
                  title: semester.name,
                  subtitle:
                      '${semesterState(semester, today)} · '
                      '${formatShortDay(semester.start, now: today)} – '
                      '${formatShortDay(semester.end, now: today)}\n'
                      '${classCount(controller.classesOf(semester.id).length)}',
                  onTap: () => Navigator.of(context).pop(semester.id),
                  keepsTrailing: true,
                  trailing: IconButton(
                    key: Key('semester_edit_${semester.id}'),
                    tooltip: tr(
                      'Edit ${semester.name}',
                      'Ubah ${semester.name}',
                    ),
                    onPressed: () => _openForm(context, semester),
                    icon: const Icon(LucideIcons.pencil, size: 20),
                  ),
                ),
              if (loose > 0)
                AppRow(
                  key: const Key('semester_none'),
                  minHeight: 60,
                  leading: const IconBubble(
                    LucideIcons.graduationCap,
                    JarvisHue.grey,
                    size: 36,
                  ),
                  title: tr('Without a semester', 'Tanpa semester'),
                  subtitle: classCount(loose),
                  onTap: () => Navigator.of(context).pop(kNoSemester),
                ),
              AddRow(
                key: const Key('semesters_add'),
                label: tr('New semester', 'Semester baru'),
                onTap: () => _openForm(context),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              tr(
                '$assistantName changes the semester by itself, by these dates.',
                '$assistantName berganti semester sendiri menurut tanggalnya.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    },
  );
}

/// Adds a semester or changes [semester]. Pops its id after it was stored.
class SemesterFormScreen extends StatefulWidget {
  const SemesterFormScreen({
    super.key,
    required this.controller,
    this.semester,
  });

  final ClassesController controller;
  final Semester? semester;

  @override
  State<SemesterFormScreen> createState() => _SemesterFormScreenState();
}

class _SemesterFormScreenState extends State<SemesterFormScreen> {
  /// Stands for no reminder in the list of choices.
  static const _noReminder = -1;
  static const _usualReminder = 30;

  late final Semester? _semester = widget.semester;
  late final TextEditingController _name = TextEditingController(
    text: _semester?.name,
  );
  late DateTime? _start = _semester?.start;
  late DateTime? _end = _semester?.end;
  late int? _remindMinutes = _semester == null
      ? _usualReminder
      : _semester.remindMinutes;
  String? _problem;

  ClassesController get _controller => widget.controller;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDay(DateTime? present) async {
    final today = _controller.today;
    final picked = await showDatePicker(
      context: context,
      initialDate: present ?? today,
      firstDate: DateTime(today.year - 6),
      lastDate: DateTime(today.year + 6),
    );
    return mounted ? picked : null;
  }

  Future<void> _pickStart() async {
    final picked = await _pickDay(_start);
    if (picked != null) {
      setState(() => _start = picked);
    }
  }

  Future<void> _pickEnd() async {
    final picked = await _pickDay(_end ?? _start);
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

  Future<void> _save() async {
    final name = _name.text.trim();
    final start = _start;
    final end = _end;
    final problem = name.isEmpty
        ? tr('Give the semester a name.', 'Isi nama semesternya.')
        : start == null || end == null
        ? tr(
            'Choose the first and the last day.',
            'Pilih tanggal mulai dan kuliah terakhir.',
          )
        : !end.isAfter(start)
        ? tr(
            'The last day must come after the first.',
            'Kuliah terakhir harus setelah tanggal mulai.',
          )
        : null;
    setState(() => _problem = problem);
    if (problem != null) {
      return;
    }
    final id = await _controller.saveSemester({
      'name': name,
      'start_day': dateOnly(start!),
      'end_day': dateOnly(end!),
      'remind_minutes': _remindMinutes,
    }, id: _semester?.id);
    _finish(id);
  }

  Future<void> _remove(Semester semester) async {
    final count = _controller.classesOf(semester.id).length;
    final isSure = await confirmDelete(
      context,
      kind: tr('semester', 'semester'),
      name: count == 0
          ? semester.name
          : tr(
              '${semester.name} with ${classCount(count)}',
              '${semester.name} beserta ${classCount(count)}',
            ),
    );
    if (isSure) {
      _finish(
        await _controller.removeSemester(semester.id) ? semester.id : null,
      );
    }
  }

  void _finish(String? id) {
    if (!mounted) {
      return;
    }
    if (id != null) {
      Navigator.of(context).pop(id);
    } else {
      setState(() => _problem = _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final semester = _semester;
    final today = _controller.today;
    String day(DateTime? value) => value == null
        ? tr('Choose', 'Pilih')
        : '${weekdayShort(value.weekday)}, ${formatShortDay(value, now: today)}';
    return SubPage(
      title: semester == null
          ? tr('New semester', 'Semester baru')
          : tr('Edit semester', 'Ubah semester'),
      actions: [
        if (semester != null)
          IconButton(
            key: const Key('semester_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(semester),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    problem,
                    key: const Key('semester_problem'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.jarvis.semanticDanger,
                    ),
                  ),
                ),
              ),
            MainButton(
              key: const Key('semester_save'),
              label: tr('Save', 'Simpan'),
              isBusy: _controller.isSaving,
              onPressed: _save,
            ),
          ],
        ),
      ),
      children: [
        AppCard(
          title: tr('Name', 'Nama'),
          children: [
            CardField(
              key: const Key('semester_name'),
              controller: _name,
              maxLength: 60,
              hint: tr('Semester 6', 'Semester 6'),
            ),
          ],
        ),
        AppCard(
          children: [
            ValueRow(
              key: const Key('semester_start'),
              icon: LucideIcons.calendarDays,
              label: tr('First day', 'Mulai kuliah'),
              value: day(_start),
              onTap: _pickStart,
            ),
            ValueRow(
              key: const Key('semester_end'),
              icon: LucideIcons.flag,
              label: tr('Last day', 'Kuliah terakhir'),
              value: day(_end),
              onTap: _pickEnd,
            ),
            ValueRow(
              key: const Key('semester_reminder'),
              icon: LucideIcons.bell,
              label: tr('Reminder', 'Pengingat'),
              value: formatClassReminder(_remindMinutes),
              onTap: _pickReminder,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            tr(
              'Every class of the semester follows these. A class can have '
                  'its own reminder.',
              'Semua kuliah di semester ini mengikutinya. Tiap kuliah boleh '
                  'punya pengingat sendiri.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
