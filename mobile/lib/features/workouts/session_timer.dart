import '../../core/models/workout_models.dart';
import 'session_draft.dart';
import 'workout_timer.dart';

/// What the screen has to tell the user: a rest or a target that was reached,
/// at [at].
typedef TimerSignal = ({DateTime at});

/// Marks the sets of a [SessionDraft] and runs its one timer.
class SessionTimer {
  SessionTimer({
    required this.draft,
    required this.clock,
    required this.settings,
    required this.restOf,
    required this.lengthOf,
    required this.movesOf,
  });

  static const _countDown = Duration(seconds: 3);
  static const _sideChange = Duration(seconds: 5);

  /// Between two moves, and between the sides of one.
  static const moveChange = _sideChange;

  final SessionDraft Function() draft;
  final DateTime Function() clock;
  final TimerSettings Function() settings;

  /// The rest of the exercise of a row, in seconds.
  final int Function(DraftRow row) restOf;

  /// How long a set of a row is held: the signal comes after `low` seconds, and
  /// the ring is full after `high`.
  final ({int low, int high}) Function(DraftRow row) lengthOf;

  /// The moves of the warm-up or cool-down of the training.
  final List<WorkoutMove> Function(WorkoutPart part) movesOf;

  SetTimer? get timer => draft().timer;

  /// [lengthOf] for the set [set], which can have seconds of its own.
  ({int low, int high}) lengthOfSet(DraftRow row, int set) {
    final own = row.valueOf(set).amount;
    return own == row.amount ? lengthOf(row) : (low: own, high: own);
  }

  /// Runs all moves of [part], one after another.
  void startPart(WorkoutPart part) {
    if (movesOf(part).isNotEmpty) {
      draft()
        ..partsDone.remove(part)
        ..skipped.remove(part)
        ..timer = MoveTimer(row: part.stored, set: 0, startsAt: clock());
    }
  }

  void _endPart(WorkoutPart part) {
    draft()
      ..partsDone.add(part)
      ..skipped.remove(part)
      ..timer = null;
  }

  /// Ticks or unticks [part] by hand.
  void togglePart(WorkoutPart part) {
    if (timer case final MoveTimer move when move.row == part.stored) {
      draft().timer = null;
    }
    final done = draft().partsDone;
    if (!done.remove(part)) {
      done.add(part);
      draft().skipped.remove(part);
    }
  }

  void skipPart(WorkoutPart part) {
    if (timer case final MoveTimer move when move.row == part.stored) {
      draft().timer = null;
    }
    draft().skipped.add(part);
  }

  /// Goes on to the next side or move, or ends the part.
  void nextMove() {
    if (timer case final MoveTimer move) {
      final part = WorkoutPart.of(move.row)!;
      if (!_follow(move, movesOf(part), clock())) {
        _endPart(part);
      }
    }
  }

  /// Takes [move] to what comes after it, which starts a moment after [from].
  /// False when it was the last.
  bool _follow(MoveTimer move, List<WorkoutMove> moves, DateTime from) {
    if (moves[move.set].perSide && move.side == 0) {
      move.side = 1;
    } else if (move.set + 1 < moves.length) {
      move
        ..set = move.set + 1
        ..side = 0;
    } else {
      return false;
    }
    move
      ..before = Duration.zero
      ..startsAt = from.add(moveChange);
    return true;
  }

  /// When the whole part is over, if it runs.
  DateTime? partEnd() {
    final move = timer;
    final start = move is MoveTimer ? move.startsAt : null;
    final part = move == null ? null : WorkoutPart.of(move.row);
    if (move is! MoveTimer || start == null || part == null) {
      return null;
    }
    final moves = movesOf(part);
    if (move.set >= moves.length) {
      return null;
    }
    var end = start.add(
      Duration(seconds: moves[move.set].seconds) - move.before,
    );
    for (var index = move.set; index < moves.length; index++) {
      final sides = moves[index].perSide ? 2 : 1;
      final first = index == move.set ? move.side + 1 : 0;
      for (var side = first; side < sides; side++) {
        end = end.add(moveChange + Duration(seconds: moves[index].seconds));
      }
    }
    return end;
  }

  /// Marks the set [set] and rests after it, from [at].
  void mark(DraftRow row, int set, {DateTime? at}) {
    row.doneSets.add(set);
    row.held.remove(set);
    _rest(row, set, at ?? clock());
  }

  void _rest(DraftRow row, int set, DateTime at) {
    final seconds = restOf(row);
    if (seconds <= 0 || draft().nextOpen(row, set) == null) {
      draft().timer = null;
      return;
    }
    final total = Duration(seconds: seconds);
    draft().timer = RestTimer(
      row: row.key,
      set: set,
      total: total,
      endsAt: settings().startsRest ? at.add(total) : null,
    );
  }

  void unmark(DraftRow row, int set) {
    row.doneSets.remove(set);
    row.held.remove(set);
    final now = timer;
    if (now != null && now.row == row.key && now.set == set) {
      draft().timer = null;
    }
  }

  void startHold(DraftRow row, int set) => draft().timer = HoldTimer(
    row: row.key,
    set: set,
    startsAt: clock().add(
      settings().countsDown ? _countDown : Duration.zero,
    ),
  );

  void pause() {
    if (timer case final ClockedTimer clocked when !clocked.isPaused) {
      // During a count down there is nothing to keep.
      clocked
        ..before = clocked.elapsed(clock())
        ..startsAt = null;
    }
  }

  void resume() {
    if (timer case final ClockedTimer clocked when clocked.isPaused) {
      clocked.startsAt = clock();
    }
  }

  /// The user ends a hold. During a count down nothing was held.
  void done() {
    final hold = timer;
    final row = draft().rowOf(hold?.row);
    if (hold is! HoldTimer || row == null) {
      return;
    }
    final now = clock();
    if (hold.lead(now) > Duration.zero) {
      draft().timer = null;
      return;
    }
    final seconds = hold.elapsed(now).inSeconds;
    _finishSide(hold, row, seconds < 1 ? 1 : seconds, now);
  }

  void _finishSide(HoldTimer hold, DraftRow row, int seconds, DateTime at) {
    if (row.perSide && hold.side == 0) {
      hold
        ..leftSeconds = seconds
        ..side = 1
        ..before = Duration.zero
        ..hasSignalled = false
        ..startsAt = at.add(_sideChange);
      return;
    }
    final left = hold.leftSeconds;
    row.doneSets.add(hold.set);
    row.held[hold.set] = left != null && left < seconds ? left : seconds;
    _rest(row, hold.set, at);
  }

  /// Takes the timer as far as the clock went.
  TimerSignal? advance() {
    final now = clock();
    switch (timer) {
      case final RestTimer rest:
        final end = rest.endsAt;
        if (end == null || end.isAfter(now)) {
          return null;
        }
        rest
          ..endsAt = null
          ..isOver = true;
        return (at: end);
      case final HoldTimer hold:
        final row = draft().rowOf(hold.row);
        final start = hold.startsAt;
        if (row == null || start == null) {
          return null;
        }
        final (:low, :high) = lengthOfSet(row, hold.set);
        final elapsed = hold.elapsed(now);
        DateTime reached(int seconds) =>
            start.add(Duration(seconds: seconds) - hold.before);
        final ends = !settings().goesOn && elapsed >= Duration(seconds: high);
        TimerSignal? signal;
        if (!hold.hasSignalled && elapsed >= Duration(seconds: low)) {
          hold.hasSignalled = true;
          signal = (at: reached(low));
        }
        if (ends) {
          final at = reached(high);
          _finishSide(hold, row, high, at);
          // One signal when the lower and the upper end are the same.
          signal ??= low < high ? (at: at) : null;
        }
        return signal;
      case final MoveTimer move:
        final part = WorkoutPart.of(move.row);
        final moves = part == null ? const <WorkoutMove>[] : movesOf(part);
        // A sleep can pass several moves.
        while (move.startsAt != null && move.set < moves.length) {
          final end = move.startsAt!.add(
            Duration(seconds: moves[move.set].seconds) - move.before,
          );
          if (end.isAfter(now)) {
            return null;
          }
          if (!_follow(move, moves, end)) {
            _endPart(part!);
            return (at: end);
          }
        }
        return null;
      case null:
        return null;
    }
  }

  void adjustRest(int seconds) {
    if (timer case final RestTimer rest when rest.endsAt != null) {
      final now = clock();
      final change = Duration(seconds: seconds);
      rest.endsAt = rest.endsAt!.add(change);
      final left = rest.left(now);
      if (left == Duration.zero) {
        rest
          ..endsAt = null
          ..isOver = true;
      } else if (left > rest.total) {
        rest.total = left;
      }
    }
  }

  void startRest() {
    if (timer case final RestTimer rest when rest.isWaiting) {
      rest.endsAt = clock().add(rest.total);
    }
  }

  void stop() => draft().timer = null;

  /// Drops a timer that no longer fits the marks and numbers.
  void reconcile() {
    final now = timer;
    if (now == null) {
      return;
    }
    if (now is MoveTimer) {
      final part = WorkoutPart.of(now.row);
      if (part == null || now.set >= movesOf(part).length) {
        draft().timer = null;
      }
      return;
    }
    final row = draft().rowOf(now.row);
    final fits =
        row != null &&
        now.set < row.sets &&
        switch (now) {
          RestTimer() => draft().nextOpen(row, now.set) != null,
          HoldTimer() => !row.doneSets.contains(now.set),
          MoveTimer() => false,
        };
    if (!fits) {
      draft().timer = null;
    }
  }

  /// Of a training that is opened again, a state past its end is left out.
  void dropStale() {
    reconcile();
    final now = clock();
    switch (timer) {
      case final RestTimer rest
          when rest.isOver || rest.endsAt?.isAfter(now) == false:
        draft().timer = null;
      case final HoldTimer hold when !hold.isPaused:
        final row = draft().rowOf(hold.row)!;
        if (hold.elapsed(now) >=
            Duration(seconds: lengthOfSet(row, hold.set).high)) {
          draft().timer = null;
        }
      // One that ran out is done.
      case MoveTimer():
        advance();
      default:
    }
  }
}
