import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/models/semester.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../tasks/course_sheet.dart';
import '../workouts/workout_widgets.dart' show NumberStepper, ProblemText;
import 'grades_controller.dart';
import 'simulation_screen.dart';

/// Adds a course with its grade, or changes [grade].
class GradeFormScreen extends StatefulWidget {
  const GradeFormScreen({
    super.key,
    required this.controller,
    required this.courses,
    required this.semesters,
    this.grade,
    this.semesterId,
  });

  final GradesController controller;
  final List<String> courses;
  final List<Semester> semesters;
  final CourseGrade? grade;

  /// Where a new course is put at first.
  final String? semesterId;

  @override
  State<GradeFormScreen> createState() => _GradeFormScreenState();
}

class _GradeFormScreenState extends State<GradeFormScreen> {
  static const _mostCredits = 24;

  /// Stands for no semester in the list of choices.
  static const _noSemester = '';

  late final CourseGrade? _grade = widget.grade;
  late String? _course = _grade?.course;
  late int _credits = _grade?.credits ?? 3;
  late String? _semesterId = _grade == null
      ? widget.semesterId
      : _grade.semesterId;

  /// The newest one, because the simulation can store it as well.
  late String? _letter = _grade?.letter;
  String? _problem;

  GradesController get _controller => widget.controller;

  Future<void> _pickCourse() async {
    final picked = await pickCourse(context, widget.courses, _course);
    if (picked != null && mounted) {
      setState(() => _course = picked);
    }
  }

  Future<void> _pickSemester() async {
    final picked = await pickOption(context, {
      for (final semester in widget.semesters) semester.id: semester.name,
      _noSemester: tr('Without a semester', 'Tanpa semester'),
    }, _semesterId ?? _noSemester);
    if (picked != null && mounted) {
      setState(() => _semesterId = picked == _noSemester ? null : picked);
    }
  }

  Future<void> _simulate(CourseGrade grade) async {
    await openSimulation(context, _controller, grade.id);
    if (mounted) {
      setState(() => _letter = _controller.gradeById(grade.id)?.letter);
    }
  }

  Future<void> _save() async {
    final course = _course;
    setState(
      () => _problem = course == null
          ? tr('Choose the course.', 'Pilih mata pelajarannya.')
          : null,
    );
    if (course == null) {
      return;
    }
    _finish(
      await _controller.save({
        'course': course,
        'credits': _credits,
        'semester_id': _semesterId,
        'letter': _letter,
      }, id: _grade?.id),
    );
  }

  Future<void> _remove(CourseGrade grade) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('grade', 'nilai'),
      name: grade.course,
    );
    if (isSure) {
      _finish(await _controller.remove(grade.id));
    }
  }

  void _finish(bool isDone) {
    if (!mounted) {
      return;
    }
    if (isDone) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final grade = _grade;
    final semester = widget.semesters
        .where((semester) => semester.id == _semesterId)
        .firstOrNull;
    return SubPage(
      title: grade == null
          ? tr('Add a course', 'Tambah mata pelajaran')
          : tr('Change the grade', 'Ubah nilai'),
      actions: [
        if (grade != null)
          IconButton(
            key: const Key('grade_delete'),
            tooltip: tr('Delete', 'Hapus'),
            onPressed: () => _remove(grade),
            icon: const Icon(LucideIcons.trash2, size: 22),
          ),
        const SizedBox(width: 4),
      ],
      button: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (_problem case final problem?)
              ProblemText(problem, key: const Key('grade_problem')),
            MainButton(
              key: const Key('grade_save'),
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
              key: const Key('grade_course'),
              icon: LucideIcons.graduationCap,
              label: tr('Course', 'Mata pelajaran'),
              value: _course ?? tr('Choose', 'Pilih'),
              onTap: _pickCourse,
            ),
            ValueRow(
              key: const Key('grade_semester'),
              icon: LucideIcons.calendarRange,
              label: tr('Semester', 'Semester'),
              value: semester?.name ?? tr('None', 'Tidak ada'),
              onTap: _pickSemester,
            ),
          ],
        ),
        NumberStepper(
          key: const Key('grade_credits'),
          label: tr('Credits', 'SKS'),
          value: _credits,
          min: 0,
          max: _mostCredits,
          onChanged: (value) => setState(() => _credits = value),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(
              tr('Grade', 'Nilai huruf'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final letter in [
                  null,
                  for (final item
                      in _controller.grades?.scale ?? const <ScaleLetter>[])
                    item.letter,
                ])
                  ChoicePill(
                    key: Key('grade_letter_${letter ?? 'none'}'),
                    label: letter ?? tr('Not yet', 'Belum ada'),
                    isSelected: letter == _letter,
                    onTap: () => setState(() => _letter = letter),
                  ),
              ],
            ),
          ],
        ),
        if (grade != null)
          AppCard(
            children: [
              ValueRow(
                key: const Key('grade_simulate'),
                icon: LucideIcons.calculator,
                label: tr('Simulation', 'Simulasi'),
                onTap: () => _simulate(grade),
              ),
            ],
          ),
      ],
    );
  }
}
