import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../workouts/workout_widgets.dart' show AddRow, ProblemText;
import 'grade_labels.dart';
import 'grade_sheets.dart';
import 'grades_controller.dart';

Future<void> openScale(BuildContext context, GradesController controller) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ScaleScreen(controller: controller),
      ),
    );

String get _pointsLabel => tr('Points', 'Mutu');
String get _minScoreLabel => tr('Lowest', 'Batas');

class _Line {
  _Line(ScaleLetter item)
    : letter = item.letter,
      points = TextEditingController(text: formatAverage(item.points)),
      minScore = TextEditingController(text: formatScore(item.minScore));

  final String letter;
  final TextEditingController points;
  final TextEditingController minScore;

  void dispose() {
    points.dispose();
    minScore.dispose();
  }
}

/// The letters of the university, what they are worth, and the lowest score
/// that gives each of them.
class ScaleScreen extends StatefulWidget {
  const ScaleScreen({super.key, required this.controller});

  final GradesController controller;

  @override
  State<ScaleScreen> createState() => _ScaleScreenState();
}

class _ScaleScreenState extends State<ScaleScreen> {
  static const _most = 20;

  late final List<_Line> _lines = [
    for (final item in _controller.grades?.scale ?? const <ScaleLetter>[])
      _Line(item),
  ];
  String? _problem;

  GradesController get _controller => widget.controller;

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  Future<void> _add() async {
    final added = await showFinanceSheet<ScaleLetter>(
      context,
      (_) => _LetterSheet(taken: {for (final line in _lines) line.letter}),
    );
    if (added == null || !mounted) {
      return;
    }
    final place = _lines.indexWhere(
      (line) => (parseScore(line.points.text) ?? 0) < added.points,
    );
    setState(() {
      _problem = null;
      _lines.insert(place < 0 ? _lines.length : place, _Line(added));
    });
  }

  void _remove(_Line line) {
    final course = _controller.courses
        .where((grade) => grade.letter == line.letter)
        .firstOrNull
        ?.course;
    if (course != null) {
      setState(
        () => _problem = tr(
          '$course has the grade ${line.letter}. Change that first.',
          '$course bernilai ${line.letter}. Ubah dulu nilainya.',
        ),
      );
      return;
    }
    setState(() {
      _problem = null;
      _lines.remove(line);
    });
    // Its fields are still shown while this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) => line.dispose());
  }

  Future<void> _save() async {
    final scale = <ScaleLetter>[];
    String? problem;
    for (final line in _lines) {
      final item = _read(line.letter, line.points.text, line.minScore.text);
      problem = item.problem ?? _orderProblem(scale.lastOrNull, item.letter!);
      if (problem != null) {
        break;
      }
      scale.add(item.letter!);
    }
    problem ??= scale.length < 2
        ? tr('Keep at least two letters.', 'Sisakan minimal dua huruf.')
        : scale.last.minScore != 0
        ? tr(
            'The last letter must start at score 0, so that every score has a '
                'letter.',
            'Batas huruf terakhir harus 0, supaya setiap nilai punya huruf.',
          )
        : null;
    setState(() => _problem = problem);
    if (problem == null) {
      await _store(scale);
    }
  }

  static String? _orderProblem(ScaleLetter? above, ScaleLetter item) =>
      above == null
      ? null
      : item.points >= above.points
      ? tr(
          '${item.letter} needs fewer points than ${above.letter}.',
          'Mutu ${item.letter} harus di bawah ${above.letter}.',
        )
      : item.minScore >= above.minScore
      ? tr(
          '${item.letter} needs a lower score than ${above.letter}.',
          'Batas ${item.letter} harus di bawah ${above.letter}.',
        )
      : null;

  Future<void> _reset() async {
    final isSure = await confirmDelete(
      context,
      kind: tr('your scale', 'skala Anda'),
      name: _lines.map((line) => line.letter).join(', '),
    );
    if (isSure && mounted) {
      await _store(null);
    }
  }

  Future<void> _store(List<ScaleLetter>? scale) async {
    final isStored = await _controller.setScale(scale);
    if (!mounted) {
      return;
    }
    if (isStored) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = _controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => SubPage(
    title: tr('Grade scale', 'Skala nilai'),
    button: ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (_problem case final problem?)
            ProblemText(problem, key: const Key('scale_problem')),
          MainButton(
            key: const Key('scale_save'),
            label: tr('Save', 'Simpan'),
            isBusy: _controller.isSaving,
            onPressed: _save,
          ),
        ],
      ),
    ),
    children: [
      Text(
        tr(
          'The points count for the average, and the lowest score gives the '
              'letter. Take both from the rules of your university.',
          'Mutu dihitung untuk IPK, dan batas adalah nilai terendah untuk '
              'huruf itu. Samakan dengan peraturan kampus Anda.',
        ),
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      Column(
        spacing: 8,
        children: [for (final line in _lines) _buildLine(context, line)],
      ),
      AppCard(
        children: [
          if (_lines.length < _most)
            AddRow(
              key: const Key('scale_add'),
              label: tr('Add a letter', 'Tambah huruf'),
              onTap: _add,
            ),
          AppRow(
            key: const Key('scale_reset'),
            leading: Icon(
              LucideIcons.rotateCcw,
              size: 22,
              color: context.jarvis.textPrimary,
            ),
            title: tr('Use the usual scale', 'Pakai skala bawaan'),
            onTap: _reset,
          ),
        ],
      ),
    ],
  );

  Widget _buildLine(BuildContext context, _Line line) {
    final letter = line.letter;
    final scaler = MediaQuery.textScalerOf(context);
    final name = Text(
      letter,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        color: pointsHue(parseScore(line.points.text) ?? 0).foreground(context),
      ),
    );
    final fields = Row(
      children: [
        Expanded(
          child: ScoreField(
            key: Key('scale_points_$letter'),
            controller: line.points,
            label: _pointsLabel,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ScoreField(
            key: Key('scale_score_$letter'),
            controller: line.minScore,
            label: _minScoreLabel,
          ),
        ),
      ],
    );
    final remove = IconButton(
      key: Key('scale_remove_$letter'),
      tooltip: tr('Remove $letter', 'Hapus $letter'),
      onPressed: () => _remove(line),
      icon: const Icon(LucideIcons.x, size: 20),
    );
    // Very large text needs the whole width for the numbers.
    return scaler.scale(10) > 15
        ? Column(
            key: ObjectKey(line),
            children: [
              Row(
                children: [
                  Expanded(child: name),
                  remove,
                ],
              ),
              fields,
            ],
          )
        : Row(
            key: ObjectKey(line),
            children: [
              SizedBox(width: scaler.scale(40), child: name),
              Expanded(child: fields),
              remove,
            ],
          );
  }
}

/// Reads what was typed for a letter, or says what is wrong with it.
({ScaleLetter? letter, String? problem}) _read(
  String letter,
  String pointsText,
  String minScoreText,
) {
  final points = parseScore(pointsText);
  final minScore = parseScore(minScoreText);
  if (points == null || points > highestAverage) {
    return (
      letter: null,
      problem: tr(
        '$letter needs points from 0 to 4.',
        'Isi mutu $letter dari 0 sampai 4.',
      ),
    );
  }
  if (minScore == null || minScore > 100) {
    return (
      letter: null,
      problem: tr(
        '$letter needs a lowest score from 0 to 100.',
        'Isi batas $letter dari 0 sampai 100.',
      ),
    );
  }
  return (
    letter: ScaleLetter(letter: letter, points: points, minScore: minScore),
    problem: null,
  );
}

/// Asks for a new letter. The page puts it in its place by its points.
class _LetterSheet extends StatefulWidget {
  const _LetterSheet({required this.taken});

  final Set<String> taken;

  @override
  State<_LetterSheet> createState() => _LetterSheetState();
}

class _LetterSheetState extends State<_LetterSheet> {
  final TextEditingController _letter = TextEditingController();
  final TextEditingController _points = TextEditingController();
  final TextEditingController _minScore = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _letter.dispose();
    _points.dispose();
    _minScore.dispose();
    super.dispose();
  }

  void _use() {
    // Some keyboards write a long minus.
    final letter = _letter.text.toUpperCase().replaceAll(
      RegExp('[\u2212\u2013]'),
      '-',
    );
    final (letter: added, :problem) = letter.isEmpty
        ? (letter: null, problem: tr('Enter the letter.', 'Isi hurufnya.'))
        : widget.taken.contains(letter)
        ? (
            letter: null,
            problem: tr(
              '$letter is in the scale already.',
              '$letter sudah ada di skala.',
            ),
          )
        : _read(letter, _points.text, _minScore.text);
    if (added == null) {
      setState(() => _problem = problem);
      return;
    }
    Navigator.of(context).pop(added);
  }

  @override
  Widget build(BuildContext context) => SheetBody(
    title: tr('New letter', 'Huruf baru'),
    error: _problem,
    button: SaveButton(
      key: const Key('letter_add'),
      label: tr('Add', 'Tambah'),
      isSaving: false,
      onPressed: _use,
    ),
    children: [
      TextField(
        key: const Key('letter_name'),
        controller: _letter,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        inputFormatters: [
          FilteringTextInputFormatter.deny(RegExp(r'\s')),
          LengthLimitingTextInputFormatter(3),
        ],
        decoration: sheetInput(
          context,
          tr('Letter', 'Huruf'),
          hint: tr('Such as AB', 'Misalnya AB'),
        ),
      ),
      const SizedBox(height: 12),
      ScoreField(
        key: const Key('letter_points'),
        controller: _points,
        label: _pointsLabel,
        hint: formatAverage(3.5),
      ),
      const SizedBox(height: 12),
      ScoreField(
        key: const Key('letter_score'),
        controller: _minScore,
        label: _minScoreLabel,
        hint: '75',
      ),
    ],
  );
}
