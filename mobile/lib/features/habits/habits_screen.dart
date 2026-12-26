import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import 'habit_detail_screen.dart';
import 'habit_form_screen.dart';
import 'habit_labels.dart';
import 'habits_controller.dart';

/// Marks a day and tells when that could not be stored.
Future<void> toggleHabitDay(
  BuildContext context,
  HabitsController controller,
  HabitItem habit,
  DateTime day,
) async {
  final messenger = ScaffoldMessenger.of(context);
  if (!await controller.toggleDay(habit.id, day)) {
    messenger.showSnackBar(
      SnackBar(content: Text(controller.errorMessage ?? '')),
    );
  }
}

class HabitsScreen extends StatefulWidget {
  const HabitsScreen({super.key, required this.controller});

  final HabitsController controller;

  @override
  State<HabitsScreen> createState() => _HabitsScreenState();
}

class _HabitsScreenState extends State<HabitsScreen> {
  // Null stands for today, also after midnight.
  DateTime? _chosenDay;

  HabitsController get _controller => widget.controller;

  Future<void> _open(Widget screen) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));

  void _openForm() => _open(HabitFormScreen(controller: _controller));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton(
        key: const Key('habits_add'),
        heroTag: null,
        tooltip: tr('New habit', 'Kebiasaan baru'),
        onPressed: _openForm,
        child: const Icon(LucideIcons.plus),
      ),
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => RefreshIndicator(
            onRefresh: _controller.load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                PageTitle(tr('Habits', 'Kebiasaan')),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: _buildWeek(context),
                ),
                for (final child in _buildCards(context))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: child,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWeek(BuildContext context) {
    final today = _controller.today;
    final selected = _chosenDay ?? today;
    return Row(
      children: [
        for (var weekday = 1; weekday <= 7; weekday++)
          Expanded(
            child: _WeekDay(
              day: DateTime(
                today.year,
                today.month,
                today.day - today.weekday + weekday,
              ),
              selected: selected,
              today: today,
              onTap: (day) => setState(
                () => _chosenDay = day == today ? null : day,
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _buildCards(BuildContext context) {
    final habits = _controller.habits;
    final today = _controller.today;
    final day = _chosenDay ?? today;
    final error = _controller.errorMessage;
    final due = _controller.dueOn(day);
    return [
      if (error != null)
        NoticeCard(
          icon: LucideIcons.circleAlert,
          hue: JarvisHue.red,
          title: tr('Something went wrong', 'Ada yang gagal'),
          subtitle: error,
          action: tr('Try again', 'Coba lagi'),
          actionKey: const Key('habits_retry'),
          onAction: _controller.load,
        ),
      if (_controller.remindersAreBlocked)
        NoticeCard(
          icon: LucideIcons.bell,
          hue: JarvisHue.orange,
          title: tr('Reminders are off', 'Pengingat mati'),
          subtitle: tr(
            'JARVIS may not show notifications',
            'JARVIS belum boleh menampilkan notifikasi',
          ),
          action: tr('Turn on', 'Nyalakan'),
          onAction: _controller.allowReminders,
        ),
      if (habits.isEmpty && !_controller.hasLoaded)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (habits.isEmpty && error == null)
        AppCard(
          title: tr('No habits yet', 'Belum ada kebiasaan'),
          children: [
            EmptyText(
              tr(
                'Add something you want to do regularly, such as reading '
                    '20 minutes. JARVIS counts how many days in a row you '
                    'did it.',
                'Tambahkan hal yang ingin Anda lakukan rutin, misalnya '
                    'membaca 20 menit. JARVIS menghitung berapa hari '
                    'berturut-turut Anda melakukannya.',
              ),
            ),
          ],
        )
      else if (habits.isNotEmpty)
        AppCard(
          title: formatDay(day, now: today),
          trailing: due.isEmpty
              ? null
              : MutedText(
                  formatDone(
                    due.where((habit) => habit.isDoneOn(day)).length,
                    due.length,
                  ),
                ),
          dividerIndent: 54,
          children: [
            for (final habit in habits) _buildRow(context, habit, day),
          ],
        ),
    ];
  }

  Widget _buildRow(BuildContext context, HabitItem habit, DateTime day) {
    final icon = habitIconOf(habit.icon);
    final isDue = habit.isDueOn(day);
    final streak = habit.currentStreak;
    return AppRow(
      key: Key('habit_${habit.id}'),
      minHeight: 64,
      padding: EdgeInsets.fromLTRB(16, 6, isDue ? 5 : 16, 6),
      leading: IconBubble(icon.icon, icon.hue),
      title: habit.name,
      subtitle: isDue && streak > 0
          ? formatStreak(streak)
          : formatWeekdays(habit.weekdays),
      onTap: () => _open(
        HabitDetailScreen(controller: _controller, habitId: habit.id),
      ),
      keepsTrailing: isDue,
      trailing: isDue
          ? CircleButton(
              key: Key('habit_check_${habit.id}'),
              fill: habit.isDoneOn(day) ? CircleFill.full : CircleFill.empty,
              label: habit.name,
              size: 26,
              onPressed: () =>
                  toggleHabitDay(context, _controller, habit, day),
            )
          : MutedText(tr('Day off', 'Libur')),
    );
  }
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({
    required this.day,
    required this.selected,
    required this.today,
    required this.onTap,
  });

  final DateTime day;
  final DateTime selected;
  final DateTime today;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isSelected = day == selected;
    final isComing = day.isAfter(today);
    return Semantics(
      button: !isComing,
      selected: isSelected,
      label: formatLongDay(day),
      excludeSemantics: true,
      child: InkResponse(
        key: Key('habits_day_${day.weekday}'),
        onTap: isComing ? null : () => onTap(day),
        radius: 32,
        child: Opacity(
          opacity: isComing ? 0.6 : 1,
          child: Column(
            children: [
              Text(weekdayShort(day.weekday), style: textTheme.labelSmall),
              const SizedBox(height: 4),
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? tokens.brandAccent : null,
                ),
                child: Text(
                  '${day.day}',
                  style: textTheme.titleMedium?.copyWith(
                    color: isSelected ? tokens.brandOnAccent : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
