import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/models/achievements.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/list_page.dart';
import '../finance/finance_ui.dart' show QuietBar;
import '../habits/progress_ring.dart';
import '../tasks/tasks_format.dart';
import 'achievement_labels.dart';
import 'achievements_controller.dart';
import 'goal_form_screen.dart';

String _digits(int number) => formatMoney(number.toDouble(), '');

/// The level, the points of the week and the badges.
class AchievementsScreen extends StatefulWidget {
  const AchievementsScreen({
    super.key,
    required this.controller,
    this.courses,
  });

  final AchievementsController controller;

  /// The categories that a goal can count.
  final List<String> Function()? courses;

  static const maxGoals = 30;

  @override
  State<AchievementsScreen> createState() => _AchievementsScreenState();
}

class _AchievementsScreenState extends State<AchievementsScreen> {
  AchievementsController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.load());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final achievements = _controller.achievements;
      final error = _controller.errorMessage;
      return ListPage(
        title: tr('Achievements', 'Pencapaian'),
        children: [
          if (error != null)
            NoticeCard(
              icon: LucideIcons.circleAlert,
              hue: JarvisHue.red,
              title: tr('Something went wrong', 'Ada yang gagal'),
              subtitle: error,
              action: tr('Try again', 'Coba lagi'),
              actionKey: const Key('achievements_retry'),
              onAction: _controller.load,
            )
          else if (achievements == null)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (achievements != null) ..._buildParts(context, achievements),
        ],
      );
    },
  );

  List<Widget> _buildParts(BuildContext context, Achievements achievements) {
    final week = achievements.byKind.where((item) => item.weekCount > 0);
    final earned = achievements.badges.where((badge) => badge.isEarned).length;
    return [
      _Level(achievements),
      AppCard(
        isPlain: true,
        title: tr('This week', 'Minggu ini'),
        trailing: week.isEmpty
            ? null
            : MutedText(
                tr(
                  '+${_digits(achievements.weekPoints)} points',
                  '+${_digits(achievements.weekPoints)} poin',
                ),
              ),
        children: [
          for (final item in week)
            _buildKind(
              context,
              item.kind,
              title: countOf(item.kind, item.weekCount),
              value: '+${_digits(item.weekPoints)}',
            ),
          if (week.isEmpty)
            EmptyText(
              achievements.points == 0
                  ? tr(
                      'Points come from what you do in $assistantName. The list below '
                          'says for what.',
                      'Poin datang dari yang Anda kerjakan di $assistantName. '
                          'Daftarnya ada di bawah.',
                    )
                  : tr(
                      'No points yet this week. Your level stays.',
                      'Belum ada poin minggu ini. Level Anda tetap.',
                    ),
            ),
        ],
      ),
      _buildGoals(context, achievements.goals),
      AppCard(
        isPlain: true,
        title: tr('Badges', 'Lencana'),
        trailing: MutedText(
          tr(
            '$earned of ${achievements.badges.length}',
            '$earned dari ${achievements.badges.length}',
          ),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: _Badges(achievements.badges),
          ),
        ],
      ),
      AppCard(
        isPlain: true,
        title: tr('What gives points', 'Yang memberi poin'),
        children: [
          for (final item in achievements.byKind)
            _buildKind(
              context,
              item.kind,
              title: pointRule(item.kind),
              value: '${item.each}',
            ),
          EmptyText(
            tr(
              'What is undone gives its points back. A break costs nothing.',
              'Yang dibatalkan mengembalikan poinnya. Jeda tidak mengurangi '
                  'apa pun.',
            ),
          ),
        ],
      ),
    ];
  }

  void _openGoal([OwnGoal? goal]) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GoalFormScreen(
          controller: _controller,
          courses: widget.courses?.call() ?? const [],
          goal: goal,
        ),
      ),
    ),
  );

  Widget _buildGoals(BuildContext context, List<OwnGoal> goals) {
    final reached = goals.where((goal) => goal.isReached).toList()
      ..sort((a, b) => b.reachedOn!.compareTo(a.reachedOn!));
    return AppCard(
      isPlain: true,
      title: tr('Your goals', 'Target Anda'),
      children: [
        for (final goal in goals.where((goal) => !goal.isReached))
          _buildGoal(context, goal),
        for (final goal in reached) _buildGoal(context, goal),
        if (goals.isEmpty)
          EmptyText(
            tr(
              'Set your own, such as 25 workouts.',
              'Buat sendiri, misalnya 25 latihan.',
            ),
          ),
        if (goals.length < AchievementsScreen.maxGoals)
          AppRow(
            key: const Key('goal_add'),
            minHeight: 48,
            leading: Icon(
              LucideIcons.plus,
              size: 21,
              color: context.jarvis.brandAccent,
            ),
            title: tr('Add a goal', 'Tambah target'),
            onTap: _openGoal,
          ),
      ],
    );
  }

  Widget _buildGoal(BuildContext context, OwnGoal goal) {
    final look = goalLook(goal.kind);
    final deadline = goal.deadline;
    final subject = goalSubject(
      goal.kind,
      category: goal.category,
      habit: goal.habitName,
    );
    final state = switch (goal.reachedOn) {
      final day? => tr(
        'Reached: ${formatDay(day)}',
        'Tercapai: ${formatDay(day)}',
      ),
      null => [
        tr(
          '${goal.progress} of ${goal.target}',
          '${goal.progress} dari ${goal.target}',
        ),
        if (deadline != null)
          tr('until ${formatDay(deadline)}', 'sampai ${formatDay(deadline)}'),
      ].join(', '),
    };
    return AppRow(
      key: Key('goal_${goal.id}'),
      minHeight: 64,
      leading: Icon(look.icon, size: 21, color: look.hue.foreground(context)),
      title: goal.name,
      subtitleWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              subject,
              if (goal.isHabitDeleted)
                tr('The habit was deleted', 'Kebiasaannya sudah dihapus'),
              state,
            ].join('\n'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!goal.isReached) ...[
            const SizedBox(height: 6),
            QuietBar(
              part: goal.target == 0 ? 0 : goal.progress / goal.target,
              color: look.hue.foreground(context),
            ),
          ],
        ],
      ),
      onTap: () => _openGoal(goal),
    );
  }

  Widget _buildKind(
    BuildContext context,
    AchievementKind kind, {
    required String title,
    required String value,
  }) {
    final look = kindLook(kind);
    return AppRow(
      minHeight: 48,
      leading: Icon(look.icon, size: 21, color: look.hue.foreground(context)),
      title: title,
      keepsTrailing: true,
      trailing: Text(
        value,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _Level extends StatelessWidget {
  const _Level(this.achievements);

  static const double _size = 176;

  final Achievements achievements;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final Achievements(:points, :level, :nextLevelPoints) = achievements;
    final left = nextLevelPoints - points;
    return MergeSemantics(
      child: Column(
        key: const Key('achievements_level'),
        children: [
          ProgressRing(
            share: nextLevelPoints == 0 ? 0 : points / nextLevelPoints,
            size: _size,
            width: 12,
            color: JarvisHue.orange.foreground(context),
            child: Center(
              child: SizedBox(
                width: _size * 0.62,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Level', style: textTheme.bodySmall),
                      Text(
                        '$level',
                        style: textTheme.displaySmall?.copyWith(
                          fontSize: 54,
                          height: 1.05,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            tr(
              '${_digits(points)} of ${_digits(nextLevelPoints)} points',
              '${_digits(points)} dari ${_digits(nextLevelPoints)} poin',
            ),
            textAlign: TextAlign.center,
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Text(
            tr(
              '${_digits(left)} more for level ${level + 1}',
              '${_digits(left)} poin lagi ke level ${level + 1}',
            ),
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Three side by side, and fewer when large text needs the room.
class _Badges extends StatelessWidget {
  const _Badges(this.badges);

  static const double _gap = 8;

  final List<AchievementBadge> badges;

  Future<void> _show(BuildContext context, AchievementBadge badge) {
    final textTheme = Theme.of(context).textTheme;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => TasksSheetBody(
        children: [
          Center(child: _Medal(badge, size: 72)),
          const SizedBox(height: 14),
          Text(
            badgeName(badge),
            textAlign: TextAlign.center,
            style: textTheme.titleLarge,
          ),
          const SizedBox(height: 6),
          Text(
            badgeRule(badge),
            key: const Key('badge_rule'),
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 6),
          Text(
            switch (badge.earnedOn) {
              final day? => tr(
                'Earned: ${formatDay(day)}',
                'Diraih: ${formatDay(day)}',
              ),
              null => badgeProgress(badge),
            },
            textAlign: TextAlign.center,
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final needed = MediaQuery.textScalerOf(context).scale(92);
      final columns = ((box.maxWidth + _gap) / (needed + _gap)).floor().clamp(
        1,
        3,
      );
      // Rounded down, or the last one would not fit.
      final width = ((box.maxWidth - _gap * (columns - 1)) / columns)
          .floorToDouble();
      return Wrap(
        spacing: _gap,
        runSpacing: 12,
        children: [
          for (final badge in badges)
            SizedBox(width: width, child: _buildBadge(context, badge)),
        ],
      );
    },
  );

  Widget _buildBadge(BuildContext context, AchievementBadge badge) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: badge.isEarned,
      child: InkWell(
        key: Key('badge_${badge.key}'),
        borderRadius: BorderRadius.circular(JarvisRadii.card),
        onTap: () => _show(context, badge),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              _Medal(badge, size: 64),
              const SizedBox(height: 8),
              Text(
                badgeName(badge),
                textAlign: TextAlign.center,
                style: textTheme.labelLarge?.copyWith(
                  color: badge.isEarned ? null : context.jarvis.textSecondary,
                ),
              ),
              Text(
                badgeNote(badge),
                textAlign: TextAlign.center,
                style: textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The picture of a badge: in its colour once it is earned, grey before.
class _Medal extends StatelessWidget {
  const _Medal(this.badge, {required this.size});

  final AchievementBadge badge;
  final double size;

  @override
  Widget build(BuildContext context) {
    final look = kindLook(badge.kind);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: badge.isEarned
            ? look.hue.background(context)
            : context.jarvis.bgSurface,
      ),
      child: Icon(
        look.icon,
        size: size * 0.44,
        color: badge.isEarned
            ? look.hue.foreground(context)
            : context.jarvis.textSecondary,
      ),
    );
  }
}
