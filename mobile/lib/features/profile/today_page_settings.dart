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
          final layout = _buildLayouts(context, arrangement.layout);
          if (arrangement.layout == TodayLayout.line) {
            return ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                layout,
                _note(
                  context,
                  tr(
                    'The order follows the clock.',
                    'Urutannya mengikuti jam.',
                  ),
                ),
                _note(
                  context,
                  tr(
                    'Spending and the week review are not shown here.',
                    'Pengeluaran dan tinjauan minggu tidak tampil di sini.',
                  ),
                ),
                _buildMotion(context),
              ],
            );
          }
          return ReorderableListView.builder(
            buildDefaultDragHandles: false,
            padding: const EdgeInsets.only(bottom: 24),
            header: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                layout,
                _heading(context, tr('Sections', 'Bagian')),
              ],
            ),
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

  static String _layoutName(TodayLayout layout) => switch (layout) {
    TodayLayout.list => tr('List', 'Daftar'),
    TodayLayout.tiles => tr('Tiles', 'Petak'),
    TodayLayout.line => tr('Day line', 'Garis hari'),
  };

  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );

  Widget _buildLayouts(BuildContext context, TodayLayout chosen) {
    final tokens = context.jarvis;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, tr('Layout', 'Susunan')),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                for (final layout in TodayLayout.values)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: layout == chosen,
                      child: Material(
                        color: tokens.bgSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            JarvisRadii.card,
                          ),
                          side: BorderSide(
                            color: layout == chosen
                                ? tokens.brandAccent
                                : tokens.borderSubtle,
                            width: layout == chosen ? 2 : 1,
                          ),
                        ),
                        child: InkWell(
                          key: Key('layout_${layout.name}'),
                          onTap: () => authController.setTodayLayout(layout),
                          customBorder: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              JarvisRadii.card,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              children: [
                                CustomPaint(
                                  size: const Size.square(40),
                                  painter: _LayoutThumbnail(
                                    layout,
                                    layout == chosen
                                        ? tokens.brandAccent
                                        : tokens.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    _layoutName(layout),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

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

/// A few boxes and lines that look like the layout.
class _LayoutThumbnail extends CustomPainter {
  const _LayoutThumbnail(this.layout, this.color);

  final TodayLayout layout;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    void box(double x, double y, double width, double height) => canvas
        .drawRRect(
          RRect.fromLTRBR(x, y, x + width, y + height, const Radius.circular(2)),
          paint,
        );
    switch (layout) {
      case TodayLayout.list:
        for (var y = 4.0; y < 36; y += 9) {
          box(2, y, 5, 5);
          box(11, y + 1, 27, 3);
        }
      case TodayLayout.tiles:
        box(2, 3, 36, 10);
        box(2, 16, 16.5, 12);
        box(21.5, 16, 16.5, 12);
        box(2, 31, 36, 7);
      case TodayLayout.line:
        box(9, 2, 2, 36);
        for (final (y, width) in const [(6.0, 20.0), (18.0, 14.0), (30.0, 22.0)]) {
          canvas.drawCircle(Offset(10, y + 2), 4, paint);
          box(18, y, width, 4);
        }
    }
  }

  @override
  bool shouldRepaint(_LayoutThumbnail old) =>
      old.layout != layout || old.color != color;
}
