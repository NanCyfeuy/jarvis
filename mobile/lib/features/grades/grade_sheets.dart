import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/theme.dart';
import '../finance/finance_ui.dart';
import '../tasks/confirm_delete_dialog.dart';
import '../workouts/workout_widgets.dart' show NumberStepper;
import 'grade_labels.dart';
import 'grades_controller.dart';

/// A field for a number with decimals.
class ScoreField extends StatelessWidget {
  const ScoreField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.autofocus = false,
    this.onSubmitted,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool autofocus;
  final VoidCallback? onSubmitted;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp('[0-9.,]')),
      LengthLimitingTextInputFormatter(6),
    ],
    decoration: sheetInput(context, label, hint: hint),
    onChanged: onChanged,
    onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
  );
}

/// Closes a sheet, or says why its content was not stored.
mixin _StoringSheet<T extends StatefulWidget> on State<T> {
  String? error;

  GradesController get controller;

  Future<void> store(Future<bool> Function() request) async {
    final isStored = await request();
    if (!mounted) {
      return;
    }
    if (isStored) {
      Navigator.of(context).pop();
    } else {
      setState(() => error = controller.errorMessage);
    }
  }

  Widget removeButton(Key key, String label, VoidCallback onPressed) =>
      TextButton(
        key: key,
        onPressed: controller.isSaving ? null : onPressed,
        style: TextButton.styleFrom(
          foregroundColor: context.jarvis.semanticDanger,
        ),
        child: Text(label),
      );
}

/// The average of an earlier semester, without its courses.
class EarlierSemesterSheet extends StatefulWidget {
  const EarlierSemesterSheet({super.key, required this.controller, this.term});

  final GradesController controller;
  final GradeTerm? term;

  @override
  State<EarlierSemesterSheet> createState() => _EarlierSemesterSheetState();
}

class _EarlierSemesterSheetState extends State<EarlierSemesterSheet>
    with _StoringSheet {
  late final TextEditingController _average = TextEditingController(
    text: switch (widget.term?.average) {
      null => '',
      final average => formatAverage(average),
    },
  );
  late int _number = widget.term?.number ?? _firstFree();
  late int _credits = widget.term?.credits ?? 20;

  @override
  GradesController get controller => widget.controller;

  int _firstFree() {
    final taken = {
      for (final term in controller.grades?.terms ?? const <GradeTerm>[])
        term.number,
    };
    var number = 1;
    while (taken.contains(number)) {
      number++;
    }
    return number.clamp(1, 20);
  }

  @override
  void dispose() {
    _average.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final average = parseScore(_average.text);
    if (average == null || average > highestAverage) {
      setState(
        () => error = tr(
          'Enter an average from 0 to 4.',
          'Isi IPS dari 0 sampai 4.',
        ),
      );
      return;
    }
    await store(
      () => controller.saveEarlier({
        'number': _number,
        'average': average,
        'credits': _credits,
      }, id: widget.term?.earlierId),
    );
  }

  Future<void> _remove(String id) async {
    final isSure = await confirmDelete(
      context,
      kind: tr('semester', 'semester'),
      name: termName(widget.term!),
    );
    if (isSure) {
      await store(() => controller.removeEarlier(id));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SheetBody(
      title: tr('Earlier semester', 'Semester lama'),
      action: switch (widget.term?.earlierId) {
        null => null,
        final id => removeButton(
          const Key('earlier_delete'),
          tr('Delete', 'Hapus'),
          () => _remove(id),
        ),
      },
      error: error,
      button: SaveButton(
        key: const Key('earlier_save'),
        isSaving: controller.isSaving,
        onPressed: _save,
      ),
      children: [
        NumberStepper(
          key: const Key('earlier_number'),
          label: tr('Semester', 'Semester ke'),
          value: _number,
          max: 20,
          onChanged: (value) => setState(() => _number = value),
        ),
        const SizedBox(height: 12),
        ScoreField(
          key: const Key('earlier_average'),
          controller: _average,
          label: tr('Average', 'IPS'),
          hint: formatAverage(3.5),
        ),
        const SizedBox(height: 12),
        NumberStepper(
          key: const Key('earlier_credits'),
          label: tr('Credits', 'SKS'),
          value: _credits,
          max: 60,
          onChanged: (value) => setState(() => _credits = value),
        ),
      ],
    ),
  );
}

/// The wanted average over all semesters.
class TargetSheet extends StatefulWidget {
  const TargetSheet({super.key, required this.controller});

  final GradesController controller;

  @override
  State<TargetSheet> createState() => _TargetSheetState();
}

class _TargetSheetState extends State<TargetSheet> with _StoringSheet {
  static const _mostCredits = 200;

  late final GradeTarget? _target = controller.grades?.target;
  late final TextEditingController _average = TextEditingController(
    text: _target == null ? '' : formatAverage(_target.average),
  );

  /// Empty for the courses without a letter.
  late final TextEditingController _credits = TextEditingController(
    text: _target == null || _target.followsOpenCourses || _target.credits == 0
        ? ''
        : '${_target.credits}',
  );

  @override
  GradesController get controller => widget.controller;

  @override
  void dispose() {
    _average.dispose();
    _credits.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final average = parseScore(_average.text);
    final credits = int.tryParse(_credits.text);
    final problem = average == null || average == 0 || average > highestAverage
        ? tr('Enter a target up to 4.', 'Isi target sampai 4.')
        : _credits.text.isNotEmpty &&
              (credits == null || credits < 1 || credits > _mostCredits)
        ? tr(
            'Enter 1 to $_mostCredits credits.',
            'Isi 1 sampai $_mostCredits SKS.',
          )
        : null;
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    await store(() => controller.setTarget(average!, credits));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SheetBody(
      title: tr('Target', 'Target IPK'),
      action: _target == null
          ? null
          : removeButton(
              const Key('target_delete'),
              tr('Remove', 'Hapus'),
              () => store(controller.removeTarget),
            ),
      error: error,
      button: SaveButton(
        key: const Key('target_save'),
        isSaving: controller.isSaving,
        onPressed: _save,
      ),
      children: [
        ScoreField(
          key: const Key('target_average'),
          controller: _average,
          label: tr('GPA', 'IPK'),
          hint: formatAverage(3.5),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('target_credits'),
          controller: _credits,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          decoration: sheetInput(
            context,
            tr('Within the next credits', 'Dalam SKS berikutnya'),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            'Left empty, the courses without a grade count.',
            'Jika kosong, yang dihitung mata kuliah yang belum ada nilainya.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

/// The lowest score of each letter.
class LimitsSheet extends StatefulWidget {
  const LimitsSheet({super.key, required this.controller});

  final GradesController controller;

  @override
  State<LimitsSheet> createState() => _LimitsSheetState();
}

class _LimitsSheetState extends State<LimitsSheet> with _StoringSheet {
  late final Map<String, TextEditingController> _fields = {
    for (final MapEntry(:key, :value)
        in (controller.grades?.limits ?? const <String, double>{}).entries)
      key: TextEditingController(text: formatScore(value)),
  };

  @override
  GradesController get controller => widget.controller;

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final limits = <String, double>{};
    var above = 100.01;
    for (final MapEntry(key: letter, value: field) in _fields.entries) {
      final score = parseScore(field.text);
      if (score == null || score <= 0 || score >= above) {
        setState(
          () => error = above > 100
              ? tr(
                  '$letter needs a score up to 100.',
                  '$letter perlu nilai sampai 100.',
                )
              : tr(
                  '$letter needs a score below the letter before it.',
                  '$letter harus lebih rendah dari huruf sebelumnya.',
                ),
        );
        return;
      }
      limits[letter] = above = score;
    }
    await store(() => controller.setLimits(limits));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SheetBody(
      title: tr('Lowest scores', 'Batas nilai huruf'),
      action: TextButton(
        key: const Key('limits_reset'),
        onPressed: controller.isSaving
            ? null
            : () => store(() => controller.setLimits(null)),
        child: Text(tr('Reset', 'Kembalikan')),
      ),
      error: error,
      button: SaveButton(
        key: const Key('limits_save'),
        isSaving: controller.isSaving,
        onPressed: _save,
      ),
      children: [
        for (final (index, MapEntry(key: letter, value: field))
            in _fields.entries.indexed) ...[
          if (index > 0) const SizedBox(height: 8),
          ScoreField(
            key: Key('limit_$letter'),
            controller: field,
            label: letter,
          ),
        ],
      ],
    ),
  );
}

/// The score of one part. Empty while it is unknown.
class ComponentScoreSheet extends StatefulWidget {
  const ComponentScoreSheet({
    super.key,
    required this.controller,
    required this.grade,
    required this.index,
  });

  final GradesController controller;
  final CourseGrade grade;
  final int index;

  @override
  State<ComponentScoreSheet> createState() => _ComponentScoreSheetState();
}

class _ComponentScoreSheetState extends State<ComponentScoreSheet>
    with _StoringSheet {
  late final GradeComponent _component = widget.grade.components[widget.index];
  late final TextEditingController _score = TextEditingController(
    text: _component.score == null ? '' : formatScore(_component.score!),
  );

  @override
  GradesController get controller => widget.controller;

  @override
  void dispose() {
    _score.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final score = parseScore(_score.text);
    if (_score.text.trim().isNotEmpty && (score == null || score > 100)) {
      setState(
        () => error = tr(
          'Enter a score from 0 to 100.',
          'Isi nilai dari 0 sampai 100.',
        ),
      );
      return;
    }
    await store(
      () => controller.saveComponents(widget.grade.id, [
        for (final (index, component) in widget.grade.components.indexed)
          index == widget.index ? component.withScore(score) : component,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SheetBody(
      title: _component.name,
      error: error,
      button: SaveButton(
        key: const Key('score_save'),
        isSaving: controller.isSaving,
        onPressed: _save,
      ),
      children: [
        ScoreField(
          key: const Key('score_value'),
          controller: _score,
          label: tr('Score', 'Nilai'),
          autofocus: true,
          onSubmitted: _save,
        ),
        const SizedBox(height: 8),
        Text(
          tr(
            'Leave it empty while you do not know it.',
            'Kosongkan selama belum diketahui.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
