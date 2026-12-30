import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import 'habit_form_screen.dart';
import 'habit_labels.dart';
import 'habits_controller.dart';
import 'habits_screen.dart';

class HabitDetailScreen extends StatefulWidget {
  const HabitDetailScreen({
    super.key,
    required this.controller,
    required this.habitId,
  });

  final HabitsController controller;
  final String habitId;

  @override
  State<HabitDetailScreen> createState() => _HabitDetailScreenState();
}

class _HabitDetailScreenState extends State<HabitDetailScreen> {
  late DateTime _month = DateTime(
    widget.controller.today.year,
    widget.controller.today.month,
  );

  void _edit(HabitItem habit) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          HabitFormScreen(controller: widget.controller, habit: habit),
    ),
  );

  void _toggle(HabitItem habit, DateTime day) {
    HapticFeedback.lightImpact();
    toggleHabitDay(context, widget.controller, habit, day);
  }

  void _moveMonth(int by) =>
      setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final habit = controller.habitById(widget.habitId);
        if (habit == null) {
          return SubPage(
            title: tr('Habit', 'Kebiasaan'),
            children: [
              EmptyText(
                tr(
                  'This habit no longer exists.',
                  'Kebiasaan ini sudah tidak ada.',
                ),
              ),
            ],
          );
        }
        final today = controller.today;
        final isDone = habit.isDoneOn(today);
        final remindTime = habit.remindTime;
        return ListPage(
          title: habit.name,
          actions: [
            IconButton(
              key: const Key('habit_edit'),
              tooltip: tr('Edit', 'Ubah'),
              onPressed: () => _edit(habit),
              icon: const Icon(LucideIcons.pencil, size: 22),
            ),
            const SizedBox(width: 4),
          ],
          button: habit.isDueOn(today)
              ? _TodayButton(
                  isDone: isDone,
                  onPressed: () => _toggle(habit, today),
                )
              : null,
          children: [
            _buildNumbers(context, habit, today),
            EdgeToEdge(child: _buildMonth(context, habit, today)),
            AppCard(
              children: [
                ValueRow(
                  icon: LucideIcons.repeat,
                  label: tr('Schedule', 'Jadwal'),
                  value: formatWeekdays(habit.weekdays),
                ),
                ValueRow(
                  icon: LucideIcons.bell,
                  label: tr('Reminder', 'Pengingat'),
                  value: remindTime == null
                      ? tr('Off', 'Mati')
                      : formatRemindTime(remindTime),
                ),
                ValueRow(
                  icon: LucideIcons.lock,
                  label: tr('Used in $assistantName chat', 'Dipakai di chat $assistantName'),
                  value: habit.sharesWithAi
                      ? tr('Yes', 'Ya')
                      : tr('No', 'Tidak'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildNumbers(BuildContext context, HabitItem habit, DateTime today) {
    final textTheme = Theme.of(context).textTheme;
    final icon = habitIconOf(habit.icon);
    final month = monthProgress(habit, today, today);
    final streak = habit.currentStreak;
    final isBest = streak > 1 && streak >= habit.bestStreak;
    String days(int count) =>
        tr(count == 1 ? '1 day' : '$count days', '$count hari');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(days(streak), style: textTheme.displaySmall),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isBest
                          ? tr(
                              'In a row, your longest so far',
                              'Beruntun, terlama sejauh ini',
                            )
                          : tr('In a row', 'Beruntun'),
                      style: textTheme.bodySmall?.copyWith(
                        color: isBest ? context.jarvis.brandAccent : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            IconBubble(icon.icon, icon.hue, size: 64),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Fact(days(habit.bestStreak), tr('Longest', 'Terlama')),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Fact(
                tr(
                  '${month.done} of ${month.due}',
                  '${month.done} dari ${month.due}',
                ),
                tr('This month', 'Bulan ini'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMonth(BuildContext context, HabitItem habit, DateTime today) {
    final textTheme = Theme.of(context).textTheme;
    final leading = _month.weekday - 1;
    final days = DateTime(_month.year, _month.month + 1, 0).day;
    final rows = ((leading + days) / 7).ceil();
    final isLast = _month.year == today.year && _month.month == today.month;
    bool isDone(int number) =>
        number >= 1 &&
        number <= days &&
        habit.isDoneOn(DateTime(_month.year, _month.month, number));
    Widget cell(int row, int column) {
      final number = row * 7 + column - leading + 1;
      if (number < 1 || number > days) {
        return const SizedBox.shrink();
      }
      final day = DateTime(_month.year, _month.month, number);
      return _CalendarDay(
        day: day,
        isDone: isDone(number),
        isToday: day == today,
        onTap: day.isAfter(today) ? null : () => _toggle(habit, day),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        children: [
          PeriodBar(
            label: '${monthName(_month.month)} ${_month.year}',
            previousKey: const Key('habit_month_before'),
            previousLabel: tr('Month before', 'Bulan sebelumnya'),
            onPrevious: () => _moveMonth(-1),
            nextKey: const Key('habit_month_after'),
            nextLabel: tr('Month after', 'Bulan berikutnya'),
            onNext: isLast ? null : () => _moveMonth(1),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    for (var weekday = 1; weekday <= 7; weekday++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              weekdayShort(weekday),
                              style: textTheme.labelSmall,
                              // One size for all of them, also with very large text.
                              textScaler: MediaQuery.textScalerOf(
                                context,
                              ).clamp(maxScaleFactor: 1.4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                for (var row = 0; row < rows; row++)
                  CustomPaint(
                    painter: _BandPainter(
                      isDone: [
                        for (var column = 0; column < 7; column++)
                          isDone(row * 7 + column - leading + 1),
                      ],
                      color: context.jarvis.brandAccentContainer,
                    ),
                    child: Row(
                      children: [
                        for (var column = 0; column < 7; column++)
                          Expanded(child: cell(row, column)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Marks today, and steps back once that is done.
class _TodayButton extends StatelessWidget {
  const _TodayButton({required this.isDone, required this.onPressed});

  final bool isDone;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    const key = Key('habit_done_today');
    if (!isDone) {
      return MainButton(
        key: key,
        label: tr('Mark as done today', 'Tandai selesai hari ini'),
        onPressed: onPressed,
      );
    }
    final tokens = context.jarvis;
    return FilledButton(
      key: key,
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: tokens.bgSurfaceRaised,
        foregroundColor: tokens.textPrimary,
        textStyle: Theme.of(context).textTheme.titleMedium,
      ),
      child: Text(tr('Undo today', 'Batalkan tanda hari ini')),
    );
  }
}

/// Joins done days next to each other into one band, so that a row of days is
/// seen as one.
class _BandPainter extends CustomPainter {
  const _BandPainter({required this.isDone, required this.color});

  /// For each day of the week.
  final List<bool> isDone;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const height = _CalendarDay._size;
    final width = size.width / isDone.length;
    final paint = Paint()..color = color;
    for (var first = 0; first < isDone.length; first++) {
      if (!isDone[first]) {
        continue;
      }
      var last = first;
      while (last + 1 < isDone.length && isDone[last + 1]) {
        last++;
      }
      canvas.drawRRect(
        RRect.fromLTRBR(
          (first + 0.5) * width - height / 2,
          (size.height - height) / 2,
          (last + 0.5) * width + height / 2,
          (size.height + height) / 2,
          const Radius.circular(height / 2),
        ),
        paint,
      );
      first = last;
    }
  }

  @override
  bool shouldRepaint(_BandPainter old) =>
      old.color != color || !listEquals(old.isDone, isDone);
}

/// A day of the month, on the band of the done days.
class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.day,
    required this.isDone,
    required this.isToday,
    required this.onTap,
  });

  static const double _size = 38;

  final DateTime day;
  final bool isDone;
  final bool isToday;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    return Semantics(
      label: formatLongDay(day),
      button: onTap != null,
      checked: isDone,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('habit_day_${day.day}'),
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          height: 48,
          child: Center(
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              width: _size,
              height: _size,
              padding: const EdgeInsets.all(6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tokens.brandAccent.withValues(
                  alpha: isToday && isDone ? 1 : 0,
                ),
                border: isToday
                    ? Border.all(color: tokens.brandAccent, width: 2)
                    : null,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${day.day}',
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontSize: 15,
                    height: 1.2,
                    fontWeight: isDone || isToday ? FontWeight.w600 : null,
                    color: isDone && isToday
                        ? tokens.brandOnAccent
                        : isDone
                        ? tokens.brandOnAccentContainer
                        : isToday
                        ? tokens.textPrimary
                        : tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
