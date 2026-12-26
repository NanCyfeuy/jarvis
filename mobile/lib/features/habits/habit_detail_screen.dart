import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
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
        return SubPage(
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
              ? MainButton(
                  key: const Key('habit_done_today'),
                  label: isDone
                      ? tr('Undo today', 'Batalkan tanda hari ini')
                      : tr('Mark as done today', 'Tandai selesai hari ini'),
                  onPressed: () =>
                      toggleHabitDay(context, controller, habit, today),
                )
              : null,
          children: [
            _buildNumbers(context, habit, today),
            _buildMonth(context, habit, today),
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
                  label: tr('Used in JARVIS chat', 'Dipakai di chat JARVIS'),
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
    final month = monthProgress(habit, today, today);
    String days(int count) =>
        tr(count == 1 ? '1 day' : '$count days', '$count hari');
    Widget number(String value, String label) => Expanded(
      child: Column(
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: textTheme.titleLarge?.copyWith(fontSize: 22),
            ),
          ),
          Text(label, style: textTheme.bodySmall?.copyWith(fontSize: 13)),
        ],
      ),
    );
    return AppCard(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              number(days(habit.currentStreak), tr('In a row', 'Beruntun')),
              number(days(habit.bestStreak), tr('Longest', 'Terlama')),
              number(
                tr(
                  '${month.done} of ${month.due}',
                  '${month.done} dari ${month.due}',
                ),
                tr('This month', 'Bulan ini'),
              ),
            ],
          ),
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
    Widget cell(int index) {
      final number = index - leading + 1;
      if (number < 1 || number > days) {
        return const SizedBox.shrink();
      }
      final day = DateTime(_month.year, _month.month, number);
      return _CalendarDay(
        day: day,
        isDone: habit.isDoneOn(day),
        isToday: day == today,
        onTap: day.isAfter(today)
            ? null
            : () => toggleHabitDay(context, widget.controller, habit, day),
      );
    }

    return AppCard(
      title: '${monthName(_month.month)} ${_month.year}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: const Key('habit_month_before'),
            tooltip: tr('Month before', 'Bulan sebelumnya'),
            onPressed: () => _moveMonth(-1),
            icon: const Icon(LucideIcons.chevronLeft, size: 20),
          ),
          IconButton(
            key: const Key('habit_month_after'),
            tooltip: tr('Month after', 'Bulan berikutnya'),
            onPressed: isLast ? null : () => _moveMonth(1),
            icon: const Icon(LucideIcons.chevronRight, size: 20),
          ),
        ],
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Column(
            children: [
              Row(
                children: [
                  for (var weekday = 1; weekday <= 7; weekday++)
                    Expanded(
                      child: Text(
                        weekdayShort(weekday),
                        textAlign: TextAlign.center,
                        style: textTheme.labelSmall,
                      ),
                    ),
                ],
              ),
              for (var row = 0; row < rows; row++)
                Row(
                  children: [
                    for (var column = 0; column < 7; column++)
                      Expanded(child: cell(row * 7 + column)),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CalendarDay extends StatelessWidget {
  const _CalendarDay({
    required this.day,
    required this.isDone,
    required this.isToday,
    required this.onTap,
  });

  final DateTime day;
  final bool isDone;
  final bool isToday;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final isStrong = isDone || isToday;
    return Semantics(
      label: formatLongDay(day),
      button: onTap != null,
      checked: isDone,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('habit_day_${day.day}'),
        onTap: onTap,
        radius: 22,
        child: SizedBox(
          height: 42,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDone ? tokens.brandAccentContainer : null,
                border: isToday
                    ? Border.all(color: tokens.brandAccent, width: 2)
                    : null,
              ),
              child: Text(
                '${day.day}',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: isStrong ? FontWeight.w500 : null,
                  color: isDone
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
    );
  }
}
