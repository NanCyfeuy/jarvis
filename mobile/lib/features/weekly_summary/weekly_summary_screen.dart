import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/weekly_summary.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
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
      return ListPage(
        title: tr('Your week', 'Minggu Anda'),
        children: [
          EdgeToEdge(child: _buildPicker(context)),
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
    final label = start == null
        ? ''
        : rangeLabel(start, DateTime(start.year, start.month, start.day + 6));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: PeriodBar(
        label: label,
        pick: Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('week_pick'),
            onPressed: start == null ? null : () => _pickWeek(context),
            style: TextButton.styleFrom(
              foregroundColor: context.jarvis.textPrimary,
              textStyle: Theme.of(context).textTheme.titleSmall,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(label)),
                if (start != null) ...[
                  const SizedBox(width: 4),
                  const Icon(LucideIcons.chevronDown, size: 18),
                ],
              ],
            ),
          ),
        ),
        previousKey: const Key('week_previous'),
        previousLabel: tr('Previous week', 'Minggu sebelumnya'),
        onPrevious: start == null ? null : () => controller.move(-1),
        nextKey: const Key('week_next'),
        nextLabel: tr('Next week', 'Minggu berikutnya'),
        onNext: controller.hasLaterWeek ? () => controller.move(1) : null,
      ),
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
      _Story(summary),
      if (rows.isNotEmpty) AppCard(isPlain: true, children: rows),
      if (expenses != null)
        AppCard(
          isPlain: true,
          title: tr('Expenses', 'Pengeluaran'),
          children: [_ExpensesOfWeek(expenses)],
        ),
      if (summary.nextWeek.isNotEmpty)
        AppCard(
          isPlain: true,
          title: nextIsPresent
              ? tr('This week', 'Minggu ini')
              : tr('Next week', 'Minggu depan'),
          children: [
            for (final (:title, :day) in summary.nextWeek.take(_shownDeadlines))
              AppRow(
                minHeight: 48,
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
    trailing: Text(
      value,
      style: Theme.of(context).textTheme.titleLarge?.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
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

/// The week as one sentence, in which what was done stands out.
class _Story extends StatelessWidget {
  const _Story(this.summary);

  final WeeklySummary summary;

  /// Such as `finished `, `9 tasks`.
  List<(String, String)> get _parts {
    final tasks = summary.tasks?.done ?? 0;
    final workouts = summary.workouts;
    final trainings = (workouts?.done ?? 0) + (workouts?.extra ?? 0);
    final percent = summary.habits?.percent ?? 0;
    final expenses = summary.expenses;
    final parts = [
      if (tasks > 0)
        (
          tr('finished ', 'menyelesaikan '),
          tr(tasks == 1 ? '1 task' : '$tasks tasks', '$tasks tugas'),
        ),
      if (trainings > 0)
        (
          tr('trained ', 'berlatih '),
          tr(trainings == 1 ? 'once' : '$trainings times', '$trainings kali'),
        ),
      if (percent > 0)
        (
          tr('kept ', 'menjalankan '),
          tr('$percent% of your habits', '$percent% kebiasaan'),
        ),
    ];
    return parts.isEmpty && expenses != null
        ? [
            (
              tr('spent ', 'mengeluarkan '),
              formatMoney(expenses.total, expenses.currency),
            ),
          ]
        : parts;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final parts = _parts;
    final isRunning =
        summary.isPresent && summary.today.weekday != DateTime.sunday;
    String before(int index) => index == 0
        ? ''
        : index < parts.length - 1
        ? ', '
        : parts.length == 2
        ? tr(' and ', ' dan ')
        : tr(', and ', ', dan ');
    return Text.rich(
      key: const Key('week_story'),
      TextSpan(
        children: parts.isEmpty
            ? [
                TextSpan(
                  text: isRunning
                      ? tr(
                          'A quiet week so far.',
                          'Sejauh ini minggu yang tenang.',
                        )
                      : tr('A quiet week.', 'Minggu yang tenang.'),
                ),
              ]
            : [
                TextSpan(
                  text: isRunning
                      ? tr('So far you ', 'Sejauh ini Anda ')
                      : tr('You ', 'Anda '),
                ),
                for (final (index, (verb, what)) in parts.indexed) ...[
                  TextSpan(text: '${before(index)}$verb'),
                  TextSpan(
                    // A number stays with what it counts.
                    text: what.replaceFirst(' ', '\u00a0'),
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const TextSpan(text: '.'),
              ],
      ),
      style: Theme.of(context).textTheme.headlineSmall?.copyWith(
        // Very large text would break the longer words.
        fontSize: MediaQuery.textScalerOf(context).scale(10) > 15 ? 18 : 25,
        height: 1.32,
        fontWeight: FontWeight.w400,
        color: tokens.textSecondary,
      ),
    );
  }
}

class _ExpensesOfWeek extends StatelessWidget {
  const _ExpensesOfWeek(this.expenses);

  static const double _chartHeight = 112;

  final WeekExpenses expenses;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final WeekExpenses(:days, :currency) = expenses;
    final highest = days.reduce(math.max);
    final top = days.indexOf(highest);
    final topDay = weekdayName(top + 1);
    final topCategory = expenses.topCategory.name;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            formatMoney(expenses.total, currency),
            style: textTheme.headlineSmall,
          ),
          const SizedBox(height: 2),
          Text(
            tr(
              'Most on $topDay. Largest category: $topCategory',
              'Terbanyak hari $topDay. Kategori terbesar: $topCategory',
            ),
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          // The highest bar tells the scale of the others.
          ExcludeSemantics(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.5,
              child: Align(
                alignment: Alignment(top / 3 - 1, 0),
                child: Text(
                  formatMoney(highest, currency),
                  style: textTheme.labelMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (index, amount) in days.indexed) ...[
                if (index > 0) const SizedBox(width: 10),
                Expanded(
                  child: Tooltip(
                    message:
                        '${weekdayName(index + 1)}: '
                        '${formatMoney(amount, currency)}',
                    triggerMode: TooltipTriggerMode.tap,
                    child: Column(
                      children: [
                        // The whole column can be touched, not only its bar.
                        Container(
                          height: _chartHeight,
                          color: Colors.transparent,
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: math.max(
                              3,
                              highest == 0
                                  ? 0
                                  : _chartHeight * amount / highest,
                            ),
                            decoration: BoxDecoration(
                              color: amount == 0
                                  ? tokens.bgSurfaceRaised
                                  : amount == highest
                                  ? tokens.brandAccent
                                  : Color.lerp(
                                      tokens.bgCanvas,
                                      tokens.brandAccent,
                                      0.4,
                                    ),
                              borderRadius: BorderRadius.circular(
                                amount == 0 ? 1.5 : 6,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ExcludeSemantics(
                          // Seven of them share the width.
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.15,
                            child: Text(
                              weekdayShort(index + 1),
                              softWrap: false,
                              style: textTheme.labelSmall?.copyWith(
                                color: index == top ? tokens.textPrimary : null,
                              ),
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
