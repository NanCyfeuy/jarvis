import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/weekly_summary.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../calendar/calendar_labels.dart';
import '../profile/settings_page.dart';
import 'weekly_summary_controller.dart';

/// What was done in one week, and what the next one brings.
class WeeklySummaryScreen extends StatelessWidget {
  const WeeklySummaryScreen({super.key, required this.controller});

  static const _shownDeadlines = 7;

  final WeeklySummaryController controller;

  Future<void> _pickWeek(BuildContext context) async {
    final today = controller.summary?.today ?? DateTime.now();
    final start = controller.start ?? today;
    final day = await showDatePicker(
      context: context,
      initialDate: start.isAfter(today) ? today : start,
      firstDate: DateTime(2000, 1, 3),
      lastDate: today,
      helpText: tr('A day of the week', 'Satu hari dari minggu itu'),
    );
    if (day != null) {
      await controller.showWeekOf(day);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final summary = controller.summary;
      final error = controller.errorMessage;
      return SubPage(
        title: tr('Your week', 'Minggu Anda'),
        children: [
          _buildPicker(context),
          if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('week_retry'),
              onAction: controller.load,
            )
          else if (summary == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (summary != null) ..._buildCards(context, summary),
          _buildNotice(),
        ],
      );
    },
  );

  Widget _buildPicker(BuildContext context) {
    final start = controller.start;
    return Row(
      children: [
        IconButton(
          key: const Key('week_previous'),
          tooltip: tr('Previous week', 'Minggu sebelumnya'),
          onPressed: start == null ? null : () => controller.move(-1),
          icon: const Icon(LucideIcons.chevronLeft),
        ),
        Expanded(
          child: TextButton(
            key: const Key('week_pick'),
            onPressed: start == null ? null : () => _pickWeek(context),
            child: Text(
              start == null
                  ? ''
                  : rangeLabel(
                      start,
                      DateTime(start.year, start.month, start.day + 6),
                    ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
        IconButton(
          key: const Key('week_next'),
          tooltip: tr('Next week', 'Minggu berikutnya'),
          onPressed: controller.hasLaterWeek ? () => controller.move(1) : null,
          icon: const Icon(LucideIcons.chevronRight),
        ),
      ],
    );
  }

  List<Widget> _buildCards(BuildContext context, WeeklySummary summary) {
    final expenses = summary.expenses;
    final hidden = summary.nextWeek.length - _shownDeadlines;
    // A look back on Monday: the week after is already the present one.
    final nextIsPresent = summary.today.difference(summary.start).inDays >= 7;
    final next = nextIsPresent
        ? tr('this week', 'minggu ini')
        : tr('next week', 'minggu depan');
    final rows = [
      if (summary.tasks case (:final done, :final dueNext))
        _buildRow(
          context,
          icon: LucideIcons.fileText,
          hue: JarvisHue.orange,
          title: tr('Tasks finished', 'Tugas selesai'),
          subtitle: (dueNext ?? 0) == 0
              ? null
              : tr('$dueNext due $next', '$dueNext jatuh tempo $next'),
          value: '$done',
        ),
      if (summary.workouts case (
        :final done,
        :final planned,
        :final extra,
        :final missed,
      ))
        _buildRow(
          context,
          icon: LucideIcons.dumbbell,
          hue: JarvisHue.violet,
          title: tr('Workouts', 'Latihan'),
          subtitle: [
            if (missed.isNotEmpty)
              tr('Missed: ', 'Terlewat: ') + missed.join(', '),
            if (planned > 0 && extra > 0)
              tr('$extra beyond the plan', '$extra di luar rencana'),
          ].join(' · '),
          value: planned == 0
              ? '$extra'
              : tr('$done of $planned', '$done dari $planned'),
        ),
      if (summary.habits case (:final percent, :final best))
        _buildRow(
          context,
          icon: LucideIcons.repeat,
          hue: JarvisHue.green,
          title: tr('Habits', 'Kebiasaan'),
          subtitle: best == null
              ? null
              : tr('Most regular: $best', 'Paling rutin: $best'),
          value: '$percent%',
        ),
    ];
    if (summary.isEmpty) {
      return [
        AppCard(
          title: summary.isPresent
              ? tr('Nothing here yet', 'Belum ada isinya')
              : tr('Nothing was recorded', 'Tidak ada catatan'),
          children: [
            EmptyText(
              tr(
                'Finish a task, mark a habit, log a workout or write down an '
                    'expense. Your week then shows up here.',
                'Selesaikan tugas, tandai kebiasaan, catat latihan atau '
                    'pengeluaran. Ringkasan minggu Anda lalu muncul di sini.',
              ),
            ),
          ],
        ),
      ];
    }
    return [
      if (rows.isNotEmpty) AppCard( children: rows),
      if (expenses != null)
        AppCard(
          title: tr('Expenses', 'Pengeluaran'),
          children: [_ExpensesOfWeek(expenses)],
        ),
      if (summary.nextWeek.isNotEmpty)
        AppCard(
          title: nextIsPresent
              ? tr('This week', 'Minggu ini')
              : tr('Next week', 'Minggu depan'),
          children: [
            for (final (:title, :day) in summary.nextWeek.take(_shownDeadlines))
              AppRow(
                minHeight: 48,
                leading: Icon(
                  LucideIcons.flag,
                  size: 22,
                  color: context.jarvis.textPrimary,
                ),
                title: title,
                trailing: MutedText(weekdayName(day.weekday)),
              ),
            if (hidden > 0) EmptyText(tr('$hidden more', '$hidden lagi')),
          ],
        ),
    ];
  }

  Widget _buildRow(
    BuildContext context, {
    required IconData icon,
    required JarvisHue hue,
    required String title,
    required String? subtitle,
    required String value,
  }) => AppRow(
    leading: IconBubble(icon, hue),
    title: title,
    subtitle: subtitle,
    trailing: Text(value, style: Theme.of(context).textTheme.titleLarge),
  );

  Widget _buildNotice() => AppCard(
    children: [
      SwitchRow(
        switchKey: const Key('week_notice'),
        title: tr('Weekly notification', 'Notifikasi mingguan'),
        subtitle: controller.noticeIsBlocked
            ? tr(
                'JARVIS may not show notifications',
                'JARVIS belum boleh menampilkan notifikasi',
              )
            : tr('Sundays at 17:00', 'Hari Minggu pukul 17.00'),
        value: controller.isNoticeOn,
        onChanged: controller.setNotice,
      ),
    ],
  );
}

class _ExpensesOfWeek extends StatelessWidget {
  const _ExpensesOfWeek(this.expenses);

  static const double _chartHeight = 72;

  final WeekExpenses expenses;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final WeekExpenses(:days, :currency) = expenses;
    final highest = days.reduce(math.max);
    final topDay = weekdayName(days.indexOf(highest) + 1);
    final topCategory = expenses.topCategory.name;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            formatMoney(expenses.total, currency),
            style: textTheme.headlineSmall,
          ),
          Text(
            tr(
              'Most on $topDay. Largest category: $topCategory',
              'Terbanyak hari $topDay. Kategori terbesar: $topCategory',
            ),
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (index, amount) in days.indexed) ...[
                if (index > 0) const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message:
                        '${weekdayName(index + 1)}: '
                        '${formatMoney(amount, currency)}',
                    triggerMode: TooltipTriggerMode.tap,
                    child: Column(
                      children: [
                        Container(
                          height: math.max(3, _chartHeight * amount / highest),
                          decoration: BoxDecoration(
                            color: amount == highest
                                ? tokens.brandAccent
                                : Color.lerp(
                                    tokens.bgSurface,
                                    tokens.brandAccent,
                                    0.4,
                                  ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 6),
                        ExcludeSemantics(
                          // Seven of them share the width.
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.15,
                            child: Text(
                              weekdayShort(index + 1),
                              softWrap: false,
                              style: textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
