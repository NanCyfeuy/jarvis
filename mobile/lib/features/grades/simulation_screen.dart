import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/grade_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';
import '../finance/finance_ui.dart' show QuietBar, showFinanceSheet;
import 'components_screen.dart';
import 'grade_labels.dart';
import 'grade_sheets.dart';
import 'grades_controller.dart';
import 'scale_screen.dart';

Future<void> openSimulation(
  BuildContext context,
  GradesController controller,
  String gradeId,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => SimulationScreen(controller: controller, gradeId: gradeId),
  ),
);

/// Tells what the open parts of a course need for each letter.
class SimulationScreen extends StatelessWidget {
  const SimulationScreen({
    super.key,
    required this.controller,
    required this.gradeId,
  });

  final GradesController controller;
  final String gradeId;

  Future<void> _store(
    BuildContext context,
    Map<String, dynamic> fields,
    String done,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final isStored = await controller.save(fields, id: gradeId);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(isStored ? done : controller.errorMessage ?? ''),
        ),
      );
  }

  Future<void> _pickTarget(BuildContext context, CourseGrade grade) async {
    final picked = await pickOption(context, {
      for (final needed in grade.needed)
        if (needed.state != NeededState.unreachable)
          needed.letter: needed.letter,
    }, grade.targetLetter ?? '');
    if (picked != null && context.mounted) {
      await _store(context, {
        'target_letter': picked,
      }, tr('Your target is $picked.', 'Target Anda $picked.'));
    }
  }

  void _openWeights(BuildContext context, CourseGrade grade) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              ComponentsScreen(controller: controller, grade: grade),
        ),
      );

  void _openScore(BuildContext context, CourseGrade grade, int index) =>
      showFinanceSheet<void>(
        context,
        (_) => ComponentScoreSheet(
          controller: controller,
          grade: grade,
          index: index,
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final grade = controller.gradeById(gradeId);
      if (grade == null) {
        return SubPage(
          title: tr('Simulation', 'Simulasi'),
          children: [
            Text(
              tr('This course is gone.', 'Mata pelajaran ini sudah tidak ada.'),
            ),
          ],
        );
      }
      final hasTarget = grade.needed.any(
        (needed) => needed.state != NeededState.unreachable,
      );
      final finalLetter = grade.finalLetter;
      return SubPage(
        title: grade.course,
        button: grade.components.isEmpty
            ? MainButton(
                key: const Key('simulation_begin'),
                label: tr('Enter the weights', 'Isi bobot'),
                onPressed: () => _openWeights(context, grade),
              )
            : IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    Expanded(
                      child: FilledButton(
                        key: const Key('simulation_weights'),
                        onPressed: () => _openWeights(context, grade),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 8,
                          ),
                          backgroundColor: context.jarvis.bgSurfaceRaised,
                          foregroundColor: context.jarvis.textPrimary,
                        ),
                        child: Text(
                          tr('Change weights', 'Ubah bobot'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    if (hasTarget)
                      Expanded(
                        child: FilledButton(
                          key: const Key('simulation_target'),
                          onPressed: controller.isSaving
                              ? null
                              : () => _pickTarget(context, grade),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                          ),
                          child: Text(
                            tr('Set a target', 'Pasang target'),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    else if (finalLetter != null && finalLetter != grade.letter)
                      Expanded(
                        child: FilledButton(
                          key: const Key('simulation_store'),
                          onPressed: controller.isSaving
                              ? null
                              : () => _store(
                                  context,
                                  {'letter': finalLetter},
                                  tr(
                                    '$finalLetter is stored.',
                                    '$finalLetter tersimpan.',
                                  ),
                                ),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                          ),
                          child: Text(
                            tr(
                              'Store $finalLetter as grade',
                              'Simpan nilai $finalLetter',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
        children: _buildContent(context, grade),
      );
    },
  );

  List<Widget> _buildContent(BuildContext context, CourseGrade grade) {
    final textTheme = Theme.of(context).textTheme;
    final open = grade.openComponents;
    final finalScore = grade.finalScore;
    if (grade.components.isEmpty) {
      return [
        Text(
          tr('What do I still need?', 'Berapa nilai yang masih saya butuhkan?'),
          style: textTheme.headlineSmall,
        ),
        Text(
          tr(
            'Enter the parts of this course and their weights, such as '
                'assignments, midterm and final exam. $assistantName then tells what '
                'you need for each letter.',
            'Isi bagian nilai mata pelajaran ini dan bobotnya, misalnya tugas, '
                'UTS, dan UAS. $assistantName lalu menghitung nilai yang Anda butuhkan '
                'untuk tiap huruf.',
          ),
          style: textTheme.bodyMedium,
        ),
      ];
    }
    final part = open.length == 1 ? open.single.name : null;
    return [
      Text(
        finalScore != null
            ? tr(
                'Your score is ${formatScore(finalScore)}: ${grade.finalLetter}',
                'Nilai akhir Anda ${formatScore(finalScore)}: '
                    '${grade.finalLetter}',
              )
            : part != null
            ? tr(
                'What do I need in $part?',
                'Berapa nilai $part yang saya butuhkan?',
              )
            : tr(
                'What do I still need?',
                'Berapa nilai yang masih saya butuhkan?',
              ),
        key: const Key('simulation_question'),
        style: textTheme.headlineSmall,
      ),
      AppCard(
        children: [
          for (final (index, component) in grade.components.indexed)
            AppRow(
              key: Key('component_$index'),
              title: component.name,
              subtitle: tr(
                'Weight ${formatScore(component.weight)}%',
                'Bobot ${formatScore(component.weight)}%',
              ),
              keepsTrailing: true,
              trailing: Text(
                component.score == null ? '?' : formatScore(component.score!),
                semanticsLabel: component.score == null
                    ? tr('unknown', 'belum diketahui')
                    : null,
                style: textTheme.titleLarge?.copyWith(
                  color: component.score == null
                      ? context.jarvis.brandAccent
                      : null,
                ),
              ),
              onTap: () => _openScore(context, grade, index),
            ),
        ],
      ),
      if (open.isNotEmpty) _buildNeeded(context, grade, part),
      AppCard(
        children: [
          AppRow(
            key: const Key('simulation_scale'),
            title: tr('Grade scale', 'Skala nilai'),
            subtitleWidget: Wrap(
              spacing: 10,
              children: [
                for (final item
                    in controller.grades?.scale ?? const <ScaleLetter>[])
                  Text(
                    '${item.letter} ${formatScore(item.minScore)}',
                    softWrap: false,
                    style: textTheme.bodySmall,
                  ),
              ],
            ),
            keepsTrailing: true,
            trailing: Icon(
              LucideIcons.chevronRight,
              size: 18,
              color: context.jarvis.textSecondary,
            ),
            onTap: () => openScale(context, controller),
          ),
        ],
      ),
    ];
  }

  Widget _buildNeeded(BuildContext context, CourseGrade grade, String? part) {
    // Below a letter that is safe already, all others are safe as well.
    final safe = grade.needed.indexWhere(
      (needed) => needed.state == NeededState.safe,
    );
    final shown = safe < 0 ? grade.needed : grade.needed.take(safe + 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('To get', 'Agar dapat'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (final needed in shown)
          _NeededRow(
            needed: needed,
            part: part ?? tr('average', 'rata-rata'),
            known: grade.knownAverage,
            isTarget: needed.letter == grade.targetLetter,
            hue: pointsHue(controller.grades?.pointsOf(needed.letter) ?? 0),
          ),
      ],
    );
  }
}

class _NeededRow extends StatelessWidget {
  const _NeededRow({
    required this.needed,
    required this.part,
    required this.known,
    required this.isTarget,
    required this.hue,
  });

  final NeededScore needed;

  /// Which score is needed.
  final String part;

  /// The average so far.
  final double? known;
  final bool isTarget;
  final JarvisHue hue;

  String get _hint {
    final (letter: _, :state, :score) = needed;
    final known = this.known;
    final above = score - (known ?? score);
    return switch (state) {
      NeededState.unreachable => tr(
        'Not reachable any more',
        'Tidak bisa tercapai lagi',
      ),
      NeededState.safe => tr('Safe already', 'Sudah aman'),
      NeededState.possible when score >= 90 => tr(
        'Hard, but still possible',
        'Sulit, tapi masih mungkin',
      ),
      NeededState.possible when known == null => tr('Possible', 'Bisa dicapai'),
      NeededState.possible when above.abs() <= 3 => tr(
        'Like your scores so far',
        'Mirip nilai Anda sejauh ini',
      ),
      NeededState.possible when above < 0 => tr(
        'Below your scores so far',
        'Di bawah nilai Anda sejauh ini',
      ),
      NeededState.possible => tr(
        'Above your scores so far',
        'Di atas nilai Anda sejauh ini',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (:letter, :state, :score) = needed;
    final isOut = state == NeededState.unreachable;
    final color = isOut
        ? context.jarvis.textSecondary
        : hue.foreground(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(36),
              child: Text(
                letter,
                style: textTheme.titleLarge?.copyWith(color: color),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    children: [
                      Text(
                        isTarget ? 'Target · $_hint' : _hint,
                        key: Key('needed_hint_$letter'),
                        style: textTheme.bodySmall,
                      ),
                      if (state == NeededState.possible)
                        Text(
                          '$part ${formatScore(score)}',
                          key: Key('needed_$letter'),
                          style: textTheme.labelLarge,
                        ),
                    ],
                  ),
                  QuietBar(
                    part: isOut ? 1 : score / 100,
                    color: isOut ? context.jarvis.borderStrong : color,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
