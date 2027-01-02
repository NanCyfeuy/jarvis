import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../auth/auth_controller.dart';
import '../finance/finance_ui.dart';
import '../home/today_sections.dart';

/// What the start page shows, in which order, and how much the app moves.
class TodayPageSettings extends StatelessWidget {
  const TodayPageSettings({super.key, required this.authController});

  final AuthController authController;

  static String _sectionName(TodaySection section) => switch (section) {
    TodaySection.schedule => tr('Schedule', 'Jadwal'),
    TodaySection.tasks => tr('Nearest tasks', 'Tugas terdekat'),
    TodaySection.todos => tr('To-do', 'To-do'),
    TodaySection.workout => tr('Workout', 'Olahraga'),
    TodaySection.habits => tr('Habits', 'Kebiasaan'),
    TodaySection.spending => tr('Spending', 'Pengeluaran'),
    TodaySection.week => tr('Look back at your week', 'Lihat minggu Anda'),
  };

  static String _motionName(MotionLevel level) => switch (level) {
    MotionLevel.full => tr('Full', 'Penuh'),
    MotionLevel.little => tr('Little', 'Sedikit'),
    MotionLevel.off => tr('Off', 'Mati'),
  };

  Widget _heading(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: SubPageBar(title: tr('Today page', 'Tampilan Hari ini')),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: authController,
        builder: (context, _) {
          final arrangement = authController.todayArrangement;
          final order = arrangement.order;
          // A choice of layouts goes here once there is more than one.
          return ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(bottom: 24),
            header: _heading(context, tr('Sections', 'Bagian')),
            footer: _buildMotion(context),
            itemCount: order.length,
            onReorder: (from, to) {
              final moved = [...order];
              final section = moved.removeAt(from);
              moved.insert(to > from ? to - 1 : to, section);
              authController.setTodayOrder(moved);
            },
            itemBuilder: (context, index) {
              final section = order[index];
              final isShown = !arrangement.hidden.contains(section);
              return Material(
                key: ValueKey(section),
                type: MaterialType.transparency,
                child: Row(
                  children: [
                    ReorderableDragStartListener(
                      key: Key('today_grip_${section.name}'),
                      index: index,
                      child: SizedBox.square(
                        dimension: JarvisSpacing.minTouchTarget,
                        child: Icon(
                          LucideIcons.gripVertical,
                          size: 20,
                          color: context.jarvis.textSecondary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: MergeSemantics(
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _sectionName(section),
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
                            ),
                            Switch(
                              key: Key('today_show_${section.name}'),
                              value: isShown,
                              onChanged: (value) => authController
                                  .setTodaySectionHidden(section, !value),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                  ],
                ),
              );
            },
          );
        },
      ),
    ),
  );

  Widget _buildMotion(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _heading(context, tr('Motion', 'Gerakan')),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: JarvisSpacing.buttonGap,
          children: [
            for (final level in MotionLevel.values)
              OptionChip(
                key: Key('motion_${level.name}'),
                label: _motionName(level),
                selected: authController.motion == level,
                onSelected: () => authController.setMotion(level),
              ),
          ],
        ),
      ),
      if (MediaQuery.disableAnimationsOf(context))
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            tr(
              'This phone asks for no animations, so nothing moves.',
              'HP ini meminta tanpa animasi, jadi tidak ada yang bergerak.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
        child: TextButton(
          key: const Key('today_reset'),
          onPressed: authController.resetTodayPage,
          child: Text(tr('Reset to default', 'Kembalikan ke awal')),
        ),
      ),
    ],
  );
}
