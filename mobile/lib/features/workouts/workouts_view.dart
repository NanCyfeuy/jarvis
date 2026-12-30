import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../habits/habit_labels.dart';
import 'example_plan_screen.dart';
import 'session_detail_screen.dart';
import 'session_history_screen.dart';
import 'session_screen.dart';
import 'workout_form_screen.dart';
import 'workout_labels.dart';
import 'workouts_controller.dart';

const _shownSessions = 5;

void _open(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

/// Opens the page on which a training of [workout] is written down.
void openWorkoutSession(
  BuildContext context,
  WorkoutsController controller,
  Workout workout, {
  DateTime? day,
}) => _open(
  context,
  SessionScreen(
    controller: controller,
    workout: workout,
    day: day ?? controller.today,
  ),
);

/// The part of the habits page about workouts.
List<Widget> buildWorkoutCards(
  BuildContext context,
  WorkoutsController controller,
) {
  final error = controller.errorMessage;
  final workouts = controller.workouts;
  final isEmpty = workouts.isEmpty && controller.sessions.isEmpty;
  return [
    if (error != null)
      NoticeCard(
        icon: LucideIcons.circleAlert,
        hue: JarvisHue.red,
        title: tr('Something went wrong', 'Ada yang gagal'),
        subtitle: error,
        action: tr('Try again', 'Coba lagi'),
        actionKey: const Key('workouts_retry'),
        onAction: controller.load,
      ),
    if (controller.remindersAreBlocked)
      NoticeCard(
        icon: LucideIcons.bell,
        hue: JarvisHue.orange,
        title: tr('Reminders are off', 'Pengingat mati'),
        subtitle: tr(
          '$assistantName may not show notifications',
          '$assistantName belum boleh menampilkan notifikasi',
        ),
        action: tr('Turn on', 'Nyalakan'),
        onAction: controller.allowReminders,
      ),
    if (isEmpty && !controller.hasLoaded)
      const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      )
    else if (isEmpty && error == null)
      _EmptyCard(controller: controller)
    else if (!isEmpty) ...[
      for (final (:workout, :origin) in controller.unfinished)
        NoticeCard(
          key: Key('workout_unfinished_${workout.id}_${dateOnly(origin)}'),
          icon: LucideIcons.pencil,
          hue: JarvisHue.orange,
          title: tr(
            '${workout.name} is not saved',
            '${workout.name} belum disimpan',
          ),
          subtitle: formatDay(origin, now: controller.today),
          action: tr('Continue', 'Lanjutkan'),
          onAction: () =>
              openWorkoutSession(context, controller, workout, day: origin),
        ),
      _TodayCard(controller: controller),
      if (workouts.any((workout) => workout.weekdays.isNotEmpty))
        _buildWeek(context, controller),
      if (_othersOf(controller) case final others when others.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Other workouts', 'Latihan lain'),
          children: [
            for (final workout in others)
              AppRow(
                key: Key('workout_${workout.id}'),
                title: workout.name,
                subtitle: [
                  if (workout.weekdays.isNotEmpty)
                    formatWeekdays(workout.weekdays),
                  formatExerciseCount(workout.exercises.length),
                ].join(' · '),
                trailing: const _Chevron(),
                keepsTrailing: true,
                onTap: () => openWorkoutSession(context, controller, workout),
              ),
          ],
        ),
      if (_earlierOf(controller) case final sessions when sessions.isNotEmpty)
        AppCard(
          isPlain: true,
          title: tr('Latest trainings', 'Latihan terakhir'),
          trailing: sessions.length <= _shownSessions
              ? null
              : TextButton(
                  key: const Key('workouts_history'),
                  onPressed: () => _open(
                    context,
                    SessionHistoryScreen(controller: controller),
                  ),
                  child: Text(tr('See all', 'Lihat semua')),
                ),
          children: [
            for (final session in sessions.take(_shownSessions))
              SessionRow(controller: controller, session: session),
          ],
        ),
    ],
  ];
}

List<Workout> _othersOf(WorkoutsController controller) => controller.workouts
    .where((workout) => !workout.isPlannedOn(controller.today))
    .toList(growable: false);

List<WorkoutSession> _earlierOf(WorkoutsController controller) => controller
    .sessions
    .where((session) => session.day != controller.today)
    .toList(growable: false);

class _Chevron extends StatelessWidget {
  const _Chevron();

  @override
  Widget build(BuildContext context) => Icon(
    LucideIcons.chevronRight,
    size: 18,
    color: context.jarvis.textSecondary,
  );
}

/// A training that was done.
class SessionRow extends StatelessWidget {
  const SessionRow({
    super.key,
    required this.controller,
    required this.session,
  });

  final WorkoutsController controller;
  final WorkoutSession session;

  @override
  Widget build(BuildContext context) => AppRow(
    key: Key('session_${session.id}'),
    title: session.workoutName,
    subtitle: formatSessionResult(session),
    trailing: MutedText(formatDay(session.day, now: controller.today)),
    onTap: () => _open(
      context,
      SessionDetailScreen(controller: controller, sessionId: session.id),
    ),
  );
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.controller});

  final WorkoutsController controller;

  @override
  Widget build(BuildContext context) => AppCard(
    title: tr('No workouts yet', 'Belum ada latihan'),
    children: [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          EmptyText(
            tr(
              'Make a workout for each kind of training day. $assistantName then '
                  'fills in what you did last time, so that you only change '
                  'the numbers.',
              'Buat satu latihan untuk tiap jenis hari latihan. $assistantName lalu '
                  'mengisi hasil terakhir Anda, jadi Anda tinggal mengubah '
                  'angkanya.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: MainButton(
              key: const Key('workouts_example'),
              label: tr('See an example plan', 'Lihat contoh rencana'),
              onPressed: () =>
                  _open(context, ExamplePlanScreen(controller: controller)),
            ),
          ),
          Center(
            child: TextButton(
              key: const Key('workouts_create'),
              onPressed: () =>
                  _open(context, WorkoutFormScreen(controller: controller)),
              child: Text(tr('Make my own', 'Buat sendiri')),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    ],
  );
}

class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.controller});

  final WorkoutsController controller;

  @override
  Widget build(BuildContext context) {
    final today = controller.today;
    final done = controller.sessionsOn(today);
    final open = controller.openToday;
    final card = AppCard(
      children: [
        for (final session in done)
          AppRow(
            key: Key('workout_done_${session.id}'),
            minHeight: 60,
            leading: const CircleMark(CircleFill.full, size: 26),
            title: tr(
              '${session.workoutName} is done',
              '${session.workoutName} selesai',
            ),
            subtitle: formatSessionResult(session),
            trailing: const _Chevron(),
            keepsTrailing: true,
            onTap: () => _open(
              context,
              SessionDetailScreen(
                controller: controller,
                sessionId: session.id,
              ),
            ),
          ),
        for (final workout in open) _buildPlanned(context, workout),
        if (done.isEmpty && open.isEmpty)
          AppRow(
            key: const Key('workouts_rest_day'),
            minHeight: 60,
            leading: const IconBubble(LucideIcons.leaf, JarvisHue.green),
            title: tr('Rest day', 'Hari istirahat'),
            subtitle: switch (controller.next) {
              final next? => tr(
                'Next is ${next.workout.name} on '
                    '${weekdayName(next.day.weekday)}',
                'Berikutnya ${next.workout.name}, hari '
                    '${weekdayName(next.day.weekday)}',
              ),
              null => tr(
                'Choose a workout below at any time',
                'Pilih latihan di bawah kapan saja',
              ),
            },
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // In line with the headings of the lists below.
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Semantics(
            header: true,
            child: Text(
              tr('Today', 'Hari ini'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
        card,
      ],
    );
  }

  /// The workout of today, with what it holds and one clear start.
  Widget _buildPlanned(BuildContext context, Workout workout) {
    final textTheme = Theme.of(context).textTheme;
    final names = [
      for (final item in workout.exercises)
        ?controller.exerciseById(item.exerciseId)?.name,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(workout.name, style: textTheme.headlineSmall),
          const SizedBox(height: 2),
          Text(
            formatExerciseCount(workout.exercises.length),
            style: textTheme.bodySmall,
          ),
          if (names.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              names.join(', '),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyLarge,
            ),
          ],
          const SizedBox(height: 16),
          MainButton(
            key: Key('workout_start_${workout.id}'),
            label: controller.draftOf(workout.id, controller.today) == null
                ? tr('Start training', 'Mulai latihan')
                : tr('Continue training', 'Lanjutkan latihan'),
            onPressed: () => openWorkoutSession(context, controller, workout),
          ),
        ],
      ),
    );
  }
}

/// Which days of this week were trained, and which are planned.
AppCard _buildWeek(BuildContext context, WorkoutsController controller) {
  final today = controller.today;
  final days = [
    for (var weekday = 1; weekday <= 7; weekday++)
      DateTime(today.year, today.month, today.day - today.weekday + weekday),
  ];
  final done = days.fold(
    0,
    (sum, day) => sum + controller.sessionsOn(day).length,
  );
  final planned = days.fold(
    0,
    (sum, day) => sum + controller.plannedOn(day).length,
  );
  return AppCard(
    isPlain: true,
    title: tr('This week', 'Minggu ini'),
    trailing: MutedText(
      done > planned
          ? tr('$done trainings', '$done latihan')
          : formatDone(done, planned),
    ),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
        child: Row(
          children: [
            for (final day in days)
              Expanded(
                child: _WeekDay(controller: controller, day: day),
              ),
          ],
        ),
      ),
    ],
  );
}

class _WeekDay extends StatelessWidget {
  const _WeekDay({required this.controller, required this.day});

  final WorkoutsController controller;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final today = controller.today;
    final session = controller.sessionsOn(day).firstOrNull;
    final planned = controller.plannedOn(day).firstOrNull;
    final isToday = day == today;
    final name = session?.workoutName ?? planned?.name;
    final state = session != null
        ? tr('done', 'selesai')
        : planned != null
        ? tr('planned', 'direncanakan')
        : tr('rest', 'istirahat');
    final onTap = session != null
        ? () => _open(
            context,
            SessionDetailScreen(controller: controller, sessionId: session.id),
          )
        : planned != null && !day.isAfter(today)
        ? () => openWorkoutSession(context, controller, planned, day: day)
        : null;
    return Semantics(
      label: '${formatLongDay(day)}: ${name == null ? '' : '$name, '}$state',
      button: onTap != null,
      excludeSemantics: true,
      child: InkResponse(
        key: Key('workout_day_${day.weekday}'),
        onTap: onTap,
        radius: 32,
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
                    color: isToday ? tokens.brandAccent : null,
                  ),
                  // One size for all of them, also with very large text.
                  textScaler: MediaQuery.textScalerOf(
                    context,
                  ).clamp(maxScaleFactor: 1.4),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: session != null ? tokens.brandAccent : null,
                border: session == null && planned != null
                    ? Border.all(
                        color: isToday
                            ? tokens.brandAccent
                            : tokens.borderStrong,
                        width: isToday ? 2.5 : 1.75,
                      )
                    : null,
              ),
              child: session != null
                  ? Icon(
                      LucideIcons.check,
                      size: 20,
                      color: tokens.brandOnAccent,
                    )
                  : planned != null
                  ? null
                  // A day of rest.
                  : Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tokens.borderStrong,
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
