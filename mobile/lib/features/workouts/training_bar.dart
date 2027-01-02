import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/motion.dart';
import '../../core/theme.dart';
import '../habits/progress_ring.dart';
import 'session_screen.dart';
import 'training_runner.dart';
import 'workout_timer.dart';

/// Which pages lie above each other, as far as the bar of a training has to
/// know.
class TrainingRoutes extends NavigatorObserver with ChangeNotifier {
  final List<Route<dynamic>> _pages = [];

  /// The page with the main menu, which has a bar of its own.
  Route<dynamic>? menu;

  /// The pages of a training, by the workout.
  final Map<Route<dynamic>, String> trainings = {};

  Route<dynamic>? get top => _pages.lastOrNull;

  NavigatorState? get pages => navigator;

  void _changed() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => notifyListeners())
      ..ensureVisualUpdate();
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) {
      _pages.clear();
    }
    if (route is PageRoute) {
      _pages.add(route);
      _changed();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didRemove(route, previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_pages.remove(route)) {
      _changed();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _pages.indexOf(oldRoute);
    if (index >= 0 && newRoute != null) {
      _pages[index] = newRoute;
      _changed();
    }
  }

  /// Goes back to the page of the training, or opens it.
  void open(TrainingRunner runner) {
    final navigator = this.navigator;
    final draft = runner.draft;
    final workout = runner.workout;
    if (navigator == null || draft == null || workout == null) {
      return;
    }
    final open = trainings.entries
        .where((entry) => entry.value == workout.id)
        .firstOrNull
        ?.key;
    if (open != null && open.isActive) {
      navigator.popUntil((route) => identical(route, open));
    } else {
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => SessionScreen(
            controller: runner.controller,
            workout: workout,
            day: draft.origin,
          ),
        ),
      );
    }
  }
}

final trainingRoutes = TrainingRoutes();

/// Puts the bar of a running timer below the pages that lie above the main menu,
/// so that it covers none of their buttons.
class TrainingBarHost extends StatelessWidget {
  const TrainingBarHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: activeTraining,
    builder: (context, runner, _) => ListenableBuilder(
      listenable: Listenable.merge([trainingRoutes, runner]),
      builder: (context, _) {
        final top = trainingRoutes.top;
        final isEligible =
            runner != null &&
            top != null &&
            !identical(top, trainingRoutes.menu) &&
            trainingRoutes.trainings[top] != runner.draft?.workoutId &&
            MediaQuery.viewInsetsOf(context).bottom == 0;
        final isShown = isEligible && runner.timer != null;
        final media = MediaQuery.of(context);
        return Column(
          children: [
            Expanded(
              // The bar stands where the system bar was.
              child: MediaQuery(
                data: isShown
                    ? media.removePadding(removeBottom: true)
                    : media,
                child: child,
              ),
            ),
            if (isEligible)
              TrainingBar(
                runner: runner,
                standsAlone: true,
                onOpen: () => trainingRoutes.open(runner),
              ),
          ],
        );
      },
    ),
  );
}

/// The running rest or hold in one line: a touch on it goes to it.
class TrainingBar extends StatelessWidget {
  const TrainingBar({
    super.key,
    required this.runner,
    required this.onOpen,
    this.standsAlone = false,
  });

  final TrainingRunner runner;

  /// At the edge of the screen, with its own ground behind it.
  final bool standsAlone;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([runner, runner.pulse]),
    builder: (context, _) => AnimatedSwitcher(
      duration: fadeDuration(context, 200),
      child: _build(context),
    ),
  );

  Widget _build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final draft = runner.draft;
    final timer = runner.timer;
    final row = draft?.rowOf(timer?.row);
    final moved = draft == null ? null : runner.moveOf(draft);
    if (draft == null || timer == null || row == null && moved == null) {
      return const SizedBox.shrink();
    }
    final now = runner.controller.now();
    final String title;
    final String time;
    final double share;
    final String action;
    final VoidCallback onAction;
    Color? color;
    switch (timer) {
      case RestTimer():
        final left = timer.left(now);
        title = timer.isOver
            ? tr('Rest is over', 'Istirahat selesai')
            : tr('Rest', 'Istirahat');
        time = formatTimer((left.inMilliseconds / 1000).ceil());
        share = left.inMilliseconds / timer.total.inMilliseconds;
        action = timer.isOver ? tr('Ready', 'Siap') : tr('Skip', 'Lewati');
        onAction = runner.stop;
      case HoldTimer():
        final lead = timer.lead(now);
        final elapsed = timer.elapsed(now);
        final high = runner.lengthOf(draft.workoutId, row!).high;
        title = '${runner.nameOf(row)}, set ${timer.set + 1}';
        time = lead > Duration.zero
            ? '${(lead.inMilliseconds / 1000).ceil()}'
            : formatTimer(elapsed.inSeconds);
        share = elapsed.inMilliseconds / (high * 1000);
        action = timer.isPaused
            ? tr('Resume', 'Lanjut')
            : tr('Pause', 'Jeda');
        onAction = runner.pauseOrResume;
        color = JarvisHue.orange.foreground(context);
      case MoveTimer():
        final lead = timer.lead(now);
        final total = moved!.move.seconds * 1000;
        final left = total - timer.elapsed(now).inMilliseconds;
        title = '${moved.part.label}: ${moved.move.name}';
        time = lead > Duration.zero
            ? '${(lead.inMilliseconds / 1000).ceil()}'
            : formatTimer((left / 1000).ceil());
        share = left / total;
        action = timer.isPaused
            ? tr('Resume', 'Lanjut')
            : tr('Pause', 'Jeda');
        onAction = runner.pauseOrResume;
        color = JarvisHue.green.foreground(context);
    }
    final workout = runner.workout?.name ?? '';
    final line = Padding(
      key: const Key('training_bar'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: tokens.bgSurfaceRaised,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                // Without the time, which would be read again each second.
                label: '$title, $workout. ${tr('Open', 'Buka')}',
                excludeSemantics: true,
                onTap: onOpen,
                child: InkWell(
                  key: const Key('training_bar_open'),
                  onTap: onOpen,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        ProgressRing(
                          share: share,
                          size: 32,
                          color: color,
                          track: tokens.borderStrong.withValues(alpha: 0.3),
                          child: const SizedBox.shrink(),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall,
                              ),
                              Text(
                                '$time · $workout',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: TextButton(
                key: const Key('training_bar_action'),
                onPressed: onAction,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(action),
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
    return standsAlone
        ? Material(
            color: tokens.bgNav,
            child: SafeArea(top: false, child: line),
          )
        : line;
  }
}
