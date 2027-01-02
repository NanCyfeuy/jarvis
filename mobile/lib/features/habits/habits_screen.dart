import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../workouts/manage_workouts_screen.dart';
import '../workouts/workouts_controller.dart';
import '../workouts/workouts_view.dart';
import 'habit_detail_screen.dart';
import 'habit_form_screen.dart';
import 'habit_labels.dart';
import 'habits_controller.dart';
import 'progress_ring.dart';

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

/// Habits and workouts, each in a tab of its own.
class HabitsScreen extends StatefulWidget {
  const HabitsScreen({
    super.key,
    required this.controller,
    required this.workoutsController,
  });

  final HabitsController controller;
  final WorkoutsController workoutsController;

  @override
  State<HabitsScreen> createState() => _HabitsScreenState();
}

class _HabitsScreenState extends State<HabitsScreen> {
  // Null stands for today, also after midnight.
  DateTime? _chosenDay;

  HabitsController get _controller => widget.controller;
  WorkoutsController get _workouts => widget.workoutsController;

  Future<void> _open(Widget screen) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => screen));

  void _openForm() => _open(HabitFormScreen(controller: _controller));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_controller, _workouts]),
    builder: (context, _) {
      final showsHabits = _controller.tab == HabitsTab.habits;
      return AddButtonScope(
        page: _controller.tab,
        builder: (context, isShown) => Scaffold(
          floatingActionButton: showsHabits
              ? AddButton(
                  key: const Key('habits_add'),
                  isShown: isShown,
                  tooltip: tr('New habit', 'Kebiasaan baru'),
                  onPressed: _openForm,
                )
              : null,
          body: SafeArea(
            bottom: false,
            child: RefreshIndicator(
              onRefresh: showsHabits ? _controller.load : _workouts.load,
              child: ListView(
                // Each part starts at its top.
                key: ValueKey(_controller.tab),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(bottom: showsHabits ? 96 : 16),
                children: [
                  PageTitle(
                    tr('Habits', 'Kebiasaan'),
                    actions: [
                      if (!showsHabits)
                        IconButton(
                          key: const Key('workouts_manage'),
                          tooltip: tr('Manage workouts', 'Atur latihan'),
                          onPressed: () => _open(
                            ManageWorkoutsScreen(controller: _workouts),
                          ),
                          icon: const Icon(LucideIcons.settings2),
                        ),
                    ],
                  ),
                  PageTabs(
                    tabs: [
                      (
                        key: const Key('habits_tab_habits'),
                        label: tr('Habits', 'Kebiasaan'),
                      ),
                      (
                        key: const Key('habits_tab_workouts'),
                        label: tr('Workouts', 'Olahraga'),
                      ),
                    ],
                    selected: _controller.tab.index,
                    onSelect: (index) =>
                        _controller.setTab(HabitsTab.values[index]),
                  ),
                  const SizedBox(height: 12),
                  if (showsHabits)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      child: _buildWeek(context),
                    ),
                  for (final child
                      in showsHabits
                          ? _buildCards(context)
                          : buildWorkoutCards(context, _workouts))
                    PageItem(child: child),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );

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
              habits: _controller.habits,
              onTap: (day) =>
                  setState(() => _chosenDay = day == today ? null : day),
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
    final progress = dayProgress(habits, day);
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
            '$assistantName may not show notifications',
            '$assistantName belum boleh menampilkan notifikasi',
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
                    '20 minutes. $assistantName counts how many days in a row you '
                    'did it.',
                'Tambahkan hal yang ingin Anda lakukan rutin, misalnya '
                    'membaca 20 menit. $assistantName menghitung berapa hari '
                    'berturut-turut Anda melakukannya.',
              ),
            ),
          ],
        )
      else if (habits.isNotEmpty)
        AppCard(
          isPlain: true,
          title: formatDay(day, now: today),
          trailing: progress.due == 0
              ? null
              : MutedText(
                  formatDone(progress.done, progress.due),
                  color: progress.done == progress.due
                      ? context.jarvis.brandAccent
                      : null,
                ),
          children: [
            for (final habit in habits) _buildRow(context, habit, day),
          ],
        ),
      if (_controller.hiddenFromAi case final hidden when hidden.isNotEmpty)
        NoticeCard(
          icon: LucideIcons.eyeOff,
          hue: JarvisHue.blue,
          title: tr(
            hidden.length == 1
                ? '1 habit is hidden from $assistantName'
                : '${hidden.length} habits are hidden from $assistantName',
            '${hidden.length} kebiasaan tersembunyi dari $assistantName',
          ),
          subtitle: tr(
            'Allow it, and the chat can see and tick them',
            'Izinkan agar bisa dilihat dan dicentang lewat chat',
          ),
          action: tr('Allow', 'Izinkan'),
          actionKey: const Key('habits_share_all'),
          onAction: _controller.isSaving ? null : _controller.shareAll,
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
      leading: IconBubble(icon.icon, habitHue(habit)),
      title: habit.name,
      titleStyle: isDue ? null : TextStyle(color: context.jarvis.textSecondary),
      subtitle: isDue && streak > 0
          ? formatStreak(streak)
          : formatWeekdays(habit.weekdays),
      onTap: () =>
          _open(HabitDetailScreen(controller: _controller, habitId: habit.id)),
      keepsTrailing: isDue,
      trailing: isDue
          ? CircleButton(
              key: Key('habit_check_${habit.id}'),
              fill: habit.isDoneOn(day) ? CircleFill.full : CircleFill.empty,
              label: habit.name,
              size: 28,
              onPressed: () => toggleHabitDay(context, _controller, habit, day),
            )
          : MutedText(tr('Day off', 'Libur')),
    );
  }
}

/// A day of the week. The ring around it shows how much of the day was done.
class _WeekDay extends StatelessWidget {
  const _WeekDay({
    required this.day,
    required this.selected,
    required this.today,
    required this.habits,
    required this.onTap,
  });

  final DateTime day;
  final DateTime selected;
  final DateTime today;
  final List<HabitItem> habits;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isSelected = day == selected;
    final isComing = day.isAfter(today);
    final (:done, :due) = isComing
        ? (done: 0, due: 0)
        : dayProgress(habits, day);
    return Semantics(
      button: !isComing,
      selected: isSelected,
      label: [
        formatLongDay(day),
        if (due > 0) formatDone(done, due),
      ].join(', '),
      excludeSemantics: true,
      child: InkResponse(
        key: Key('habits_day_${day.weekday}'),
        onTap: isComing ? null : () => onTap(day),
        radius: 36,
        child: Column(
          children: [
            // One height for all days, also where a name has to shrink.
            Container(
              height: MediaQuery.textScalerOf(context).scale(18),
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  weekdayShort(day.weekday),
                  style: textTheme.labelSmall?.copyWith(
                    color: day == today ? tokens.brandAccent : null,
                  ),
                  // One size for all of them, also with very large text.
                  textScaler: MediaQuery.textScalerOf(
                    context,
                  ).clamp(maxScaleFactor: 1.4),
                ),
              ),
            ),
            const SizedBox(height: 6),
            ProgressRing(
              share: due == 0 ? null : done / due,
              child: AnimatedContainer(
                duration: fadeDuration(context, 180),
                margin: const EdgeInsets.all(5),
                padding: const EdgeInsets.all(5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? tokens.brandAccent
                      : tokens.brandAccent.withValues(alpha: 0),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${day.day}',
                    style: textTheme.titleMedium?.copyWith(
                      height: 1.1,
                      fontWeight: isComing ? FontWeight.w400 : null,
                      color: isSelected
                          ? tokens.brandOnAccent
                          : isComing
                          ? tokens.textSecondary
                          : null,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
