import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/models/semester.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import '../../shared/widgets/option_sheet.dart';
import '../finance/finance_ui.dart' show showFinanceSheet;
import 'grade_form_screen.dart';
import 'grade_labels.dart';
import 'grade_sheets.dart';
import 'grades_controller.dart';
import 'scale_screen.dart';
import 'simulation_screen.dart';

/// The grades of all semesters and their average.
class GradesScreen extends StatefulWidget {
  const GradesScreen({
    super.key,
    required this.controller,
    required this.courses,
    required this.semesters,
    this.presentSemester,
  });

  final GradesController controller;

  /// The courses to choose from.
  final List<String> Function() courses;
  final List<Semester> Function() semesters;
  final Semester? Function()? presentSemester;

  @override
  State<GradesScreen> createState() => _GradesScreenState();
}

class _GradesScreenState extends State<GradesScreen> {
  GradesController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.load();
  }

  void _openForm([CourseGrade? grade]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GradeFormScreen(
        controller: _controller,
        grade: grade,
        courses: widget.courses(),
        semesters: widget.semesters(),
        semesterId: widget.presentSemester?.call()?.id,
      ),
    ),
  );

  void _openEarlier([GradeTerm? term]) => showFinanceSheet<void>(
    context,
    (_) => EarlierSemesterSheet(controller: _controller, term: term),
  );

  Future<void> _add() async {
    final kind = await pickOption(context, {
      'course': tr('A course', 'Mata pelajaran'),
      'earlier': tr(
        'An earlier semester, only its average',
        'Semester lama, cukup IPS-nya',
      ),
    }, '');
    if (!mounted || kind == null) {
      return;
    }
    kind == 'course' ? _openForm() : _openEarlier();
  }

  Future<void> _simulate() async {
    final all = _controller.courses;
    final open = all.where((grade) => grade.letter == null).toList();
    final choices = open.isEmpty ? all : open;
    if (choices.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr('Add a course first.', 'Tambahkan mata pelajaran dulu.'),
            ),
          ),
        );
      return;
    }
    final id = choices.length == 1
        ? choices.single.id
        : await pickOption(context, {
            for (final grade in choices) grade.id: grade.course,
          }, '');
    if (id != null && mounted) {
      openSimulation(context, _controller, id);
    }
  }

  void _openTerm(GradeTerm term) {
    if (term.earlierId != null) {
      _openEarlier(term);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _TermScreen(
          controller: _controller,
          semesterId: term.semesterId,
          onOpen: _openForm,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final grades = _controller.grades;
      final error = _controller.errorMessage;
      return ListPage(
        title: tr('Grades', 'Nilai'),
        actions: [
          IconButton(
            key: const Key('grades_simulate'),
            tooltip: tr('Simulation', 'Simulasi'),
            onPressed: grades == null ? null : _simulate,
            icon: const Icon(LucideIcons.calculator, size: 22),
          ),
          IconButton(
            key: const Key('grades_add'),
            tooltip: tr('Add grades', 'Tambah nilai'),
            onPressed: grades == null ? null : _add,
            icon: const Icon(LucideIcons.plus, size: 24),
          ),
          const SizedBox(width: 4),
        ],
        children: [
          if (grades != null)
            ..._buildGrades(context, grades)
          else if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('grades_retry'),
              onAction: _controller.load,
            )
          else
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      );
    },
  );

  List<Widget> _buildGrades(BuildContext context, Grades grades) {
    final terms = grades.terms;
    if (terms.isEmpty) {
      return [
        AppCard(
          title: tr('No grades yet', 'Belum ada nilai'),
          children: [
            EmptyText(
              tr(
                'Add the courses of this semester. For earlier semesters the '
                    'average and the credits are enough.',
                'Tambahkan mata pelajaran semester ini. Untuk semester lama, cukup '
                    'IPS dan jumlah SKS-nya.',
              ),
            ),
          ],
        ),
        MainButton(
          key: const Key('grades_first'),
          label: tr('Add grades', 'Tambah nilai'),
          onPressed: _add,
        ),
        _scaleCard(context, grades),
      ];
    }
    final target = grades.target;
    final first = terms.first.grades.isEmpty ? null : terms.first;
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          _Average(grades),
          if (grades.hasRepeatedCourses)
            Text(
              tr(
                'A repeated course counts once, with its best grade.',
                'Mata pelajaran yang diulang dihitung sekali, dengan nilai '
                    'terbaiknya.',
              ),
              key: const Key('grades_repeated'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      AppCard(
        children: [
          AppRow(
            key: const Key('grades_target'),
            leading: IconBubble(LucideIcons.target, switch (target?.state) {
              GradeTargetState.unreachable => JarvisHue.red,
              GradeTargetState.safe ||
              GradeTargetState.reached => JarvisHue.green,
              _ => JarvisHue.blue,
            }),
            title: target == null
                ? tr('Set a target', 'Pasang target IPK')
                : 'Target ${formatAverage(target.average)}',
            subtitleWidget: target == null
                ? null
                : Text(
                    targetText(target, grades.scale),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
            keepsTrailing: true,
            trailing: Icon(
              LucideIcons.chevronRight,
              size: 18,
              color: context.jarvis.textSecondary,
            ),
            onTap: () => showFinanceSheet<void>(
              context,
              (_) => TargetSheet(controller: _controller),
            ),
          ),
        ],
      ),
      if (first != null)
        _termCard(context, first, title: termName(first), onOpen: _openForm),
      if (terms.length > 1 || first == null)
        AppCard(
          isPlain: true,
          title: tr('Earlier', 'Sebelumnya'),
          children: [
            for (final term in terms.skip(first == null ? 0 : 1))
              ValueRow(
                key: Key(
                  'grades_term_${term.semesterId ?? term.earlierId ?? 'none'}',
                ),
                label: termName(term),
                value: term.average == null
                    ? '–'
                    : formatAverage(term.average!),
                onTap: () => _openTerm(term),
              ),
          ],
        ),
      _scaleCard(context, grades),
    ];
  }

  AppCard _scaleCard(BuildContext context, Grades grades) => AppCard(
    children: [
      ValueRow(
        key: const Key('grades_scale'),
        icon: LucideIcons.listOrdered,
        label: tr('Grade scale', 'Skala nilai'),
        value: '${grades.scale.first.letter} – ${grades.scale.last.letter}',
        onTap: () => openScale(context, _controller),
      ),
    ],
  );
}

/// The average over everything, with how it went.
class _Average extends StatelessWidget {
  const _Average(this.grades);

  final Grades grades;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final average = grades.average;
    final history = [for (final term in grades.terms.reversed) ?term.average];
    return Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('GPA', 'IPK'), style: textTheme.bodySmall),
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      average == null ? '–' : formatAverage(average),
                      key: const Key('grades_average'),
                      style: textTheme.displaySmall?.copyWith(
                        fontSize: 50,
                        height: 1.1,
                        letterSpacing: -1.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                Text(
                  tr(
                    '${creditCount(grades.credits)} done',
                    '${creditCount(grades.credits)} selesai',
                  ),
                  style: textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (history.length > 1) ...[
          const SizedBox(width: 16),
          Expanded(
            child: Semantics(
              label: tr(
                'Averages by semester: ${history.map(formatAverage).join(', ')}',
                'IPS per semester: ${history.map(formatAverage).join(', ')}',
              ),
              child: SizedBox(
                height: 84,
                child: CustomPaint(
                  painter: _LinePainter(history, context.jarvis.brandAccent),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(this.values, this.color);

  /// Half of the last dot.
  static const double _inset = 5;

  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final low = values.reduce(math.min);
    final range = values.reduce(math.max) - low;
    Offset place(int index) => Offset(
      _inset + (size.width - 2 * _inset) * index / (values.length - 1),
      range == 0
          ? size.height / 2
          : size.height -
                _inset -
                (size.height - 2 * _inset) * (values[index] - low) / range,
    );
    final path = Path()..moveTo(place(0).dx, place(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(place(i).dx, place(i).dy);
    }
    canvas
      ..drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      )
      ..drawCircle(place(values.length - 1), _inset, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      old.values != values || old.color != color;
}

/// The courses of a semester with their letters, under [title]. No widget of its
/// own, because the page gives the rows of an [AppCard] their margin.
AppCard _termCard(
  BuildContext context,
  GradeTerm term, {
  String? title,
  required ValueChanged<CourseGrade> onOpen,
}) {
  final average = term.average;
  return AppCard(
    isPlain: true,
    title: title,
    trailing: average == null || title == null
        ? null
        : MutedText(
            tr(
              'Average ${formatAverage(average)}',
              'IPS ${formatAverage(average)}',
            ),
          ),
    children: [
      for (final grade in term.grades)
        AppRow(
          key: Key('grade_${grade.id}'),
          title: grade.course,
          subtitle: [
            creditCount(grade.credits),
            if (grade.letter == null && grade.targetLetter != null)
              'Target ${grade.targetLetter}',
          ].join(' · '),
          keepsTrailing: true,
          trailing: Text(
            grade.letter ?? '–',
            semanticsLabel:
                grade.letter ?? tr('No grade yet', 'Belum ada nilai'),
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: grade.letter == null
                  ? context.jarvis.textSecondary
                  : pointsHue(grade.points ?? 0).foreground(context),
            ),
          ),
          onTap: () => onOpen(grade),
        ),
    ],
  );
}

/// The courses of an earlier semester.
class _TermScreen extends StatelessWidget {
  const _TermScreen({
    required this.controller,
    required this.semesterId,
    required this.onOpen,
  });

  final GradesController controller;
  final String? semesterId;
  final ValueChanged<CourseGrade> onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final term = controller.grades?.terms
          .where(
            (term) => term.earlierId == null && term.semesterId == semesterId,
          )
          .firstOrNull;
      final average = term?.average;
      return ListPage(
        title: term == null ? tr('Semester', 'Semester') : termName(term),
        children: [
          if (average != null)
            Fact(
              formatAverage(average),
              tr(
                'Average of ${creditCount(term!.credits)}',
                'IPS dari ${creditCount(term.credits)}',
              ),
              isLead: true,
            ),
          if (term != null)
            _termCard(context, term, onOpen: onOpen)
          else
            Text(
              tr('No grades here any more.', 'Sudah tidak ada nilai di sini.'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
        ],
      );
    },
  );
}
