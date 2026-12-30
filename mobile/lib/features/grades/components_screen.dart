import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../finance/finance_ui.dart' show sheetInput;
import '../workouts/workout_widgets.dart' show AddRow, ProblemText;
import 'grade_labels.dart';
import 'grade_sheets.dart';
import 'grades_controller.dart';

class _Part {
  _Part(String name, String weight, this.score)
    : name = TextEditingController(text: name),
      weight = TextEditingController(text: weight);

  final TextEditingController name;
  final TextEditingController weight;
  final double? score;

  void dispose() {
    name.dispose();
    weight.dispose();
  }
}

/// The parts of a course with what each of them counts.
class ComponentsScreen extends StatefulWidget {
  const ComponentsScreen({
    super.key,
    required this.controller,
    required this.grade,
  });

  final GradesController controller;
  final CourseGrade grade;

  @override
  State<ComponentsScreen> createState() => _ComponentsScreenState();
}

class _ComponentsScreenState extends State<ComponentsScreen> {
  static const _most = 12;

  late final List<_Part> _parts = widget.grade.components.isEmpty
      ? [
          _Part(tr('Assignments', 'Tugas'), '20', null),
          _Part(tr('Midterm', 'UTS'), '35', null),
          _Part(tr('Final exam', 'UAS'), '45', null),
        ]
      : [
          for (final component in widget.grade.components)
            _Part(
              component.name,
              formatScore(component.weight),
              component.score,
            ),
        ];
  String? _problem;

  @override
  void dispose() {
    for (final part in _parts) {
      part.dispose();
    }
    super.dispose();
  }

  double get _total =>
      _parts.fold(0, (sum, part) => sum + (parseScore(part.weight.text) ?? 0));

  bool get _isWhole => (_total - 100).abs() < 0.001;

  void _add() => setState(() => _parts.add(_Part('', '', null)));

  void _remove(_Part part) {
    setState(() => _parts.remove(part));
    // Its fields are still shown while this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) => part.dispose());
  }

  Future<void> _save() async {
    final problem = _parts.any((part) => part.name.text.trim().isEmpty)
        ? tr('Give every part a name.', 'Isi nama setiap bagian.')
        : _parts.any((part) => (parseScore(part.weight.text) ?? 0) <= 0)
        ? tr('Give every part a weight.', 'Isi bobot setiap bagian.')
        : _parts.isNotEmpty && !_isWhole
        ? tr(
            'The weights add up to ${formatScore(_total)}%, not to 100%.',
            'Jumlah bobot ${formatScore(_total)}%, belum pas 100%.',
          )
        : null;
    setState(() => _problem = problem);
    if (problem != null) {
      return;
    }
    final isStored = await widget.controller.saveComponents(widget.grade.id, [
      for (final part in _parts)
        GradeComponent(
          name: part.name.text.trim(),
          weight: parseScore(part.weight.text)!,
          score: part.score,
        ),
    ]);
    if (!mounted) {
      return;
    }
    if (isStored) {
      Navigator.of(context).pop();
    } else {
      setState(() => _problem = widget.controller.errorMessage);
    }
  }

  @override
  Widget build(BuildContext context) => SubPage(
    title: tr('Weights', 'Bobot nilai'),
    button: ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (_problem case final problem?)
            ProblemText(problem, key: const Key('components_problem')),
          MainButton(
            key: const Key('components_save'),
            label: tr('Save', 'Simpan'),
            isBusy: widget.controller.isSaving,
            onPressed: _save,
          ),
        ],
      ),
    ),
    children: [
      for (final (index, part) in _parts.indexed)
        Row(
          key: ObjectKey(part),
          children: [
            Expanded(
              flex: 5,
              child: TextField(
                key: Key('component_name_$index'),
                controller: part.name,
                maxLength: 40,
                textCapitalization: TextCapitalization.sentences,
                decoration: sheetInput(context, tr('Part', 'Bagian')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 3,
              child: ScoreField(
                key: Key('component_weight_$index'),
                controller: part.weight,
                label: tr('Weight %', 'Bobot %'),
                onChanged: (_) => setState(() {}),
              ),
            ),
            IconButton(
              key: Key('component_remove_$index'),
              tooltip: tr('Remove', 'Hapus'),
              onPressed: () => _remove(part),
              icon: const Icon(LucideIcons.x, size: 20),
            ),
          ],
        ),
      AppCard(
        children: [
          if (_parts.length < _most)
            AddRow(
              key: const Key('components_add'),
              label: tr('Add a part', 'Tambah bagian'),
              onTap: _add,
            ),
          AppRow(
            minHeight: 48,
            title: tr('Total', 'Jumlah'),
            trailing: Text(
              '${formatScore(_total)}%',
              key: const Key('components_total'),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: _isWhole
                    ? context.jarvis.semanticSuccess
                    : context.jarvis.semanticDanger,
              ),
            ),
          ),
        ],
      ),
    ],
  );
}
